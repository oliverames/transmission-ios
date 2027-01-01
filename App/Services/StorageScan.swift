import Foundation

/// What the files in Downloads are for.
struct StorageReport: Equatable, Sendable {
    /// A file or folder that no transfer uses, such as one left after its transfer was removed from the list.
    struct Leftover: Identifiable, Hashable, Sendable {
        /// The path from Downloads.
        let path: String
        let size: UInt64
        let isFolder: Bool
        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
        /// The folder it is in, or `nil` when that is Downloads itself.
        var folder: String? {
            let folder = (path as NSString).deletingLastPathComponent
            return folder.isEmpty ? nil : folder
        }
    }

    var finished: UInt64 = 0
    var unfinished: UInt64 = 0
    /// The largest first.
    var leftovers: [Leftover] = []

    var leftoverSize: UInt64 { leftovers.reduce(0) { $0 + $1.size } }
}

/// Sorts the files in Downloads by what still uses them. Everything a transfer or a group may need is left alone.
struct StorageScan: Sendable {
    /// The hidden folder in Downloads that the engine can keep unfinished files in.
    static let incompleteFolder = ".incomplete"

    private let root: URL
    /// The files and folders of transfers, and whether the transfer is complete.
    private var contents: [String: Bool] = [:]
    /// Folders that stay although nothing may be in them, and all folders above something that is used.
    private var folders: Set<String> = [""]
    /// Folders that nothing is listed from, whatever is in them.
    private var untouched: Set<String> = []

    init(root: URL) {
        self.root = root
    }

    /// Paths are compared like this, because taking two names for the same one is the safe mistake.
    private static func key(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }

    mutating func keepFolder(_ path: String) {
        var path = Self.key(path)
        while !path.isEmpty, folders.insert(path).inserted {
            path = (path as NSString).deletingLastPathComponent
        }
    }

    mutating func leaveAlone(_ path: String) {
        keepFolder(path)
        untouched.insert(Self.key(path))
    }

    /// - Parameters:
    ///   - names: What the transfer has in its folder: its own name and the first part of the path of each of its files.
    ///   - directories: Every folder its files may be in.
    mutating func add(names: Set<String>, in directories: [String], isComplete: Bool) {
        let downloads = DownloadFolders(root: root)
        for directory in Set(directories) where !directory.isEmpty {
            guard let folder = downloads.path(of: directory) else { continue }
            keepFolder(folder)
            for name in names where !name.isEmpty {
                let path = Self.key(folder.isEmpty ? name : "\(folder)/\(name)")
                // An unfinished file has ".part" at the end.
                for path in [path, path + ".part"] { contents[path] = isComplete && contents[path] != false }
            }
        }
    }

    @concurrent
    func report() async -> StorageReport { makeReport() }

    /// Deletes those that still nothing uses, and returns the names of any that are still there.
    @concurrent
    func delete(_ leftovers: [StorageReport.Leftover]) async -> [String] {
        return leftovers.filter { leftover in
            guard isUnused(path: leftover.path) else { return true }
            do {
                try FileManager.default.removeItem(at: root.appending(path: leftover.path))
                return false
            } catch {
                return true
            }
        }.map(\.name)
    }

    /// Checks whether `path` is still an unused leftover without measuring file sizes across Downloads.
    private func isUnused(path: String) -> Bool {
        guard !untouched.contains("") else { return false }
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return false }
        var running = ""
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            if part.hasPrefix("."), !(running.isEmpty && part == Self.incompleteFolder && !isLast) {
                return false
            }
            running = running.isEmpty ? part : "\(running)/\(part)"
            let key = Self.key(running)
            if contents[key] != nil || untouched.contains(key) {
                return false
            }
            if isLast {
                let item = root.appending(path: path)
                let isFolder = Self.isFolder(item)
                if isFolder, part == Self.incompleteFolder || folders.contains(key) {
                    return false
                }
                var st = stat()
                return lstat(item.path, &st) == 0
            } else if part != Self.incompleteFolder, !folders.contains(key) {
                return false
            }
        }
        return false
    }

    private func makeReport() -> StorageReport {
        var report = StorageReport()
        visit("", lists: !untouched.contains(""), into: &report)
        report.leftovers.sort { ($1.size, $0.path) < ($0.size, $1.path) }
        return report
    }

    /// - Parameter lists: Whether what nothing uses is a leftover here. Transfers count everywhere.
    private func visit(_ folder: String, lists: Bool, into report: inout StorageReport) {
        guard !Task.isCancelled else { return }
        let url = folder.isEmpty ? root : root.appending(path: folder, directoryHint: .isDirectory)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        for name in names where !name.hasPrefix(".") || (folder.isEmpty && name == Self.incompleteFolder) {
            if Task.isCancelled { return }
            let path = folder.isEmpty ? name : "\(folder)/\(name)"
            let item = root.appending(path: path)
            let isFolder = Self.isFolder(item)
            if let isComplete = contents[Self.key(path)] {
                let size = Self.size(of: item)
                if isComplete { report.finished += size } else { report.unfinished += size }
            } else if isFolder, name == Self.incompleteFolder || folders.contains(Self.key(path)) {
                visit(path, lists: lists && !untouched.contains(Self.key(path)), into: &report)
            } else if lists, !untouched.contains(Self.key(path)) {
                let size = Self.size(of: item)
                if size > 0 { report.leftovers.append(.init(path: path, size: size, isFolder: isFolder)) }
            }
        }
    }

    /// A link counts as a file, so nothing it leads to is measured or deleted.
    private static func isFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true
    }

    /// The space it takes. An unfinished file can be longer than that.
    private static func size(of url: URL) -> UInt64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        func size(_ url: URL) -> UInt64 { UInt64(max(0, (try? url.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)) }
        guard isFolder(url) else { return size(url) }
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: UInt64 = 0
        for case let file as URL in files {
            if Task.isCancelled { return total }
            total += size(file)
        }
        return total
    }
}
