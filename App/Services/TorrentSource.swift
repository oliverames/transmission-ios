import Foundation

/// Why something could not be added, in words for the person who tried.
struct AddProblem: LocalizedError {
    var errorDescription: String?
    var isOffline = false

    static let notATorrent = Self(errorDescription: String(localized: "This is not a torrent file."))
}

extension PendingTorrentAdd {
    static let largestTorrentFile = SharedLinks.largestTorrentFile
    private static let readQueue = DispatchQueue(label: "org.transmissionbt.transmission.ios.torrentsource", qos: .userInitiated)

    /// Reads a torrent file, first downloading it if it is only in iCloud.
    @concurrent
    static func read(_ url: URL) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            readQueue.async {
                var coordinationError: NSError?
                var result: Result<Data, any Error> = .failure(CocoaError(.fileReadUnknown))
                NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { url in
                    result = Result {
                        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard size <= largestTorrentFile else { throw AddProblem.notATorrent }
                        return try Data(contentsOf: url)
                    }
                }
                if let coordinationError {
                    continuation.resume(throwing: coordinationError)
                } else {
                    continuation.resume(with: result)
                }
            }
        }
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
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else {
            throw AddProblem(errorDescription: String(localized: "Please enter a valid http, https, or magnet URL."))
        }
        try self.init(torrent: await Self.download(url))
    }

    @concurrent
    private static func download(_ url: URL) async throws -> Data {
        do {
            return try await BoundedDownload.fetch(URLRequest(url: url), limit: largestTorrentFile, oversizeError: AddProblem.notATorrent)
        } catch let error as URLError {
            throw AddProblem(
                errorDescription: String(localized: "Download failed: \(error.localizedDescription)"),
                isOffline: [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code)
            )
        }
    }
}

/// Downloads an HTTP(S) body in whole network chunks, cancelling immediately if it exceeds `limit`.
enum BoundedDownload {
    static func fetch(_ request: URLRequest, limit: Int, oversizeError: AddProblem) async throws -> Data {
        let delegate = Collector(limit: limit, oversizeError: oversizeError)
        let task = URLSession.shared.dataTask(with: request)
        task.delegate = delegate
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(task: task, continuation: continuation)
            }
        } onCancel: {
            delegate.cancel()
        }
    }

    private final class Collector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let limit: Int
        private let oversizeError: AddProblem
        private let lock = NSLock()
        private var task: URLSessionDataTask?
        private var continuation: CheckedContinuation<Data, any Error>?
        private var completedResult: Result<Data, any Error>?
        private var isCancelled = false
        private var data = Data()
        private var rejectedError: (any Error)?

        init(limit: Int, oversizeError: AddProblem) {
            self.limit = limit
            self.oversizeError = oversizeError
        }

        func start(task: URLSessionDataTask, continuation: CheckedContinuation<Data, any Error>) {
            lock.lock()
            self.task = task
            if let completedResult {
                self.completedResult = nil
                lock.unlock()
                continuation.resume(with: completedResult)
                return
            }
            if isCancelled {
                lock.unlock()
                task.cancel()
                continuation.resume(throwing: CancellationError())
                return
            }
            self.continuation = continuation
            lock.unlock()
            task.resume()
        }

        func cancel() {
            lock.lock()
            isCancelled = true
            let task = self.task
            let cont = continuation
            continuation = nil
            lock.unlock()
            task?.cancel()
            cont?.resume(throwing: CancellationError())
        }

        private func finish(_ result: Result<Data, any Error>) {
            lock.lock()
            if let cont = continuation {
                continuation = nil
                lock.unlock()
                cont.resume(with: result)
            } else if !isCancelled {
                completedResult = result
                lock.unlock()
            } else {
                lock.unlock()
            }
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let err = AddProblem(errorDescription: String(localized: "Server returned HTTP \(String(http.statusCode))."))
                lock.lock()
                rejectedError = err
                lock.unlock()
                completionHandler(.cancel)
                return
            }
            if response.expectedContentLength > Int64(limit) {
                lock.lock()
                rejectedError = oversizeError
                lock.unlock()
                completionHandler(.cancel)
                return
            }
            if response.expectedContentLength > 0 {
                lock.lock()
                data.reserveCapacity(Int(response.expectedContentLength))
                lock.unlock()
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            lock.lock()
            let nextCount = data.count + chunk.count
            if nextCount > limit {
                rejectedError = oversizeError
                lock.unlock()
                dataTask.cancel()
                return
            }
            data.append(chunk)
            lock.unlock()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            lock.lock()
            let rejected = rejectedError
            let collected = data
            lock.unlock()
            if let rejected {
                finish(.failure(rejected))
            } else if let error {
                finish(.failure(error))
            } else {
                finish(.success(collected))
            }
        }
    }
}
