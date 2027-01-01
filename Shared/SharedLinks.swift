import Foundation

/// Torrent files and links sent with the share sheet. iOS doesn't let the share extension open the app,
/// so they wait in the shared app group container until the app is open.
enum SharedLinks {
    enum Item: Codable, Equatable, Sendable {
        case torrent(Data)
        /// A magnet link or the web address of a torrent file.
        case link(URL)
    }

    /// Far more than any torrent file needs. An address or a file can turn out to be the download itself.
    static let largestTorrentFile = 50_000_000

    private static var group: String? { Bundle.main.object(forInfoDictionaryKey: "TRAppGroupIdentifier") as? String }

    static var folder: URL? {
        group.flatMap(FileManager.default.containerURL)?.appending(path: "Shared", directoryHint: .isDirectory)
    }

    static func save(_ item: Item, in folder: URL? = folder) throws {
        switch item {
        case .torrent(let data): try data.write(to: newFile(in: folder, extension: "torrent"), options: .atomic)
        case .link(let url): try Data(url.absoluteString.utf8).write(to: newFile(in: folder, extension: "link"), options: .atomic)
        }
    }

    /// Copies a torrent file without reading it, because iOS gives a share extension little memory.
    static func save(torrentFile file: URL, in folder: URL? = folder) throws {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize else { throw CocoaError(.fileReadUnknown) }
        guard size <= largestTorrentFile else { throw CocoaError(.fileReadTooLarge) }
        let target = try newFile(in: folder, extension: "torrent")
        // The app must not find half a file, and it ignores hidden ones.
        let unfinished = target.deletingLastPathComponent().appending(path: ".\(target.lastPathComponent)")
        do {
            try FileManager.default.copyItem(at: file, to: unfinished)
            try FileManager.default.moveItem(at: unfinished, to: target)
        } catch {
            try? FileManager.default.removeItem(at: unfinished)
            throw error
        }
    }

    /// Named by time, so they are added in the order they were shared.
    private static func newFile(in folder: URL?, extension type: String) throws -> URL {
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "\(Int(Date.now.timeIntervalSince1970 * 1000))-\(UUID().uuidString).\(type)")
    }

    /// The first magnet link in a text, or the web address that is all of it.
    static func link(in text: String) -> URL? {
        if let magnet = text.firstMatch(of: /(?i)magnet:\?[^\s"<>]+/) {
            let trimmed = String(magnet.output).trimmingCharacters(in: CharacterSet(charactersIn: ").,'\"]"))
            if let url = URL(string: trimmed) { return url }
        }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else { return nil }
        return url
    }

    /// Everything that waits. Each is handed out once.
    static func take(from folder: URL? = folder) -> [Item] {
        guard let folder,
              let entries = try? FileManager.default.contentsOfDirectory(
                  at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey], options: []
              )
        else { return [] }
        let cutoff = Date.now.addingTimeInterval(-300)
        var ready: [URL] = []
        for entry in entries {
            if entry.lastPathComponent.hasPrefix(".") {
                if let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   modified < cutoff {
                    try? FileManager.default.removeItem(at: entry)
                }
                continue
            }
            ready.append(entry)
        }
        return ready.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file in
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true, (values?.fileSize ?? Int.max) <= largestTorrentFile else {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            guard let data = try? Data(contentsOf: file) else { return nil }
            try? FileManager.default.removeItem(at: file)
            return switch file.pathExtension {
            case "torrent": .torrent(data)
            case "link": URL(string: String(decoding: data, as: UTF8.self)).map { .link($0) }
            // Saved by build 6 or earlier.
            default: try? JSONDecoder().decode(Item.self, from: data)
            }
        }
    }

    private actor TakeQueue {
        func take(from folder: URL?) -> [Item] { SharedLinks.take(from: folder) }
    }
    private static let takeQueue = TakeQueue()

    static func takeInBackground() async -> [Item] {
        await takeQueue.take(from: folder)
    }

    // MARK: - Telling the open app

    private static var signal: CFNotificationName? { group.map { CFNotificationName("\($0).shared" as CFString) } }
    private static let arrived = Notification.Name("TRSharedLinkArrived")
    @MainActor private static var observerToken: NSObjectProtocol?
    @MainActor private static var isDarwinRegistered = false
    private final class ObserverToken: Sendable {}
    @MainActor private static let darwinObserver = ObserverToken()

    static func announce() {
        guard let signal else { return }
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), signal, nil, nil, true)
    }

    /// Calls this each time the share extension has saved something, for as long as the app runs.
    @MainActor
    static func whenOneArrives(_ action: @escaping @MainActor () -> Void) {
        guard let signal else { return }
        if let observerToken {
            NotificationCenter.default.removeObserver(observerToken)
        }
        observerToken = NotificationCenter.default.addObserver(forName: arrived, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        guard !isDarwinRegistered else { return }
        isDarwinRegistered = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(darwinObserver).toOpaque(),
            { _, _, _, _, _ in
                NotificationCenter.default.post(name: SharedLinks.arrived, object: nil)
            },
            signal.rawValue,
            nil,
            .deliverImmediately
        )
    }
}
