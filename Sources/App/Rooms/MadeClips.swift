import Document
import Editing
import Foundation
import Interop
import Jobs

/// Clips that AI made, read from the jobs they were made for. The job's folder is the only place they are kept.
enum MadeClips {
    private static let mark = "job/"

    static func id(_ a: Layer.Asset) -> String { mark + a.job + "/" + a.file }

    /// nil: a clip of the library's own.
    static func asset(_ id: String) -> Layer.Asset? {
        let parts = id.split(separator: "/", maxSplits: 2).map(String.init)
        return id.hasPrefix(mark) && parts.count == 3 ? .init(job: parts[1], file: parts[2]) : nil
    }

    /// The ones that are still there, newest first, with the takes they are laid over. Reads the disk.
    static func read(_ jobs: [JobStore.Found], takes: [TakeItem]) -> [LibraryClip] {
        var all = jobs.flatMap { found in
            (found.job.clips ?? []).compactMap { c -> LibraryClip? in
                guard let file = Layer.file(c.file, in: found.folder.appendingPathComponent("assets")) else { return nil }
                var out = LibraryClip(id: id(.init(job: found.id, file: c.file)))
                (out.name, out.place, out.file, out.filmed) = (c.file, LibraryClip.made, file, c.made)
                (out.length, out.camera, out.speech) = (Double(c.seconds), c.tool, false)
                (out.title, out.summary, out.sections) = (title(c.prompt), c.prompt, [LibraryModel.broll])
                out.size = ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.int64Value ?? 0
                return out
            }
        }
        guard !all.isEmpty else { return [] }
        for take in takes {
            let on = Set((LayersFile.read(for: take.movie)?.layers ?? []).filter { $0.kind == .broll }.compactMap { $0.asset.map(id) })
            for i in all.indices where on.contains(all[i].id) {
                all[i].usedIn.append(take.title)
                all[i].usedBy.insert(take.name)
            }
        }
        return all.sorted { ($0.filmed ?? .distantPast, $1.id) > ($1.filmed ?? .distantPast, $0.id) }
    }

    /// The first few words of what was asked for.
    static func title(_ prompt: String) -> String {
        let words = prompt.split(whereSeparator: \.isWhitespace), short = words.prefix(7).joined(separator: " ")
        return words.count > 7 ? short.trimmingCharacters(in: .punctuationCharacters) + "..." : short
    }
}

extension LibraryClip {
    /// To lay it over a take. nil: it has no id there, like your own takes on a Mac without Footage.
    func cover(at moment: Double? = nil) -> Cover? {
        if let a = MadeClips.asset(id) { return Cover(.made(a), name: label, from: moment ?? 0, length: length) }
        return id.contains("/") ? nil : Cover(.library(id), name: label, from: moment ?? 0, length: length)
    }
}
