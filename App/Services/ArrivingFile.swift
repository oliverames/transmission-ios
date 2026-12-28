import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// A file of a transfer that can be read while it downloads. Reading waits for what has not arrived and has it downloaded next.
@MainActor
final class ArrivingFile {
    struct Gone: LocalizedError {
        var errorDescription: String? { String(localized: "The file is no longer there.") }
    }

    let name: String
    let size: UInt64
    /// How many bytes are there from an offset on, at most a limit, or a negative number if the file is gone.
    private let ready: (_ offset: UInt64, _ limit: UInt64, _ asksFirst: Bool) async -> Int64
    private let url: () -> URL?

    private var lastRead = 0
    private var waiting: Set<Int> = []

    init(name: String, size: UInt64, url: @escaping () -> URL?, ready: @escaping (UInt64, UInt64, Bool) async -> Int64) {
        self.name = name
        self.size = size
        self.url = url
        self.ready = ready
    }

    func hasArrived(at offset: UInt64) async -> Bool { await ready(offset, 1, false) > 0 }

    /// At least one byte from `offset` on, as soon as there is one.
    func read(at offset: UInt64, upTo limit: Int) async throws -> Data {
        lastRead += 1
        let read = lastRead
        waiting.insert(read)
        defer { waiting.remove(read) }

        var failures = 0
        while true {
            try Task.checkCancellation()
            // Players read in several places at once. The newest is where someone went.
            let count = await ready(offset, UInt64(limit), read == waiting.max())
            guard count >= 0 else { throw Gone() }
            if count > 0 {
                if let url = url(), let data = await Self.bytes(of: url, at: offset, count: Int(count)), !data.isEmpty { return data }
                // A finished file gets its final name, and can be moved, between the two questions.
                failures += 1
                if failures > 10 { throw Gone() }
            }
            try await Task.sleep(for: .milliseconds(300))
        }
    }

    @concurrent
    private static func bytes(of url: URL, at offset: UInt64, count: Int) async -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        try? file.seek(toOffset: offset)
        return try? file.read(upToCount: count)
    }

    enum Playback {
        /// iOS plays it.
        case here
        /// A film or song that needs another app.
        case elsewhere
    }

    /// `nil` if it is no film or song.
    nonisolated static func playback(ofFileNamed name: String) -> Playback? {
        let ending = (name as NSString).pathExtension.lowercased()
        if otherFormats.contains(ending) { return .elsewhere }
        guard let type = UTType(filenameExtension: ending), type.conforms(to: .audiovisualContent) else { return nil }
        return AVURLAsset.audiovisualTypes().contains { $0.rawValue == type.identifier } ? .here : .elsewhere
    }

    /// iOS knows neither these nor, for some, that they are films or songs.
    private nonisolated static let otherFormats: Set<String> = [
        "mkv", "webm", "avi", "wmv", "flv", "ogv", "ogm", "divx", "rmvb", "mka", "ogg", "opus", "wma", "ape",
    ]
}
