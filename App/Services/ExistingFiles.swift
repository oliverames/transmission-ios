import Foundation

/// What was decided about files that were there before a transfer with the same name. Kept across launches.
struct ExistingFiles: Codable, Equatable {
    enum Step: Codable, Equatable {
        /// A magnet link says its real name only when its details arrive. Ask then if that name is taken.
        case asksWhenNamed
        /// As above, but the person already chose to use the files.
        case usesWhenNamed(starts: Bool)
        case checking(starts: Bool)
        /// The files don't match, and the person has been asked what to do.
        case asked
    }

    private(set) var steps: [String: Step] = [:]
    /// Transfers that took over files that were there first.
    private(set) var adopted: Set<String> = []

    /// These may not start, or they would write over the files.
    var held: [String] {
        steps.compactMap { hash, step in
            switch step {
            case .checking, .asked: hash
            case .asksWhenNamed, .usesWhenNamed: nil
            }
        }
    }

    func isHeld(_ hash: String) -> Bool { held.contains(hash) }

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
    var id: String { hash }

    var title: String {
        switch kind {
        case .keptApart: "\"\(name)\" Is Already There"
        case .mismatch: "These Files Don't Match"
        }
    }

    var message: String {
        switch kind {
        case .keptApart(let folder, true):
            "The magnet link turned out to have this name, so its files go to \(folder). Nothing was changed.\n\n"
                + "You can use the existing files instead. Transmission checks them first, and deletes what it has put in the new folder."
        case .keptApart(let folder, false):
            "Another transfer has this name, so the files of this one go to \(folder)."
        case .mismatch(let percent):
            "Transmission compared \"\(name)\" with the files that were already there. "
                + (percent == 0 ? "Nothing matches" : "\(percent)% of the download matches")
                + ". Nothing was changed, and the transfer is paused."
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
