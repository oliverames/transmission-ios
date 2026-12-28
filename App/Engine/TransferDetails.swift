import Foundation

/// What one section of an open transfer shows beyond the list. Only the section on screen is read.
struct TransferDetails: Equatable, Sendable {
    /// Changes whenever the details have to be read again right away.
    struct Request: Equatable, Sendable {
        let transferID: Int
        let tab: InspectorTab
        /// What the open pieces map shows, or `nil` while there is only the bar.
        var pieces: PiecesDisplayMode?
        var fileFilter = ""
        var changeCount = 0
        var isOnScreen = true

        var cellCount: Int { pieces == nil ? 90 : 324 }
    }

    struct Files: Equatable, Sendable {
        let all: [TorrentFileItem]
        /// Those that match the filter.
        let shown: [TorrentFileItem]
        let tree: [FileTreeNode]

        init(_ all: [TorrentFileItem], filter: String) {
            self.all = all
            shown = all.filter { $0.name.matchesFilter(filter) }
            tree = FileTreeNode.buildTree(from: shown)
        }
    }

    /// The overview lists only these.
    static let shownFiles = 3

    // Each is `nil` until its section was read.
    var firstFiles: [TorrentFileItem]?
    var completeness: [Float] = []
    var availability: [Int8] = []
    var files: Files?
    var peers: [TorrentPeerItem]?
    var webSeeds: [TorrentWebSeedItem] = []
    var trackers: [TorrentTrackerItem]?

    @concurrent
    static func read(_ request: Request, from bridge: TRSessionBridge) async -> TransferDetails {
        let id = request.transferID
        func files(limit: UInt) -> [TorrentFileItem] {
            bridge.files(forTorrentId: id, limit: limit).map { TorrentFileItem(snapshot: $0) }
        }
        var details = TransferDetails()
        switch request.tab {
        case .overview:
            details.firstFiles = files(limit: UInt(shownFiles))
            details.completeness = bridge.pieceCompleteness(forTorrentId: id, cellCount: request.cellCount).map(\.floatValue)
            if request.pieces == .availability {
                details.availability = bridge.pieceAvailability(forTorrentId: id, cellCount: request.cellCount).map(\.int8Value)
            }
        case .files:
            details.files = Files(files(limit: .max), filter: request.fileFilter)
        case .peers:
            details.peers = bridge.peers(forTorrentId: id).map { TorrentPeerItem(snapshot: $0) }
            details.webSeeds = bridge.webSeeds(forTorrentId: id).map { TorrentWebSeedItem(snapshot: $0) }
        case .trackers:
            details.trackers = bridge.trackers(forTorrentId: id).map { TorrentTrackerItem(snapshot: $0) }
        case .options:
            break
        }
        return details
    }
}
