import BackgroundTasks
import Foundation
import Network
import UIKit
import UniformTypeIdentifiers

/// An app that plays what iOS can't, and opens a web address.
enum OtherPlayer: String, CaseIterable, Identifiable {
    case vlc = "VLC"
    case infuse = "Infuse"

    var id: Self { self }

    func link(for address: URL) -> URL? {
        var link = URLComponents(string: self == .vlc ? "vlc-x-callback://x-callback-url/stream" : "infuse://x-callback-url/play")
        link?.queryItems = [URLQueryItem(name: "url", value: address.absoluteString)]
        return link?.url
    }

    @MainActor static var installed: [Self] {
        allCases.filter { player in
            URL(string: "http://127.0.0.1").flatMap(player.link).map(UIApplication.shared.canOpenURL) ?? false
        }
    }
}

/// Serves one file to another app on this device, while it downloads. Nothing outside the device can reach it, and other
/// apps can't guess the address.
@MainActor
final class FileServer {
    static let shared = FileServer()

    private nonisolated static let ioQueue = DispatchQueue(label: "org.transmissionbt.transmission.ios.fileserver", qos: .userInitiated)

    private var listener: NWListener?
    private var listenerIsTerminal = false
    private var file: ArrivingFile?
    private var path = ""
    private var lastPort: NWEndpoint.Port?
    private var connections: [ObjectIdentifier: (connection: NWConnection, work: Task<Void, Never>)] = [:]
    private var time: ServingTime?
    private var player: OtherPlayer?
    private var servedAt = Date.distantPast

    private init() {
        // iOS can close the port of an app that it suspended, and the other app still has the address.
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.shared.appBecameActive() }
        }
    }

    private func appBecameActive() {
        guard let player, let file else { return }
        // Nobody watches it anymore.
        guard servedAt.timeIntervalSinceNow > -3600 else { return stop() }
        Task {
            try? await listenAgain()
            if self.file === file, time == nil { time = servingTime(for: file, in: player) }
        }
    }

    private func servingTime(for file: ArrivingFile, in player: OtherPlayer) -> ServingTime {
        // The address stays, so opening Transmission again is enough to go on.
        ServingTime(fileName: file.name, player: player) { [weak self] in self?.time = nil }
    }

    /// Opens the file in another app, and keeps serving it there for as long as iOS allows.
    func open(_ file: ArrivingFile, in player: OtherPlayer) async -> Bool {
        guard let address = try? await serve(file), let link = player.link(for: address) else { return false }
        self.player = player
        servedAt = .now
        time = servingTime(for: file, in: player)
        guard await UIApplication.shared.open(link) else {
            stop()
            return false
        }
        return true
    }

    /// Starts serving `file` in place of the last one, and returns its address.
    func serve(_ file: ArrivingFile) async throws -> URL {
        stop()
        self.file = file
        path = "/\(UUID().uuidString)/"
        do {
            try await listen(on: .any)
            guard let port = listener?.port, let address = URL(string: "http://127.0.0.1:\(port.rawValue)\(path)") else {
                throw URLError(.cannotFindHost)
            }
            return address.appending(path: file.name)
        } catch {
            if self.file === file { stop() }
            throw error
        }
    }

    /// Opens the same port again. What is being sent goes on.
    func listenAgain() async throws {
        guard let old = listener, let port = old.port ?? lastPort else { return }
        if !listenerIsTerminal {
            let ends = AsyncStream<Void> { continuation in
                old.stateUpdateHandler = { state in
                    if case .cancelled = state { continuation.finish() }
                }
            }
            old.cancel()
            // One that failed may not say that it is cancelled.
            let limit = Task { try? await Task.sleep(for: .seconds(1)) }
            let end = Task {
                for await _ in ends {}
                limit.cancel()
            }
            await limit.value
            end.cancel()
        } else {
            old.cancel()
        }
        guard listener === old else { return }
        try await listen(on: port)
    }

    private func listen(on port: NWEndpoint.Port) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listenerIsTerminal = false
        listener.newConnectionHandler = { connection in
            MainActor.assumeIsolated { Self.shared.accept(connection, on: listener) }
        }
        let states = AsyncStream<NWListener.State> { continuation in
            listener.stateUpdateHandler = { state in
                continuation.yield(state)
            }
        }
        listener.start(queue: .main)
        do {
            for await state in states {
                if case .ready = state { break }
                if case .failed(let error) = state { throw error }
                if case .waiting(let error) = state { throw error }
                if case .cancelled = state { throw CancellationError() }
            }
        } catch {
            listener.cancel()
            if self.listener === listener {
                self.listener = nil
                listenerIsTerminal = true
            }
            throw error
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            MainActor.assumeIsolated {
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .failed, .cancelled:
                    self.listenerIsTerminal = true
                default:
                    break
                }
            }
        }
        lastPort = listener.port
    }

    func stop() {
        listener?.cancel()
        listener = nil
        listenerIsTerminal = true
        lastPort = nil
        file = nil
        player = nil
        for (connection, work) in connections.values {
            work.cancel()
            connection.cancel()
        }
        connections = [:]
        let time = time
        self.time = nil
        time?.end()
    }

    private func accept(_ connection: NWConnection, on listener: NWListener) {
        guard listener === self.listener, let file else { return connection.cancel() }
        let key = ObjectIdentifier(connection)
        connection.start(queue: Self.ioQueue)
        let work = Task.detached(priority: .userInitiated) { [path] in
            await Self.answer(connection, file: file, path: path) { bytes in
                Task { @MainActor in
                    let server = Self.shared
                    server.servedAt = .now
                    server.time?.served(bytes, of: file.size)
                }
            }
            connection.cancel()
            await MainActor.run {
                Self.shared.connections[key] = nil
            }
        }
        connections[key] = (connection, work)
    }

    private nonisolated static func answer(
        _ connection: NWConnection, file: ArrivingFile, path: String, served: @escaping @Sendable (UInt64) -> Void
    ) async {
        guard let text = await head(of: connection), let request = FileRequest(text) else { return }
        guard request.path.hasPrefix(path) else {
            return await send("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", isLast: true, on: connection)
        }
        let fileSize = file.size
        let fileName = file.name
        guard let range = request.range(ofSize: fileSize) else {
            return await send(
                "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(fileSize)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                isLast: true, on: connection
            )
        }
        let type = UTType(filenameExtension: (fileName as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        var head = "HTTP/1.1 \(request.rangeText == nil ? "200 OK" : "206 Partial Content")\r\nContent-Type: \(type)\r\n"
            + "Accept-Ranges: bytes\r\nContent-Length: \(range.count)\r\nConnection: close\r\n"
        if request.rangeText != nil { head += "Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(fileSize)\r\n" }
        await send(head + "\r\n", isLast: request.isHead || range.isEmpty, on: connection)
        guard !request.isHead, !range.isEmpty else { return }

        // A player that goes elsewhere in the film closes the connection, perhaps while this waits for a piece.
        let body = Task.detached(priority: .userInitiated) {
            var offset = range.lowerBound
            var unreported: UInt64 = 0
            var lastReported = ContinuousClock.now
            while offset < range.upperBound {
                let count = Int(min(512_000, range.upperBound - offset))
                guard let data = try? await file.read(at: offset, upTo: count) else { break }
                offset += UInt64(data.count)
                guard await send(data, isLast: offset == range.upperBound, on: connection) else { break }
                unreported += UInt64(data.count)
                let now = ContinuousClock.now
                if now - lastReported >= .milliseconds(500) || offset == range.upperBound {
                    served(unreported)
                    unreported = 0
                    lastReported = now
                }
            }
            if unreported > 0 { served(unreported) }
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in body.cancel() }
        await withTaskCancellationHandler { await body.value } onCancel: { body.cancel() }
    }

    private nonisolated static func head(of connection: NWConnection) async -> String? {
        var head = Data()
        while head.count < 16_384 {
            let part: Data? = await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { data, _, _, _ in continuation.resume(returning: data) }
            }
            guard let part, !part.isEmpty else { return nil }
            head += part
            if head.range(of: Data("\r\n\r\n".utf8)) != nil { return String(decoding: head, as: UTF8.self) }
        }
        return nil
    }

    private nonisolated static func send(_ text: String, isLast: Bool, on connection: NWConnection) async {
        _ = await send(Data(text.utf8), isLast: isLast, on: connection)
    }

    /// Returns once there is room for more, so a slow player doesn't fill the memory.
    /// Everything goes on one stream, because another message would wait for the first to end.
    private nonisolated static func send(_ data: Data, isLast: Bool, on connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, contentContext: .defaultStream, isComplete: isLast, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }
}

/// The parts of a web request that matter for a file.
struct FileRequest {
    let isHead: Bool
    let path: String
    let rangeText: String?

    init?(_ text: String) {
        let lines = text.components(separatedBy: "\r\n")
        let words = lines[0].split(separator: " ")
        guard words.count == 3, words[0] == "GET" || words[0] == "HEAD" else { return nil }
        isHead = words[0] == "HEAD"
        path = String(words[1])
        rangeText = lines.dropFirst().lazy.map { $0.split(separator: ":", maxSplits: 1) }
            .first { $0.count == 2 && $0[0].lowercased() == "range" }
            .map { $0[1].trimmingCharacters(in: .whitespaces) }
    }

    /// What to send, or `nil` if the file has nothing of what was asked for.
    func range(ofSize size: UInt64) -> Range<UInt64>? {
        guard let rangeText else { return 0..<size }
        guard rangeText.count >= 6, rangeText.prefix(6).lowercased() == "bytes=", !rangeText.contains(",") else { return nil }
        let parts = rangeText.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let start: UInt64?
        if parts[0].isEmpty {
            start = nil
        } else {
            guard let parsed = UInt64(parts[0]) else { return nil }
            start = parsed
        }
        let end: UInt64?
        if parts[1].isEmpty {
            end = nil
        } else {
            guard let parsed = UInt64(parts[1]) else { return nil }
            end = parsed
        }
        switch (start, end) {
        case let (start?, end?): return start < size && start <= end ? start..<min(end, size - 1) + 1 : nil
        case let (start?, nil): return start < size ? start..<size : nil
        case let (nil, last?): return last > 0 && size > 0 ? size - min(last, size)..<size : nil
        case (nil, nil): return nil
        }
    }
}

/// Time from iOS to keep serving a file while another app plays it. iOS shows it as a task and can end it.
@MainActor
private final class ServingTime {
    private static let prefix = "\(BackgroundTransferCoordinator.continuedTaskPrefix).play"

    private let identifier = "\(prefix).\(UUID().uuidString.prefix(8))"
    private let title: String
    private let subtitle: String
    private let whenOver: () -> Void
    private var task: BGContinuedProcessingTask?
    private var isEnded = false
    private var bytes = 0.0
    private var share = 0.0
    private var movedAt = Date.now
    private var lastProgressUpdate = Date.distantPast
    private var watch: Task<Void, Never>?

    init(fileName: String, player: OtherPlayer, whenOver: @escaping () -> Void) {
        title = fileName
        subtitle = String(localized: "Playing in \(player.rawValue)")
        self.whenOver = whenOver
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            Task { @MainActor in
                guard let self, let task = task as? BGContinuedProcessingTask else { return task.setTaskCompleted(success: true) }
                self.begin(task)
            }
        }
        guard registered else {
            end()
            return
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .queue
        let id = identifier
        Task { [weak self] in
            do {
                try await BGTaskScheduler.shared.submitTaskRequest(request)
                if self?.isEnded != false {
                    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
                }
            } catch {
                self?.end()
            }
        }
    }

    private func begin(_ task: BGContinuedProcessingTask) {
        guard !isEnded else { return task.setTaskCompleted(success: true) }
        self.task = task
        task.progress.totalUnitCount = BackgroundDownload.units
        task.progress.completedUnitCount = Int64(share * Double(BackgroundDownload.units))
        movedAt = .now
        task.expirationHandler = { @Sendable [weak self] in
            Task { @MainActor in self?.end() }
        }
        // iOS shows a task that stands still as failed, so give the time back before that. The address keeps working while the app runs.
        watch = Task { [weak self] in
            while !Task.isCancelled, let self, self.movedAt.timeIntervalSinceNow > -DownloadPulse.patience {
                try? await Task.sleep(for: .seconds(1))
            }
            guard !Task.isCancelled else { return }
            self?.end()
        }
    }

    /// Players jump around in a file, and often read its end first. So this goes up with every part sent and never gets full.
    func served(_ count: UInt64, of size: UInt64) {
        bytes += Double(count)
        share = bytes / (bytes + Double(max(size, 1)))
        let now = Date.now
        movedAt = now
        if now.timeIntervalSince(lastProgressUpdate) >= 0.5 {
            lastProgressUpdate = now
            task?.progress.completedUnitCount = Int64(share * Double(BackgroundDownload.units))
        }
    }

    func end() {
        guard !isEnded else { return }
        isEnded = true
        watch?.cancel()
        whenOver()
        if let task {
            task.setTaskCompleted(success: true)
        } else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
    }
}
