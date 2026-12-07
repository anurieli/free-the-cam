import Document
import Foundation

/// What happens to a take once it is saved.
package enum AfterTake: String, CaseIterable, Identifiable {
    case nothing, copy, footage, command
    package var id: String { rawValue }

    /// What was chosen. Footage has a switch of its own now, so choosing it here no longer counts.
    package static func saved(_ name: String?) -> AfterTake { name.flatMap(AfterTake.init).flatMap { $0 == .footage ? nil : $0 } ?? .nothing }
    package static let choices = allCases.filter { $0 != .footage }

    package var label: String {
        switch self {
        case .nothing: return "Nothing"
        case .copy: return "Copy to a folder"
        case .footage: return "Send to Footage"
        case .command: return "Run a command"
        }
    }

    package var busy: String {
        switch self {
        case .nothing: return "Saving..."
        case .copy: return "Copying..."
        case .footage: return "Saving to Footage library..."
        case .command: return "Running your command..."
        }
    }

    package var done: String {
        switch self {
        case .nothing: return "Saved on this Mac"
        case .copy: return "Copied and checked"
        case .footage: return "Also in Footage"
        case .command: return "Your command finished"
        }
    }

    /// The program and its arguments. nil: nothing to run.
    package func words(movie: URL, wav: URL?, take: URL?, project: String?, folder: URL?, command: String, footage: URL?, extras: [URL] = []) -> [String]? {
        switch self {
        case .nothing:
            return nil
        case .footage:
            return footage.map {
                [$0.path, "ingest", movie.path] + (wav.map { ["--wav", $0.path] } ?? []) + (take.map { ["--take", $0.path] } ?? [])
            }
        case .copy:
            guard let folder else { return nil }
            // The project, or the day.
            let place = Package.of(movie)?.deletingPathExtension().lastPathComponent ?? movie.deletingLastPathComponent().lastPathComponent
            return ["/bin/sh", "-c", Self.copyScript, "copy", folder.path, place] + [movie, wav, take].compactMap { $0?.path } + extras.map(\.path)
        case .command:
            let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let values = [
                "video": movie.path, "wav": wav?.path ?? "", "take": take?.path ?? "", "project": project ?? "",
                "folder": movie.deletingLastPathComponent().path,
            ]
            // Arguments, not pasted text: a file or project name can never become part of the command.
            let order = values.keys.sorted()
            var script = text
            for (i, name) in order.enumerated() { script = script.replacingOccurrences(of: "{\(name)}", with: "\"${\(i + 1)}\"") }
            return ["/bin/sh", "-c", script, "after-take"] + order.map { values[$0]! }
        }
    }

    /// Copies each file, compares it with the original, and never replaces a file.
    private static let copyScript = """
        if [ ! -d "$1" ]; then echo "The folder $1 isn't there. Is the drive plugged in?"; exit 1; fi
        dest="$1/$2"; shift 2
        part=
        trap '[ -z "$part" ] || rm -f "$part"; exit 1' INT TERM
        mkdir -p "$dest" || exit 1
        for f in "$@"; do
          name=$(basename "$f"); to="$dest/$name"
          if [ -e "$to" ]; then
            cmp -s "$f" "$to" || { echo "A different $name is already in $dest."; exit 1; }
            continue
          fi
          part=$(mktemp "$dest/.copy.XXXXXX") || exit 1
          if cp "$f" "$part" && cmp -s "$f" "$part"; then
            chmod 644 "$part"
            mv -n "$part" "$to"
            [ ! -e "$part" ] || { rm -f "$part"; echo "$name is already in $dest."; exit 1; }
          else
            rm -f "$part"; echo "Could not copy $name."; exit 1
          fi
        done
        """
}
