import Foundation

/// Why something could not be added, in words for the person who tried.
struct AddProblem: LocalizedError {
    var errorDescription: String?
    var isOffline = false

    static let notATorrent = Self(errorDescription: String(localized: "This is not a torrent file."))
}

extension PendingTorrentAdd {
    static let largestTorrentFile = SharedLinks.largestTorrentFile

    /// Reads a torrent file, first downloading it if it is only in iCloud.
    @concurrent
    static func read(_ url: URL) async throws -> Data {
        var coordinationError: NSError?
        var result: Result<Data, any Error> = .failure(CocoaError(.fileReadUnknown))
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { url in
            result = Result {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= largestTorrentFile else { throw AddProblem.notATorrent }
                return try Data(contentsOf: url)
            }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    init(torrent data: Data, sourceFileURL: URL? = nil, watchFolder: CopyFolder? = nil) throws {
        let preview = try TRSessionBridge.inspectTorrentData(data)
        self.init(
            data: data,
            magnetLink: nil,
            sourceFileURL: sourceFileURL,
            name: preview.name,
            hashString: preview.hashString,
            totalSize: preview.totalSize,
            pieceCount: preview.pieceCount,
            pieceSize: preview.pieceSize,
            isPrivate: preview.isPrivate,
            comment: preview.comment,
            creator: preview.creator,
            trackers: preview.trackers,
            files: preview.files.map { PendingTorrentFile(id: Int($0.index), path: $0.path, length: $0.length) },
            watchFolder: watchFolder
        )
    }

    init(magnet link: String) throws {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let preview = try? TRSessionBridge.inspectMagnetLink(link) else {
            throw AddProblem(errorDescription: String(localized: "This is not a complete magnet link. Copy the whole link, which starts with magnet:?"))
        }
        self.init(
            data: nil,
            magnetLink: link,
            sourceFileURL: nil,
            name: preview.name,
            hashString: preview.hashString,
            totalSize: 0,
            pieceCount: 0,
            pieceSize: 0,
            isPrivate: false,
            comment: "",
            creator: "",
            trackers: preview.trackers,
            files: []
        )
    }

    /// Takes a magnet link, or downloads the torrent file at a web address.
    @MainActor
    init(address: String) async throws {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.lowercased().hasPrefix("magnet:") {
            try self.init(magnet: address)
            return
        }
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()) else {
            throw AddProblem(errorDescription: String(localized: "Please enter a valid http, https, or magnet URL."))
        }
        try self.init(torrent: await Self.download(url))
    }

    @concurrent
    private static func download(_ url: URL) async throws -> Data {
        do {
            let (bytes, response) = try await URLSession.shared.bytes(from: url)
            defer { bytes.task.cancel() }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw AddProblem(errorDescription: String(localized: "Server returned HTTP \(String(http.statusCode))."))
            }
            guard response.expectedContentLength <= Int64(largestTorrentFile) else { throw AddProblem.notATorrent }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > largestTorrentFile { throw AddProblem.notATorrent }
            }
            return data
        } catch let error as URLError {
            throw AddProblem(
                errorDescription: String(localized: "Download failed: \(error.localizedDescription)"),
                isOffline: [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code)
            )
        }
    }
}
