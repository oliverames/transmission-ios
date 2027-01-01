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
        var seen: Set<String> = []
        var names: [String] = []
        for name in transferNames + logged where !name.isEmpty && seen.insert(name).inserted {
            names.append(name)
        }
        var aliasByName: [String: String] = [:]
        aliasByName.reserveCapacity(names.count)
        for (index, name) in names.enumerated() {
            aliasByName[name] = "Transfer \(index + 1)"
        }
        // Longer names come first so a shorter name inside a longer one does not leave a tail behind.
        let sortedNames = names.sorted { $0.count > $1.count }
        let aliasPattern: NSRegularExpression? = {
            guard !sortedNames.isEmpty else { return nil }
            let escaped = sortedNames.map(NSRegularExpression.escapedPattern(for:))
            return try? NSRegularExpression(pattern: escaped.joined(separator: "|"))
        }()

        func replaceAliases(in text: String) -> String {
            guard !sortedNames.isEmpty else { return text }
            if let aliasPattern {
                let ns = text as NSString
                let matches = aliasPattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
                guard !matches.isEmpty else { return text }
                let result = NSMutableString(string: text)
                for match in matches.reversed() {
                    let matched = ns.substring(with: match.range)
                    if let alias = aliasByName[matched] {
                        result.replaceCharacters(in: match.range, with: alias)
                    }
                }
                return result as String
            }
            var text = text
            var tokens: [(String, String)] = []
            for (index, name) in sortedNames.enumerated() where text.contains(name) {
                let token = "\u{E000}\(index)\u{E001}"
                text = text.replacingOccurrences(of: name, with: token)
                if let alias = aliasByName[name] { tokens.append((token, alias)) }
            }
            for (token, alias) in tokens {
                text = text.replacingOccurrences(of: token, with: alias)
            }
            return text
        }

        func redactText(_ input: String) -> String {
            var text = input
            // File paths go first, while the names in them are whole.
            text.replace(/'\/[^']*'/, with: "'[file]'")
            text = replaceAliases(in: text)
            text.replace(/[A-Za-z][A-Za-z0-9+.-]*:\/\/[^\s'")]+/, with: "[address]")
            text.replace(/magnet:\S+/, with: "[magnet link]")
            text.replace(/\/(?:private\/)?var\/\S+/, with: "[file]")
            text.replace(/\b[0-9A-Fa-f]{40}(?:[0-9A-Fa-f]{24})?\b/, with: "[hash]")
            text.replace(/\b\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?\b/, with: "[address]")
            text = redactingIPv6(in: text)
            text.replace(/\b[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+:\d+\b/, with: "[address]")
            return text
        }

        return entries.map { entry in
            let isOwn = isOwnSource(entry.name)
            let name = isOwn || entry.name.isEmpty ? entry.name : (aliasByName[entry.name] ?? redactText(entry.name))
            let message = redactText(entry.message)
            return line(LogEntryItem(level: entry.level, timestamp: entry.timestamp, name: name, message: message))
        }.joined(separator: "\n")
    }

    /// The engine's source files, and the names this app gives its own notes.
    private static func isOwnSource(_ name: String) -> Bool {
        ["Background", "Remote Access", "usage", "controls", "files"].contains(name) || name.wholeMatch(of: /[\w-]+\.(cc|h|mm|cpp):\d+/) != nil
    }

    /// Times such as 22:15:03 look alike, so each candidate is checked as a real address.
    private static func redactingIPv6(in text: String) -> String {
        text.replacing(/\[?[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f.]{0,15}){2,7}\]?(?::\d+)?/) { match in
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
