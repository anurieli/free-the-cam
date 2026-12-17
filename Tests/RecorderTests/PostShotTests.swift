import AppKit
@testable import Jobs
@testable import Recorder
import XCTest

/// Real posts, from the internet. Only when asked: POSTS_TO=/folder swift test --filter PostShotTests
final class PostShotTests: XCTestCase {
    @MainActor func testRealPosts() async throws {
        guard let to = ProcessInfo.processInfo.environment["POSTS_TO"] else { throw XCTSkip("Set POSTS_TO to a folder") }
        NSApplication.shared.setActivationPolicy(.prohibited)
        for (name, url) in [("x", "https://x.com/garyvee/status/1122512258578493440"), ("tiktok", "https://www.tiktok.com/@a/video/7331284256800492842"), ("linkedin", "https://www.linkedin.com/feed/update/urn:li:activity:6922152120645263360"), ("page", "https://en.wikipedia.org/wiki/Brooklyn_Bridge")] {
            do {
                let p = try await PostCamera.web().shoot(PostLink(url))
                try p.png.write(to: URL(fileURLWithPath: to).appendingPathComponent(name + ".png"))
                print("POST", name, p.width, p.height)
            } catch { XCTFail("\(name): \((error as? JobTrouble)?.text ?? "\(error)")") }
        }
        for (name, url) in [("x", "https://x.com/a/status/1122512258578493441"), ("tiktok", "https://www.tiktok.com/@a/video/7331284256800492843"), ("linkedin", "https://www.linkedin.com/feed/update/urn:li:activity:6922152120645263361"), ("missing page", "https://en.wikipedia.org/wiki/Nothing_is_here_at_all_xyz")] {
            do {
                let p = try await PostCamera.web().shoot(PostLink(url))
                try p.png.write(to: URL(fileURLWithPath: to).appendingPathComponent("BAD \(name).png"))
                XCTFail("\(name) gave a picture of a post that isn't there")
            } catch { print("POST", name, "refused:", (error as? JobTrouble)?.text ?? "\(error)") }
        }
    }
}
