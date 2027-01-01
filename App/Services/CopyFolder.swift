import Foundation

/// A folder the user picked in the system's folder picker, remembered across launches.
struct CopyFolder: Codable, Hashable, Sendable {
    let name: String
    private var bookmark: Data

    init(url: URL) throws {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        name = url.lastPathComponent
        bookmark = try url.bookmarkData()
    }

    /// A bookmark goes stale when the folder is renamed or moved, and can stop working later.
    @concurrent
    func renewedIfStale() async -> CopyFolder? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale), isStale else { return nil }
        return try? CopyFolder(url: url)
    }

    func withAccess<Result>(_ body: (URL) throws -> Result) throws -> Result {
        var isStale = false
        let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
        let hasAccess = folder.startAccessingSecurityScopedResource()
        defer { if hasAccess { folder.stopAccessingSecurityScopedResource() } }
        return try body(folder)
    }

    /// Places copies of finished files here, never replacing anything. The engine keeps downloading to and seeding
    /// from the app's own folder, because an app in the background cannot rely on a folder that iCloud Drive or
    /// another app manages. A copy on the same volume takes no extra space.
    ///
    /// - Parameters:
    ///   - files: Each file and its path within the transfer, such as `Album/01.flac`.
    ///   - id: Identifies the transfer, so a copy that was cut short is replaced and not left behind.
    /// - Returns: The new file or folder.
    private static let ioQueue = DispatchQueue(label: "org.transmissionbt.transmission.ios.copyfolder", qos: .utility)

    @concurrent
    func copy(_ files: [(url: URL, path: String)], id: String) async throws -> URL {
        let bookmark = self.bookmark
        return try await withCheckedThrowingContinuation { continuation in
            Self.ioQueue.async {
                do {
                    var isStale = false
                    let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
                    let hasAccess = folder.startAccessingSecurityScopedResource()
                    defer { if hasAccess { folder.stopAccessingSecurityScopedResource() } }

                    guard let rootName = files.first?.path.split(separator: "/").first.map(String.init) else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    let isDirectory = files.count > 1 || files[0].path.contains("/")
                    var coordinationError: NSError?
                    var result: Result<URL, any Error> = .failure(CocoaError(.fileWriteUnknown))
                    NSFileCoordinator().coordinate(writingItemAt: folder, options: [], error: &coordinationError) { folder in
                        result = Result {
                            let staging = folder.appending(path: ".Transmission-\(id)", directoryHint: .isDirectory)
                            let manager = FileManager.default
                            try? manager.removeItem(at: staging)
                            defer { try? manager.removeItem(at: staging) }
                            for file in files {
                                let target = staging.appending(path: file.path)
                                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                                try manager.copyItem(at: file.url, to: target)
                            }
                            let destination = Self.unusedURL(for: rootName, in: folder, isDirectory: isDirectory)
                            try manager.moveItem(at: staging.appending(path: rootName), to: destination)
                            return destination
                        }
                    }
                    if let coordinationError { throw coordinationError }
                    continuation.resume(returning: try result.get())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Adds a number the way Files does: `Notes.txt`, `Notes 2.txt`, `Ubuntu.24.04 2`.
    private static func unusedURL(for name: String, in folder: URL, isDirectory: Bool) -> URL {
        let original = folder.appending(path: name)
        let base = isDirectory ? name : original.deletingPathExtension().lastPathComponent
        let suffix = (isDirectory || original.pathExtension.isEmpty) ? "" : ".\(original.pathExtension)"
        var candidate = original
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appending(path: "\(base) \(number)\(suffix)")
            number += 1
        }
        return candidate
    }
}
