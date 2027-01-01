import Foundation

/// Folders inside Downloads, named by their path from there. Downloads itself is "". Its name is not translated,
/// because the Files app shows the folder's real one.
struct DownloadFolders {
    struct Folder: Identifiable, Hashable {
        let path: String
        var id: String { path }
        var name: String { path.isEmpty ? "Downloads" : (path as NSString).lastPathComponent }
        var depth: Int { path.isEmpty ? 0 : path.split(separator: "/").count }
    }

    let root: URL

    /// What iOS can still make room for, including space it frees when an app needs it.
    var freeSpace: UInt64? {
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // iOS sometimes answers 0 to the first question although there is room.
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return UInt64(important) }
        return values?.volumeAvailableCapacity.map { UInt64(max(0, $0)) }
    }

    /// Whether another file or folder has the name that a transfer's file or folder is about to get.
    /// Throws when a folder is there but can't be read, because nobody can tell then.
    static func isTaken(_ newName: String, renaming path: String, in directories: [String]) throws -> Bool {
        try directories.contains { directory in
            let old = URL(filePath: directory).appending(path: path)
            let folder = old.deletingLastPathComponent()
            let names: [String]
            do {
                names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            } catch CocoaError.fileReadNoSuchFile {
                return false
            }
            // An unfinished file has ".part" at the end. Changing only capitals finds the file itself.
            let own = [old.lastPathComponent, old.lastPathComponent + ".part"]
            return names.contains { name in
                !own.contains(name) && [newName, newName + ".part"].contains { $0.lowercased() == name.lowercased() }
            }
        }
    }

    /// A folder as people see it in the Files app, such as "Downloads › Linux".
    static func shown(_ path: String) -> String {
        (["Downloads"] + path.split(separator: "/").map(String.init)).joined(separator: " › ")
    }

    /// The path without stray slashes and spaces, or `nil` when it would lead out of Downloads or can't be a folder.
    static func cleaned(_ path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/").union(.whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return "" }
        let parts = trimmed.components(separatedBy: "/")
        let areNames = parts.allSatisfy { part in
            // A leading dot covers "." and "..", and hides a folder in the Files app.
            !part.isEmpty && !part.hasPrefix(".") && part.utf8.count <= 255
                && part.rangeOfCharacter(from: .controlCharacters) == nil
        }
        return areNames ? trimmed : nil
    }

    /// `nil` when the path, or a link on the way, leads out of Downloads.
    func url(for path: String) -> URL? {
        guard let cleaned = Self.cleaned(path) else { return nil }
        guard !cleaned.isEmpty else { return root }
        let url = root.appending(path: cleaned, directoryHint: .isDirectory)
        return Self.relativePath(of: url, in: root) == nil ? nil : url
    }

    /// Where a folder is inside Downloads, or `nil` when it is somewhere else.
    func path(of folder: String) -> String? {
        Self.relativePath(of: URL(filePath: folder, directoryHint: .isDirectory), in: root)
    }

    private static func relativePath(of url: URL, in root: URL) -> String? {
        let rootParts = realParts(root)
        let parts = realParts(url)
        guard parts.starts(with: rootParts) else { return nil }
        return parts.dropFirst(rootParts.count).joined(separator: "/")
    }

    /// Follows links in the part of the path that exists. `resolvingSymlinksInPath` stops at the first missing folder
    /// and ignores broken symlinks, so dangling links are expanded manually.
    private static func realParts(_ url: URL, depth: Int = 0) -> [String] {
        var existing = url.standardizedFileURL
        var missing: [String] = []
        var st = stat()
        while existing.path != "/", lstat(existing.path, &st) != 0 {
            missing.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        if depth < 16, existing.path != "/", (st.st_mode & S_IFMT) == S_IFLNK,
           !FileManager.default.fileExists(atPath: existing.path),
           let target = try? FileManager.default.destinationOfSymbolicLink(atPath: existing.path) {
            let resolved: URL = target.hasPrefix("/")
                ? URL(filePath: target)
                : existing.deletingLastPathComponent().appending(path: target)
            return realParts(resolved, depth: depth + 1) + missing
        }
        let parts = existing.resolvingSymlinksInPath().pathComponents.filter { $0 != "/" }
        return (parts.first == "private" ? Array(parts.dropFirst()) : parts) + missing
    }

    /// Downloads and the folders in it, each followed by its own. Folders that belong to a transfer are left out.
    func all(excluding transfers: Set<String>) -> [Folder] {
        var found = [Folder(path: "")]
        func add(_ parent: String) {
            guard found.count < 500, parent.split(separator: "/").count < 4 else { return }
            let url = parent.isEmpty ? root : root.appending(path: parent, directoryHint: .isDirectory)
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
            let items = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
            )) ?? []
            let folders = items.filter { item in
                guard let values = try? item.resourceValues(forKeys: keys) else { return false }
                return values.isDirectory == true && values.isPackage != true && values.isSymbolicLink != true
            }
            for name in folders.map(\.lastPathComponent).sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                let path = parent.isEmpty ? name : "\(parent)/\(name)"
                guard !transfers.contains(path) else { continue }
                found.append(Folder(path: path))
                add(path)
            }
        }
        add("")
        return found
    }
}

enum MoveError: LocalizedError, Equatable {
    case folderNotAllowed
    case filesMissing
    case nameTaken(name: String, folder: String)
    case notEnoughSpace
    case checking
    case transferRemoved
    case partlyMoved(files: [String], folder: String)
    case failed

    private static func partlyMovedMessage(_ files: [String], in folder: String) -> String {
        let list = files.prefix(5).joined(separator: ", ")
        guard files.count > 5 else {
            return String(localized: """
                The move didn't finish, and these files are now in \(folder): \(list). The other files are where they were. \
                Put them back together in the Files app, then resume the transfer.
                """)
        }
        return String(localized: """
            The move didn't finish, and these files are now in \(folder): \(list) and \(files.count - 5) more. \
            The other files are where they were. Put them back together in the Files app, then resume the transfer.
            """)
    }

    var errorDescription: String? {
        switch self {
        case .folderNotAllowed: String(localized: "That folder is not inside Transmission's Downloads folder. Choose another one.")
        case .filesMissing:
            String(localized: "The files are not where Transmission left them. Put them back in the Files app, then try again.")
        case .nameTaken(let name, let folder):
            String(localized: "\"\(folder)\" already has something named \"\(name)\". Nothing was moved or replaced.")
        case .notEnoughSpace: String(localized: "There is not enough space to move this. Nothing was moved, and the transfer is paused.")
        case .checking: String(localized: "Transmission is checking the files. Move them when it is done.")
        case .transferRemoved: String(localized: "This transfer is no longer in the list. Nothing was moved.")
        case .partlyMoved(let files, let folder): Self.partlyMovedMessage(files, in: DownloadFolders.shown(folder))
        case .failed: String(localized: "The move didn't finish. The files are where they were, and the transfer is paused.")
        }
    }
}

/// The files of one transfer, before and after a move.
struct TransferMove {
    /// Paths from the transfer's folder.
    let files: [String]
    let source: URL
    let destination: URL

    /// Unfinished files carry an extra ending.
    private var names: [String] { files.flatMap { [$0, "\($0).part"] } }

    private var topNames: [String] {
        var seen: [String] = []
        for name in names {
            let top = String(name.split(separator: "/").first ?? "")
            if !top.isEmpty, !seen.contains(top) { seen.append(top) }
        }
        return seen
    }

    /// What the destination already has under one of the transfer's names. The engine would replace or mix with it.
    func takenName() -> String? {
        topNames.first { FileManager.default.fileExists(atPath: destination.appending(path: $0).path) }
    }

    func hasFiles() -> Bool {
        names.contains { FileManager.default.fileExists(atPath: source.appending(path: $0).path) }
    }

    /// The folders the engine will have to make, innermost first. Ask before moving.
    func missingFolders() -> [URL] {
        var folders: Set<URL> = []
        for name in names {
            var folder = destination.appending(path: name).deletingLastPathComponent().standardizedFileURL
            while folder.pathComponents.count > 1, !FileManager.default.fileExists(atPath: folder.path), folders.insert(folder).inserted {
                folder.deleteLastPathComponent()
            }
        }
        return folders.sorted { $0.pathComponents.count > $1.pathComponents.count }
    }

    /// Brings back what had moved before a move failed, so the transfer still points at all of its files.
    /// - Parameter madeFolders: What `missingFolders` returned before the move. The engine leaves them behind, and an
    ///   empty one would block the next try. Folders with something in them stay.
    /// - Returns: The files that could not be brought back.
    func undo(madeFolders: [URL]) -> [String] {
        var left: [String] = []
        let manager = FileManager.default
        for name in names {
            let old = source.appending(path: name)
            let new = destination.appending(path: name)
            guard manager.fileExists(atPath: new.path), !manager.fileExists(atPath: old.path) else { continue }
            do {
                try manager.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.moveItem(at: new, to: old)
            } catch {
                left.append(name)
            }
        }
        for folder in madeFolders { rmdir(folder.path) }
        return left
    }
}
