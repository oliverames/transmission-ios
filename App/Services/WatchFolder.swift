import Foundation

/// Where Transmission looks for `.torrent` files to add automatically.
enum WatchFolderLocation: Codable, Hashable, Sendable {
    /// `Transmission / Watch` inside the app's Documents folder, visible in the Files app.
    case builtIn
    /// Another folder chosen with the system folder picker.
    case external(CopyFolder)

    var name: String {
        switch self {
        case .builtIn: "Watch"
        case .external(let folder): folder.name
        }
    }

    var isExternal: Bool {
        if case .external = self { return true }
        return false
    }

    var externalFolder: CopyFolder? {
        if case .external(let folder) = self { return folder }
        return nil
    }
}

/// A `.torrent` file found in the watched folder, ready to be offered to the store.
struct WatchedTorrentFile: Sendable {
    let url: URL
    let data: Data
    let fingerprint: String
    /// Set when the file came from a security-scoped external folder so deleting it can re-acquire access.
    let externalFolder: CopyFolder?
}

/// Watches a folder for newly added `.torrent` files.
/// Scans on foreground/poll and observes directory writes for the built-in folder while active.
@MainActor
final class WatchFolderMonitor {
    private nonisolated(unsafe) var source: DispatchSourceFileSystemObject?
    private var watchedURL: URL?
    private var debounceTask: Task<Void, Never>?

    var isWatching: Bool { source != nil }

    deinit {
        source?.cancel()
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        source?.cancel()
        source = nil
        watchedURL = nil
    }

    func startWatching(url: URL, onChange: @escaping @MainActor () -> Void) {
        if watchedURL == url, source != nil { return }
        stop()

        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        watchedURL = url

        let dispatchSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename],
            queue: .main
        )
        dispatchSource.setEventHandler { [weak self, weak dispatchSource] in
            MainActor.assumeIsolated {
                guard let self, let dispatchSource, self.source === dispatchSource else { return }
                let flags = dispatchSource.data
                if flags.contains(.delete) || flags.contains(.rename) {
                    // The user deleted or renamed the watched folder; re-attach on the path.
                    self.stop()
                    self.startWatching(url: url, onChange: onChange)
                }
                // Wait briefly so files being copied into the watched folder finish writing before scanning.
                self.debounceTask?.cancel()
                self.debounceTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard let self, !Task.isCancelled, self.source != nil else { return }
                    onChange()
                }
            }
        }
        dispatchSource.setCancelHandler {
            close(fd)
        }
        source = dispatchSource
        dispatchSource.resume()
    }

    /// Reads `.torrent` files in `location` whose fingerprints are not in `seen`.
    @concurrent
    static func scan(
        location: WatchFolderLocation,
        builtInURL: URL,
        seen: Set<String>
    ) async -> [WatchedTorrentFile] {
        switch location {
        case .builtIn:
            try? FileManager.default.createDirectory(at: builtInURL, withIntermediateDirectories: true)
            return readTorrents(in: builtInURL, externalFolder: nil, seen: seen)
        case .external(let copyFolder):
            return (try? copyFolder.withAccess { folder in
                readTorrents(in: folder, externalFolder: copyFolder, seen: seen)
            }) ?? []
        }
    }

    private nonisolated static func readTorrents(
        in folder: URL,
        externalFolder: CopyFolder?,
        seen: Set<String>
    ) -> [WatchedTorrentFile] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var found: [WatchedTorrentFile] = []
        for url in urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            guard url.pathExtension.lowercased() == "torrent" else { continue }
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            let size = values.fileSize ?? 0
            let modified = Int(values.contentModificationDate?.timeIntervalSince1970 ?? 0)
            let fingerprint = "\(url.lastPathComponent)|\(size)|\(modified)"
            guard !seen.contains(fingerprint), size > 0, size <= 10_000_000 else { continue }
            let data: Data?
            if externalFolder != nil {
                var readData: Data?
                var coordError: NSError?
                NSFileCoordinator().coordinate(readingItemAt: url, error: &coordError) { coordinated in
                    readData = try? Data(contentsOf: coordinated)
                }
                data = readData
            } else {
                data = try? Data(contentsOf: url)
            }
            guard let data else { continue }
            found.append(WatchedTorrentFile(url: url, data: data, fingerprint: fingerprint, externalFolder: externalFolder))
        }
        return found
    }
}
