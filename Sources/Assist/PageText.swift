import Foundation

/// Plain text out of a web page the person linked. No AppKit: this is string work.
package enum PageText {
    /// Every http or https link, wherever it is in the text, each once, in order.
    /// A link in brackets or quotes, or at the end of a sentence, is cleaned of them.
    package static func links(in text: String) -> [String] {
        let before = CharacterSet(charactersIn: "([<\"'\u{201C}\u{2018}")
        let after = CharacterSet(charactersIn: ")]>.,;:!?\"'\u{201D}\u{2019}")
        var found: [String] = []
        for word in text.components(separatedBy: .whitespacesAndNewlines) {
            var token = Substring(word)
            while let first = token.unicodeScalars.first, before.contains(first) { token = token.dropFirst() }
            guard token.hasPrefix("http://") || token.hasPrefix("https://") else { continue }
            while let last = token.unicodeScalars.last, after.contains(last) {
                // A closing bracket the link opened itself stays: Foo_(bar).
                if let open = Self.opener[last], token.filter({ $0.unicodeScalars.first == open }).count >= token.filter({ $0.unicodeScalars.first == last }).count { break }
                token = token.dropLast()
            }
            let link = String(token)
            if link != "http://", link != "https://", !found.contains(link) { found.append(link) }
        }
        return found
    }

    private static let opener: [Unicode.Scalar: Unicode.Scalar] = [")": "(", "]": "[", ">": "<"]

    private static func strip(_ pattern: String, in text: String, with replacement: String) -> String {
        text.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
    }

    /// Tags, scripts and styles out, entities read, blank runs closed, cut to `limit` characters.
    package static func plain(html: String, limit: Int = 40_000) -> String {
        var text = strip("(?s)<(script|style|noscript|template)\\b[^>]*>.*?</\\1\\s*>", in: html, with: "")
        text = strip("(?s)<!--.*?-->", in: text, with: "")
        text = strip("</?(p|br|div|li|ul|ol|tr|table|section|article|header|footer|h[1-6]|blockquote|pre)\\b[^>]*>", in: text, with: "\n")
        text = strip("<[^>]*>", in: text, with: "")
        text = decode(text)
        var lines: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if line.isEmpty, lines.last?.isEmpty ?? true { continue }
            lines.append(line)
        }
        let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return String(joined.prefix(limit))
    }

    private static let named = ["&nbsp;": " ", "&quot;": "\"", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&ndash;": "-", "&mdash;": "-", "&hellip;": "...", "&rsquo;": "'", "&lsquo;": "'", "&ldquo;": "\"", "&rdquo;": "\""]

    /// Named and numeric entities. `&amp;` goes last so `&amp;lt;` stays `&lt;`.
    private static func decode(_ text: String) -> String {
        var out = text
        for (entity, plain) in named { out = out.replacingOccurrences(of: entity, with: plain) }
        if let numeric = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);") {
            let ns = out as NSString
            var result = ""
            var last = 0
            for match in numeric.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
                let digits = ns.substring(with: match.range(at: 1))
                let code = digits.hasPrefix("x") || digits.hasPrefix("X") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                result += code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ns.substring(with: match.range)
                last = match.range.location + match.range.length
            }
            out = result + ns.substring(from: last)
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }
}
