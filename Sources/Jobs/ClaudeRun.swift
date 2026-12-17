import Foundation

/// What starting Claude Code inside the walls has in common, for a job and for a quick answer.
enum ClaudeRun {
    /// Only OpenCam's tools, over the socket the app answers on.
    static func config(_ socket: URL) throws -> Data {
        let config = ["mcpServers": ["opencam": ["command": "/usr/bin/nc", "args": ["-U", socket.path]] as [String: Any]]]
        return try JSONSerialization.data(withJSONObject: config, options: .sortedKeys)
    }

    static func environment(_ folder: URL, home: URL, port: UInt16) -> [String: String] {
        [
            "HOME": home.path, "USER": NSUserName(), "LOGNAME": NSUserName(), "SHELL": "/bin/zsh", "LANG": "en_US.UTF-8", "TERM": "dumb",
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin", "TMPDIR": folder.path + "/.tmp", "CLAUDE_CODE_TMPDIR": folder.path + "/.tmp",
            // Its own place for what it keeps, so nothing of the person's setup is read. Empty: still signed in as they are.
            "CLAUDE_CONFIG_DIR": folder.path + "/.session", "CLAUDE_SECURESTORAGE_CONFIG_DIR": "",
            "HTTPS_PROXY": "http://127.0.0.1:\(port)", "NO_PROXY": "127.0.0.1,localhost",
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "DISABLE_AUTOUPDATER": "1", "DISABLE_TELEMETRY": "1", "DISABLE_ERROR_REPORTING": "1",
            "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1", "CLAUDE_CODE_DISABLE_CLAUDE_MDS": "1", "CLAUDE_CODE_DISABLE_CRON": "1",
            // A render may wait for a recording to end.
            "BASH_DEFAULT_TIMEOUT_MS": "14400000", "BASH_MAX_TIMEOUT_MS": "14400000", "MCP_TOOL_TIMEOUT": "600000",
        ]
    }

    /// Everything it says, a line at a time, until it ends.
    static func lines(_ from: Int32, _ line: (Data) throws -> Void) throws {
        var left = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = read(from, &buffer, buffer.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { break }
            left.append(contentsOf: buffer[0..<n])
            while let cut = left.firstIndex(of: 10) {
                try line(Data(left[left.startIndex..<cut]))
                left = Data(left[left.index(after: cut)...])
            }
            // Something is wrong with it, and it would fill the memory.
            guard left.count < 100_000_000 else { throw JobTrouble("Claude Code said something that couldn't be read.") }
        }
        if !left.isEmpty { try line(left) }
    }

    /// The pass Claude Code signs in with lasts some hours, and then it gets a new one. Inside the walls it can't: it saves it through a shell, and no shell may go near the keychain there.
    /// It's still signed in, so it only has to be started once outside, where it does nothing but that.
    static func ranOut(_ text: String?) -> Bool {
        guard let l = text?.lowercased() else { return false }
        return l.contains("401") && (l.contains("expired") || l.contains("authenticat"))
    }

    /// What went wrong, in words that say what to do. `then`: what to click after signing in.
    static func plain(_ text: String, then: String = "Then click Continue.") -> String {
        let l = text.lowercased()
        if l.contains("/login") || l.contains("authenticat") || l.contains("oauth") || l.contains("invalid api key") { return "Claude Code isn't signed in. Open Terminal, type claude, and sign in. " + then }
        return JobStep.clipped(text, 300)
    }
}
