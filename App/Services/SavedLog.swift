import Foundation

/// Keeps the message log on disk, so it can still be read after iOS has ended the app. The older half is dropped
/// when the log reaches its size limit.
actor SavedLog {
    private struct Line: Codable {
        let time: Date
        let level: Int
        let name: String
        let message: String
    }

    private let current: URL
    private let previous: URL
    private let sizeLimit: Int

    init(folder: URL, sizeLimit: Int = 2_000_000) {
        current = folder.appending(path: "message-log.jsonl")
        previous = folder.appending(path: "message-log-older.jsonl")
        self.sizeLimit = sizeLimit
    }

    func append(_ entries: [LogEntryItem]) {
        guard !entries.isEmpty else { return }
        let encoder = JSONEncoder()
        var data = Data()
        for entry in entries {
            let line = Line(time: entry.timestamp, level: entry.level.rawValue, name: entry.name, message: entry.message)
            guard let encoded = try? encoder.encode(line) else { continue }
            data.append(encoded)
            data.append(UInt8(ascii: "\n"))
        }
        guard !data.isEmpty else { return }
        let manager = FileManager.default
        let size = (try? manager.attributesOfItem(atPath: current.path)[.size] as? Int) ?? 0
        if size > 0, size + data.count > sizeLimit / 2 {
            try? manager.removeItem(at: previous)
            try? manager.moveItem(at: current, to: previous)
        }
        if let handle = try? FileHandle(forWritingTo: current) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: current)
            // It names transfers and addresses, so it stays on this device.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var url = current
            try? url.setResourceValues(values)
        }
    }

    func last(_ count: Int) -> [LogEntryItem] {
        guard count > 0 else { return [] }
        let decoder = JSONDecoder()
        func decodeTail(of url: URL, limit: Int) -> [Line] {
            guard limit > 0, let data = try? Data(contentsOf: url) else { return [] }
            // iOS can end the app in the middle of a line.
            return data.split(separator: UInt8(ascii: "\n")).suffix(limit).compactMap { try? decoder.decode(Line.self, from: $0) }
        }
        let newest = decodeTail(of: current, limit: count)
        let lines: [Line]
        if newest.count >= count {
            lines = newest
        } else {
            lines = decodeTail(of: previous, limit: count - newest.count) + newest
        }
        return lines.suffix(count).map {
            LogEntryItem(level: LogSeverity(rawValue: $0.level) ?? .info, timestamp: $0.time, name: $0.name, message: $0.message)
        }
    }

    func clear() {
        for url in [previous, current] { try? FileManager.default.removeItem(at: url) }
    }
}
