import Foundation

/// The message log as text to copy or share.
enum LogText {
    static func plain(_ entries: [LogEntryItem]) -> String {
        entries.map(line).joined(separator: "\n")
    }

    static func line(_ entry: LogEntryItem) -> String {
        let source = entry.name.isEmpty ? "" : " \(entry.name):"
        return "[\(entry.timestamp.ISO8601Format())] [\(entry.level.label)]\(source) \(entry.message)"
    }

    /// The log without what identifies the transfers, their files, or anyone's address.
    static func redacted(_ entries: [LogEntryItem], transferNames: [String]) -> String {
        // The engine names its own source files where a message is not about a transfer.
        let logged = entries.map(\.name).filter { !$0.isEmpty && !isOwnSource($0) }
        var names: [String] = []
        for name in transferNames + logged where !name.isEmpty && !names.contains(name) { names.append(name) }
        let aliases = names.enumerated().map { (name: $1, alias: "Transfer \($0 + 1)") }
            // A name inside a longer one must not leave the rest of the longer one behind.
            .sorted { $0.name.count > $1.name.count }

        return entries.map { entry in
            let isOwn = isOwnSource(entry.name)
            var text = isOwn ? entry.message : line(entry)
            // File paths go first, while the names in them are whole.
            text.replace(/'\/[^']*'/, with: "'[file]'")
            for (name, alias) in aliases { text = text.replacingOccurrences(of: name, with: alias) }
            text.replace(/[A-Za-z][A-Za-z0-9+.-]*:\/\/[^\s'")]+/, with: "[address]")
            text.replace(/magnet:\S+/, with: "[magnet link]")
            text.replace(/\/(?:private\/)?var\/\S+/, with: "[file]")
            text.replace(/\b[0-9A-Fa-f]{40}\b/, with: "[hash]")
            text.replace(/\b\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?\b/, with: "[address]")
            text = redactingIPv6(in: text)
            text.replace(/\b[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+:\d+\b/, with: "[address]")
            return isOwn ? line(LogEntryItem(level: entry.level, timestamp: entry.timestamp, name: entry.name, message: text)) : text
        }.joined(separator: "\n")
    }

    /// The engine's source files, and the names this app gives its own notes.
    private static func isOwnSource(_ name: String) -> Bool {
        ["Background", "Remote Access", "usage", "controls", "files"].contains(name) || name.wholeMatch(of: /[\w-]+\.(cc|h|mm|cpp):\d+/) != nil
    }

    /// Times such as 22:15:03 look alike, so each candidate is checked as a real address.
    private static func redactingIPv6(in text: String) -> String {
        text.replacing(/\[?[0-9A-Fa-f:]*:[0-9A-Fa-f:]*:[0-9A-Fa-f:.]*\]?(?::\d+)?/) { match in
            let candidate = String(match.output)
            let address = if candidate.hasPrefix("["), let end = candidate.firstIndex(of: "]") {
                String(candidate[candidate.index(after: candidate.startIndex)..<end])
            } else {
                candidate
            }
            var parsed = in6_addr()
            return inet_pton(AF_INET6, address, &parsed) == 1 ? "[address]" : candidate
        }
    }
}
