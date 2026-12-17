import Foundation

/// The only way out of a job to the internet: a small go-between in the app, that a job's processes must use because the sandbox refuses everything else.
/// It passes on secure connections to the places on its list, and nothing else. It can't see what is in them.
/// For any other place it asks itself: a program that wants `http://…` gets what the app downloaded from there, safely. So anything can be fetched, and nothing can be sent.
package final class JobDoor: @unchecked Sendable {
    /// Claude itself: thinking, and keeping its sign-in. Only Claude Code's own process can reach this door.
    package static let claude = ["api.anthropic.com", "platform.claude.com"]
    /// Icons, pictures and fonts. These places only hand things out: nothing can be posted or left there.
    package static let pictures = ["cdn.simpleicons.org", "api.iconify.design", "cdn.jsdelivr.net", "unpkg.com", "fonts.googleapis.com", "fonts.gstatic.com", "upload.wikimedia.org"]

    package let port: UInt16
    private let listener: Int32
    private let allowed: Set<String>
    private let refused: @Sendable (String) -> Void
    private let reach: @Sendable (String) -> Int32
    private let web: Web?
    private let lock = NSLock()
    private var open: Set<Int32> = []
    private var shut = false

    package typealias Web = @Sendable (URL) async throws -> JobWeb.Got

    /// `refused` hears which place was asked for. `reach` connects; tests give another. `web` downloads from any place. nil: only the list.
    package init(_ allowed: [String], web: Web? = nil, refused: @escaping @Sendable (String) -> Void = { _ in }, reach: @escaping @Sendable (String) -> Int32 = JobDoor.connect) throws {
        self.allowed = Set(allowed.map { $0.lowercased() })
        self.refused = refused
        self.reach = reach
        self.web = web
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        self.listener = listener
        var here = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET), sin_port: 0, sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let fine = withUnsafeMutablePointer(to: &here) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) == 0 && listen(listener, 64) == 0 && getsockname(listener, $0, &size) == 0 }
        }
        port = UInt16(bigEndian: here.sin_port)
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        guard fine, port > 0 else {
            Darwin.close(listener)
            throw JobTrouble("The job's way to the internet couldn't be opened, so nothing was started.")
        }
        Thread.detachNewThread { [weak self, listener] in
            while true {
                let one = accept(listener, nil, nil)
                if one < 0 { if errno == EINTR || errno == ECONNABORTED { continue } else { return } }
                guard let self, self.keep(one) else { Darwin.close(one); return }
                Thread.detachNewThread { self.serve(one) }
            }
        }
    }

    deinit { close() }

    package func close() {
        lock.withLock {
            guard !shut else { return }
            shut = true
            shutdown(listener, SHUT_RDWR)
            Darwin.close(listener)
            for s in open { shutdown(s, SHUT_RDWR) }
        }
    }

    private func keep(_ s: Int32) -> Bool {
        _ = fcntl(s, F_SETFD, FD_CLOEXEC)
        var yes: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        return lock.withLock {
            if !shut { open.insert(s) }
            return !shut
        }
    }

    private func drop(_ s: Int32) {
        lock.withLock { _ = open.remove(s) }
        Darwin.close(s)
    }

    private func serve(_ s: Int32) {
        defer { drop(s) }
        var head = Data(), byte: UInt8 = 0
        while !head.suffix(4).elementsEqual([13, 10, 13, 10]) {
            guard head.count < 16_384, recv(s, &byte, 1, 0) == 1 else { return }
            head.append(byte)
        }
        let first = String(decoding: head.prefix { $0 != 13 }, as: UTF8.self).split(separator: " ")
        func say(_ text: String) { _ = text.withCString { send(s, $0, strlen($0), 0) } }
        if let web, first.count >= 2, first[0] != "CONNECT" { return download(String(first[0]), String(first[1]), head, web, s) }
        guard first.count >= 2, let place = Self.place(String(first[1]), connect: first[0] == "CONNECT"), first[0] == "CONNECT", allowed.contains(place) else {
            if first.count >= 2 { refused(Self.place(String(first[1]), connect: first[0] == "CONNECT") ?? String(first[1].prefix(200))) }
            return say("HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\n\(web == nil ? "A background job can't reach this place. Don't try other ways. Go on without it, and say so in the summary." : "Only downloads, and only through OpenCam. Ask for the same address with http:// in place of https://, or use the download tool. OpenCam gets it over a secure connection. Nothing can be sent, uploaded or posted.")\n")
        }
        let far = reach(place)
        guard far >= 0 else { return say("HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n") }
        guard keep(far) else { Darwin.close(far); return }
        defer { drop(far) }
        say("HTTP/1.1 200 Connection Established\r\n\r\n")
        let back = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            Self.pass(far, s)
            back.signal()
        }
        Self.pass(s, far)
        back.wait()
    }

    /// The app asks for it, with a request of its own. Of what the program wrote only the address counts: no body, no headers, no other method.
    private func download(_ method: String, _ address: String, _ head: Data, _ web: @escaping Web, _ s: Int32) {
        func say(_ status: String, _ text: String) { _ = "HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\n\(text)\n".withCString { send(s, $0, strlen($0), 0) } }
        let lines = String(decoding: head, as: UTF8.self).lowercased().components(separatedBy: "\r\n").dropFirst()
        let carries = lines.contains { $0.hasPrefix("transfer-encoding:") || ($0.hasPrefix("content-length:") && Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) != 0) }
        guard method == "GET" || method == "HEAD", !carries else {
            refused("\(URL(string: address)?.host ?? "a place") to send something")
            return say("405 Method Not Allowed", "Only downloads. Nothing can be sent, uploaded or posted.")
        }
        guard address.lowercased().hasPrefix("http://"), let url = try? JobWeb.place(address) else {
            refused(Self.place(address, connect: false) ?? String(address.prefix(200)))
            return say("403 Forbidden", "Only a place on the internet can be opened, with an address under \(JobWeb.longest) characters.")
        }
        final class Box: @unchecked Sendable { var got: Result<JobWeb.Got, Error>? }
        let box = Box(), done = DispatchSemaphore(value: 0)
        Task.detached {
            do { box.got = .success(try await web(url)) } catch { box.got = .failure(error) }
            done.signal()
        }
        done.wait()
        switch box.got {
        case let .success(got):
            defer { try? FileManager.default.removeItem(at: got.file) }
            guard let file = try? FileHandle(forReadingFrom: got.file) else { return say("502 Bad Gateway", "It couldn't be opened.") }
            defer { try? file.close() }
            let type = got.type.filter { $0.isASCII && !$0.isNewline }
            _ = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(got.size)\r\nConnection: close\r\n\r\n".withCString { send(s, $0, strlen($0), 0) }
            guard method == "GET" else { return }
            while let part = try? file.read(upToCount: 262_144), !part.isEmpty {
                var sent = 0
                while sent < part.count {
                    let n = part.withUnsafeBytes { send(s, $0.baseAddress! + sent, part.count - sent, 0) }
                    guard n > 0 else { return }
                    sent += n
                }
            }
        case let .failure(e): say("502 Bad Gateway", (e as? JobTrouble)?.text ?? e.localizedDescription)
        case nil: say("502 Bad Gateway", "It didn't work.")
        }
    }

    /// `name:443`, or the place in a web address that isn't secure, which is never passed on.
    static func place(_ text: String, connect: Bool) -> String? {
        guard connect else { return URL(string: text)?.host?.lowercased() }
        let p = text.split(separator: ":", omittingEmptySubsequences: false)
        return p.count == 2 && p[1] == "443" ? p[0].lowercased() : nil
    }

    private static func pass(_ from: Int32, _ to: Int32) {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while case let n = recv(from, &buffer, buffer.count, 0), n > 0 {
            var done = 0
            while done < n {
                let w = buffer.withUnsafeBytes { send(to, $0.baseAddress! + done, n - done, 0) }
                guard w > 0 else { shutdown(from, SHUT_RDWR); return }
                done += w
            }
        }
        shutdown(to, SHUT_WR)
    }

    package static let connect: @Sendable (String) -> Int32 = { place in
        var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
        hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(place, "443", &hints, &list) == 0 else { return -1 }
        defer { freeaddrinfo(list) }
        var next = list
        while let a = next?.pointee {
            next = a.ai_next
            let s = socket(a.ai_family, SOCK_STREAM, 0)
            guard s >= 0 else { continue }
            var wait = timeval(tv_sec: 15, tv_usec: 0)
            setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            if Darwin.connect(s, a.ai_addr, a.ai_addrlen) == 0 { return s }
            Darwin.close(s)
        }
        return -1
    }

    /// Ports nobody uses now, for a job's own programs.
    static func free(_ count: Int) -> [UInt16] {
        var open: [Int32] = [], out: [UInt16] = []
        defer { for s in open { Darwin.close(s) } }
        for _ in 0..<count {
            let s = socket(AF_INET, SOCK_STREAM, 0)
            open.append(s)
            var here = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET), sin_port: 0, sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let fine = withUnsafeMutablePointer(to: &here) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, size) == 0 && getsockname(s, $0, &size) == 0 } }
            if fine { out.append(UInt16(bigEndian: here.sin_port)) }
        }
        return out
    }
}

/// Where the app answers a job's tools: a socket only this job can see, a line for each message.
package final class JobPhone: @unchecked Sendable {
    package typealias Answer = @Sendable (String) async -> String?
    package let socket: URL
    private let listener: Int32
    private let lock = NSLock()
    private var open: Set<Int32> = []
    private var shut = false

    /// `answers` is asked once for each program that connects.
    package init(at url: URL, answers: @escaping @Sendable () -> Answer) throws {
        socket = url
        let listener = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        self.listener = listener
        var here = sockaddr_un()
        here.sun_family = sa_family_t(AF_UNIX)
        let path = Array(url.path.utf8)
        var fine = path.count < MemoryLayout.size(ofValue: here.sun_path)
        if fine {
            withUnsafeMutableBytes(of: &here.sun_path) { $0.copyBytes(from: path) }
            fine = withUnsafePointer(to: &here) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 } } && chmod(url.path, 0o600) == 0 && listen(listener, 8) == 0
        }
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        guard fine else {
            Darwin.close(listener)
            throw JobTrouble("The job's tools couldn't be set up, so nothing was started.")
        }
        Thread.detachNewThread { [weak self, listener] in
            while true {
                let one = accept(listener, nil, nil)
                if one < 0 { if errno == EINTR || errno == ECONNABORTED { continue } else { return } }
                guard let self, self.keep(one) else { Darwin.close(one); return }
                let answer = answers()
                Task.detached { await self.talk(one, answer) }
            }
        }
    }

    deinit { close() }

    package func close() {
        lock.withLock {
            guard !shut else { return }
            shut = true
            shutdown(listener, SHUT_RDWR)
            Darwin.close(listener)
            for s in open { shutdown(s, SHUT_RDWR) }
        }
    }

    private func keep(_ s: Int32) -> Bool {
        _ = fcntl(s, F_SETFD, FD_CLOEXEC)
        var yes: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        return lock.withLock {
            if !shut { open.insert(s) }
            return !shut
        }
    }

    private func talk(_ s: Int32, _ answer: @escaping Answer) async {
        let lines = AsyncStream<String> { to in
            Thread.detachNewThread {
                var left = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
                while case let n = recv(s, &buffer, buffer.count, 0), n > 0, left.count < 20_000_000 {
                    left.append(contentsOf: buffer[0..<n])
                    while let end = left.firstIndex(of: 10) {
                        to.yield(String(decoding: left[left.startIndex..<end], as: UTF8.self))
                        left = Data(left[left.index(after: end)...])
                    }
                }
                to.finish()
            }
        }
        for await line in lines where !line.allSatisfy(\.isWhitespace) {
            guard let said = await answer(line) else { continue }
            let data = Data((said + "\n").utf8)
            data.withUnsafeBytes { b in
                var done = 0
                while done < b.count {
                    let n = send(s, b.baseAddress! + done, b.count - done, 0)
                    guard n > 0 else { return }
                    done += n
                }
            }
        }
        lock.withLock { _ = open.remove(s) }
        Darwin.close(s)
    }
}
