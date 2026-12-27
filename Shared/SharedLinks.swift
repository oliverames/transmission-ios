import Foundation

/// Torrent files and links sent with the share sheet. iOS doesn't let the share extension open the app,
/// so they wait in the shared app group container until the app is opened.
enum SharedLinks {
    enum Item: Codable, Equatable, Sendable {
        case torrent(Data)
        /// A magnet link or the web address of a torrent file.
        case link(URL)
    }

    static var folder: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "TRAppGroupIdentifier") as? String else { return nil }
        return FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appending(path: "Shared", directoryHint: .isDirectory)
    }

    static func save(_ item: Item, in folder: URL? = folder) throws {
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Named by time, so they are added in the order they were shared.
        let name = "\(Int(Date.now.timeIntervalSince1970 * 1000))-\(UUID().uuidString)"
        try JSONEncoder().encode(item).write(to: folder.appending(path: name), options: .atomic)
    }

    /// Everything that waits. Each is handed out once.
    static func take(from folder: URL? = folder) -> [Item] {
        guard let folder,
              let files = try? FileManager.default.contentsOfDirectory(
                  at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
              )
        else { return [] }
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file in
            guard let data = try? Data(contentsOf: file) else { return nil }
            try? FileManager.default.removeItem(at: file)
            return try? JSONDecoder().decode(Item.self, from: data)
        }
    }
}
