import Foundation

/// What was decided about files that were there before a transfer with the same name. Kept across launches.
struct ExistingFiles: Codable, Equatable {
    struct Place: Codable, Equatable {
        // iOS can move the app's folder in an update, so these start at "~".
        private let originalPath: String
        private let madePath: String

        init(original: String, made: String) {
            originalPath = Self.abbreviate(original)
            madePath = Self.abbreviate(made)
        }

        private static func abbreviate(_ path: String) -> String {
            let privateHome = "/private" + NSHomeDirectory()
            let normalized = path.hasPrefix(privateHome)
                ? String(path.dropFirst("/private".count))
                : path
            return (normalized as NSString).abbreviatingWithTildeInPath
        }

        /// Where the files are that were there before.
        var original: String { (originalPath as NSString).expandingTildeInPath }
        /// The folder made for the transfer, which stays there until its files are known to match.
        var made: String { (madePath as NSString).expandingTildeInPath }
    }

    enum Step: Codable, Equatable {
        /// A magnet link says its real name only when its details arrive. Ask then if that name is taken.
        case asksWhenNamed
        /// As above, but the person already chose to use the files.
        case usesWhenNamed(starts: Bool)
        case checking(starts: Bool, Place)
        /// The files don't match, and the person has been asked what to do.
        case asked(Place)
    }

    private(set) var steps: [String: Step] = [:]
    /// Transfers that took over files that were there first.
    private(set) var adopted: Set<String> = []

    /// Where the files are that a transfer may still use.
    func place(of hash: String) -> Place? {
        switch steps[hash] {
        case .checking(_, let place), .asked(let place): place
        case .asksWhenNamed, .usesWhenNamed, nil: nil
        }
    }

    func isAsked(_ hash: String) -> Bool {
        if case .asked = steps[hash] { true } else { false }
    }

    mutating func set(_ step: Step?, for hash: String) { steps[hash] = step }

    mutating func adopt(_ hash: String) {
        steps[hash] = nil
        adopted.insert(hash)
    }

    mutating func forget(_ hash: String) {
        steps[hash] = nil
        adopted.remove(hash)
    }

    mutating func keepOnly(_ hashes: Set<String>) {
        steps = steps.filter { hashes.contains($0.key) }
        adopted.formIntersection(hashes)
    }
}

/// A question about files that have the name of a download.
struct ExistingFilesQuestion: Identifiable, Equatable {
    enum Kind: Equatable {
        /// The download already went to `folder`. The files can be used instead, unless they belong to a transfer.
        case keptApart(folder: String, canUseFiles: Bool)
        case mismatch(percent: Int)
    }

    let torrentID: Int
    let hash: String
    let name: String
    let kind: Kind
    let place: ExistingFiles.Place
    var id: String { hash }

    var title: String {
        switch kind {
        case .keptApart: String(localized: "\"\(name)\" Is Already There")
        case .mismatch: String(localized: "These Files Don't Match")
        }
    }

    var message: String {
        switch kind {
        case .keptApart(let folder, true):
            String(localized: """
                The magnet link turned out to have this name, so its files go to \(folder). Nothing was changed.

                You can use the existing files instead. Transmission checks them first, and deletes what it has put in the new folder.
                """)
        case .keptApart(let folder, false):
            String(localized: "Another transfer has this name, so the files of this one go to \(folder).")
        case .mismatch(percent: 0):
            String(localized: """
                Transmission compared "\(name)" with the files that were already there. Nothing matches. \
                Nothing was changed, and the transfer is paused.
                """)
        case .mismatch(let percent):
            String(localized: """
                Transmission compared "\(name)" with the files that were already there. \(percent)% of the download matches. \
                Nothing was changed, and the transfer is paused.
                """)
        }
    }
}

extension PendingTorrentAdd {
    /// The one file or folder that holds everything. For a magnet link it can still change.
    var topName: String {
        files.first.map { String($0.path.prefix { $0 != "/" }) } ?? name
    }

    var isSingleFile: Bool { files.count == 1 && !files[0].path.contains("/") }
}
