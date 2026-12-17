import Assist
import Foundation
import Jobs

extension JobWeb {
    /// Pages and files by the app itself, and the films of YouTube, X, TikTok and such through yt-dlp. No account, cookie or history is used or kept.
    static func live() -> JobWeb {
        JobWeb(video: { url in
            guard SoundFinder.isVideoSite(url) else { throw JobTrouble("OpenCam can't take a film out of a page there. Download the page, and look in it for the film's own address.") }
            guard let program = ReelWords.program else { throw JobTrouble("Films from there need yt-dlp, which isn't on this Mac. The person can install it with: brew install yt-dlp") }
            let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("ftc-film-" + UUID().uuidString)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: dir) }
            // As in SoundWeb: only what it knows of those places, and the link is its own argument after the end of the options.
            let ran = try await ClaudeCode.output(of: program, ["--ignore-config", "--no-warnings", "--no-cache-dir", "--no-playlist", "--ies", "all,-generic", "--max-filesize", "\(most)", "--match-filter", "!is_live",
                                                                "-f", "bv*[height<=1080][vcodec^=avc1]+ba[ext=m4a]/b[ext=mp4]/b", "--merge-output-format", "mp4", "-o", dir.appendingPathComponent("film.%(ext)s").path, "--", url.absoluteString], limit: 300)
            guard ran.status == 0, let film = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first(where: { ["mp4", "mov", "webm", "m4v"].contains($0.pathExtension) }) else {
                let why = String(decoding: ran.errors, as: UTF8.self).split(separator: "\n").last { $0.hasPrefix("ERROR:") }.map { " It said: \($0.dropFirst(6).prefix(200))" } ?? ""
                throw JobTrouble("\(url.host ?? "The site") didn't give that film.\(why)")
            }
            let out = fm.temporaryDirectory.appendingPathComponent("ftc-web-" + UUID().uuidString), size = (try fm.attributesOfItem(atPath: film.path)[.size] as? Int) ?? 0
            try fm.moveItem(at: film, to: out)
            return .init(file: out, type: film.pathExtension == "webm" ? "video/webm" : "video/mp4", size: size, address: url)
        })
    }
}
