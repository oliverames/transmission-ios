import Foundation

/// What one section of an open transfer shows beyond the list. Only the section on screen is read.
struct TransferDetails: Equatable, Sendable {
    /// Changes whenever the details have to be read again right away.
    struct Request: Equatable, Sendable {
        let transferID: Int
        let tab: InspectorTab
        /// What the open pieces map shows, or `nil` while there is only the bar.
        var pieces: PiecesDisplayMode?
        var changeCount = 0
        var isOnScreen = true

        var cellCount: Int { pieces == nil ? 90 : 324 }
    }

    struct Files: Equatable, Sendable {
        let all: [TorrentFileItem]

        init(_ all: [TorrentFileItem]) {
            self.all = all
        }

        func filtered(_ filter: String) -> (shown: [TorrentFileItem], tree: [FileTreeNode]) {
            let shown = filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? all
                : all.filter { $0.name.matchesFilter(filter) }
            return (shown, FileTreeNode.buildTree(from: shown))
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
            details.completeness = bridge.pieceCompletenessValues(forTorrentId: id, cellCount: request.cellCount)
            if request.pieces == .availability {
                details.availability = bridge.pieceAvailabilityValues(forTorrentId: id, cellCount: request.cellCount)
            }
        case .files:
            details.files = Files(files(limit: .max))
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

extension TRSessionBridge {
    nonisolated func pieceCompletenessValues(forTorrentId id: Int, cellCount: Int) -> [Float] {
        let data = pieceCompletenessData(forTorrentId: id, cellCount: cellCount)
        let count = data.count / MemoryLayout<Float>.stride
        guard count > 0 else { return [] }
        return data.withUnsafeBytes { raw in
            Array(raw.bindMemory(to: Float.self).prefix(count))
        }
    }

    nonisolated func pieceAvailabilityValues(forTorrentId id: Int, cellCount: Int) -> [Int8] {
        let data = pieceAvailabilityData(forTorrentId: id, cellCount: cellCount)
        let count = data.count / MemoryLayout<Int8>.stride
        guard count > 0 else { return [] }
        return data.withUnsafeBytes { raw in
            Array(raw.bindMemory(to: Int8.self).prefix(count))
        }
    }
}
