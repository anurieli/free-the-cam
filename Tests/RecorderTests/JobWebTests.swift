import XCTest
@testable import Jobs
@testable import Recorder

/// Anything can be fetched for a job, and nothing can be sent.
final class JobWebTests: XCTestCase {
    private func ask(_ door: JobDoor, _ head: String) -> String {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(s) }
        var here = sockaddr_in(sin_len: 16, sin_family: sa_family_t(AF_INET), sin_port: door.port.bigEndian, sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        XCTAssertEqual(withUnsafePointer(to: &here) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, 16) } }, 0)
        _ = head.withCString { send(s, $0, strlen($0), 0) }
        var buffer = [UInt8](repeating: 0, count: 4096), out = Data()
        while case let n = recv(s, &buffer, 4096, 0), n > 0 { out.append(contentsOf: buffer[0..<n]) }
        return String(decoding: out, as: UTF8.self)
    }

    private static func file(_ text: String) -> URL {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("web-test-" + UUID().uuidString)
        try? Data(text.utf8).write(to: f)
        return f
    }

    func testTheDoorGetsAndNeverSends() async throws {
        final class Box: @unchecked Sendable { let lock = NSLock(); var asked: [String] = [], refused: [String] = [] }
        let box = Box()
        let door = try JobDoor(JobDoor.pictures, web: { url in
            box.lock.withLock { box.asked.append(url.absoluteString) }
            return .init(file: Self.file("PICTURE"), type: "image/png", size: 7, address: url)
        }, refused: { r in box.lock.withLock { box.refused.append(r) } })
        defer { door.close() }
        let good = ask(door, "GET http://example.com/a.png?x=1 HTTP/1.1\r\nHost: example.com\r\nCookie: secret\r\n\r\n")
        XCTAssertTrue(good.hasPrefix("HTTP/1.1 200") && good.hasSuffix("PICTURE"), good)
        XCTAssertFalse(ask(door, "HEAD http://example.com/a.png HTTP/1.1\r\n\r\n").contains("PICTURE"))
        XCTAssertEqual(box.asked, ["https://example.com/a.png?x=1", "https://example.com/a.png"])
        for bad in ["POST http://example.com/up HTTP/1.1\r\nContent-Length: 4\r\n\r\nabcd", "PUT http://example.com/up HTTP/1.1\r\n\r\n", "PATCH http://example.com/up HTTP/1.1\r\n\r\n", "DELETE http://example.com/up HTTP/1.1\r\n\r\n",
                    "GET http://example.com/up HTTP/1.1\r\nContent-Length: 4\r\n\r\nabcd", "GET http://example.com/up HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"] {
            XCTAssertTrue(ask(door, bad).hasPrefix("HTTP/1.1 405"), bad)
        }
        for bad in ["GET http://127.0.0.1/ HTTP/1.1", "GET http://192.168.1.1/ HTTP/1.1", "GET http://printer.local/ HTTP/1.1", "GET http://example.com:8080/ HTTP/1.1", "GET http://me:pass@example.com/ HTTP/1.1", "GET ftp://example.com/ HTTP/1.1",
                    "GET http://example.com/\(String(repeating: "a", count: JobWeb.longest)) HTTP/1.1", "CONNECT example.com:443 HTTP/1.1"] {
            XCTAssertTrue(ask(door, bad + "\r\n\r\n").hasPrefix("HTTP/1.1 403"), bad)
        }
        XCTAssertEqual(box.asked.count, 2, "none of those went out")
        XCTAssertEqual(box.refused.count, 14)
    }

    func testOnlyTheInternet() throws {
        XCTAssertEqual(try JobWeb.place("http://a.com:80/x").absoluteString, "https://a.com/x")
        for (a, yes) in [("8.8.8.8", true), ("10.1.2.3", false), ("100.64.0.1", false), ("127.0.0.2", false), ("169.254.169.254", false), ("172.31.0.1", false), ("172.32.0.1", true), ("192.168.0.1", false), ("224.0.0.1", false), ("255.255.255.255", false), ("0.0.0.0", false)] {
            XCTAssertEqual(JobWeb.isPublic(UInt32(bigEndian: inet_addr(a))), yes, a)
        }
        func six(_ t: String) -> [UInt8] { var a = in6_addr(); inet_pton(AF_INET6, t, &a); return withUnsafeBytes(of: a) { Array($0) } }
        for (a, yes) in [("2606:4700::1", true), ("::1", false), ("fe80::1", false), ("fd00::1", false), ("::ffff:192.168.0.1", false), ("::ffff:8.8.8.8", true), ("2002:c0a8:1::1", false), ("ff02::1", false)] { XCTAssertEqual(JobWeb.isPublic(six(a)), yes, a) }
        XCTAssertFalse(JobWeb.isPublic("localhost"))
    }

    func testTheWordsOfAPage() {
        XCTAssertEqual(JobWeb.words("<html><head><title>x</title></head><body><script>bad()</script><h1>One &amp; two</h1><p>Three\n four</p></body></html>"), "One & two\nThree four")
    }

    /// The real internet, only with WEB_TO=/some/folder.
    func testTheRealWeb() async throws {
        guard let to = ProcessInfo.processInfo.environment["WEB_TO"] else { throw XCTSkip("set WEB_TO") }
        let out = URL(fileURLWithPath: to), web = JobWeb.live()
        for a in ["http://en.wikipedia.org/wiki/Shia_LaBeouf", "https://upload.wikimedia.org/wikipedia/commons/a/a9/Example.jpg", "https://www.nasa.gov/"] {
            let got = try await web.get(JobWeb.place(a))
            print("WEB", a, got.type, got.size, got.address)
            XCTAssertGreaterThan(got.size, 1000)
            try? FileManager.default.removeItem(at: got.file)
        }
        let film = try await web.video(JobWeb.place("https://www.youtube.com/watch?v=jNQXAC9IVRw"))
        print("WEB film", film.type, film.size)
        XCTAssertGreaterThan(film.size, 100_000)
        _ = try? FileManager.default.replaceItemAt(out.appendingPathComponent("film.mp4"), withItemAt: film.file)
        // A public name that leads back to this Mac.
        do { _ = try await web.get(JobWeb.place("https://localtest.me/")); XCTFail("it was opened") } catch { print("WEB", error) }
        // The same from a program, through the door: the way in, and no way out.
        let door = try JobDoor(JobDoor.pictures, web: web.get, refused: { print("WEB refused", $0) })
        defer { door.close() }
        func curl(_ a: [String]) throws -> (Int32, Int) {
            let p = Process(), o = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            p.arguments = ["-sS", "-f", "-x", "http://127.0.0.1:\(door.port)"] + a
            (p.standardOutput, p.standardError) = (o, FileHandle.nullDevice)
            try p.run()
            let d = o.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, d.count)
        }
        let got = try curl(["http://upload.wikimedia.org/wikipedia/commons/a/a9/Example.jpg"])
        XCTAssertEqual(got.0, 0)
        XCTAssertGreaterThan(got.1, 1000)
        for a in [["-d", "words=hello", "http://httpbin.org/post"], ["-T", "/etc/hosts", "http://httpbin.org/put"], ["-d", "words=hello", "https://httpbin.org/post"], ["-F", "f=@/etc/hosts", "http://httpbin.org/post"]] { XCTAssertNotEqual(try curl(a).0, 0, a.joined(separator: " ")) }
    }
}
