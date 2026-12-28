import Foundation

/// What a transfer can be told to do, on this device or on a server.
@MainActor
protocol TransferEngine: AnyObject {
    func startTorrent(_ id: Int)
    func startTorrents(_ ids: [NSNumber])
    func startTorrentNow(_ id: Int)
    func stopTorrent(_ id: Int)
    func verifyTorrent(_ id: Int)
    func reannounceTorrent(_ id: Int)
    func removeTorrent(_ id: Int, deleteLocalData: Bool)
    func setQueuePosition(_ position: UInt, forTorrent id: Int)
    func setPriority(_ priority: TRPriority, forTorrent id: Int)
    func setSequentialDownload(_ enabled: Bool, forTorrent id: Int)
    func setLabels(_ labels: [String], forTorrent id: Int)
    func setFileIndexes(_ indexes: IndexSet, wanted: Bool, forTorrent id: Int)
    func setFileIndexes(_ indexes: IndexSet, priority: TRPriority, forTorrent id: Int)
    func setDownloadLimitKBps(_ kbps: UInt, enabled: Bool, forTorrent id: Int)
    func setUploadLimitKBps(_ kbps: UInt, enabled: Bool, forTorrent id: Int)
    func setUsesSessionLimits(_ uses: Bool, forTorrent id: Int)
    func setRatioMode(_ mode: TRRatioMode, limit: Double, forTorrent id: Int)
    func setIdleMode(_ mode: TRIdleMode, minutes: UInt, forTorrent id: Int)
    func setPeerLimit(_ limit: UInt, forTorrent id: Int)
    func setAltSpeedEnabled(_ enabled: Bool)
}

extension TRSessionBridge: TransferEngine {}

/// Sends commands to a server one after the other, so they arrive in the order they were given.
@MainActor
final class ServerEngine: TransferEngine {
    let connection: ServerConnection
    private let onProblem: (any Error) -> Void
    private var work: Task<Void, Never>?

    init(_ connection: ServerConnection, onProblem: @escaping (any Error) -> Void) {
        self.connection = connection
        self.onProblem = onProblem
    }

    /// Returns once the server has every command given so far.
    func finish() async { await work?.value }

    /// Asks for something with an answer, after the commands given so far.
    @discardableResult
    func ask<Answer>(_ question: (ServerConnection) async throws -> Answer) async throws -> Answer {
        let backgroundTime = BackgroundTime(name: "ServerCommand")
        defer { backgroundTime.end() }
        await finish()
        return try await question(connection)
    }

    private func run(_ command: @escaping (ServerConnection) async throws -> Void) {
        let earlier = work
        let backgroundTime = BackgroundTime(name: "ServerCommand")
        work = Task { [connection, onProblem] in
            defer { backgroundTime.end() }
            await earlier?.value
            do { try await command(connection) } catch { onProblem(error) }
        }
    }

    private func send(_ method: String, _ ids: [Int], _ parameters: ServerConnection.Parameters = [:]) {
        run { try await $0.command(method, ids, parameters) }
    }

    private func set(_ parameters: ServerConnection.Parameters, _ id: Int) { send("torrent_set", [id], parameters) }

    func startTorrent(_ id: Int) { send("torrent_start", [id]) }
    func startTorrents(_ ids: [NSNumber]) { send("torrent_start", ids.map(\.intValue)) }
    func startTorrentNow(_ id: Int) { send("torrent_start_now", [id]) }
    func stopTorrent(_ id: Int) { send("torrent_stop", [id]) }
    func stopTorrents(_ ids: [Int]) { send("torrent_stop", ids) }
    func verifyTorrent(_ id: Int) { send("torrent_verify", [id]) }
    func reannounceTorrent(_ id: Int) { send("torrent_reannounce", [id]) }
    func removeTorrent(_ id: Int, deleteLocalData: Bool) { send("torrent_remove", [id], ["delete_local_data": deleteLocalData]) }

    func setQueuePosition(_ position: UInt, forTorrent id: Int) { set(["queue_position": Int(position)], id) }
    func setPriority(_ priority: TRPriority, forTorrent id: Int) { set(["bandwidth_priority": priority.rawValue], id) }
    func setSequentialDownload(_ enabled: Bool, forTorrent id: Int) { set(["sequential_download": enabled], id) }
    func setLabels(_ labels: [String], forTorrent id: Int) { set(["labels": labels], id) }

    // An empty list of files means all of them.
    func setFileIndexes(_ indexes: IndexSet, wanted: Bool, forTorrent id: Int) {
        if !indexes.isEmpty { set([wanted ? "files_wanted" : "files_unwanted": Array(indexes)], id) }
    }

    func setFileIndexes(_ indexes: IndexSet, priority: TRPriority, forTorrent id: Int) {
        let name = switch priority {
        case .low: "priority_low"
        case .high: "priority_high"
        default: "priority_normal"
        }
        if !indexes.isEmpty { set([name: Array(indexes)], id) }
    }

    func setDownloadLimitKBps(_ kbps: UInt, enabled: Bool, forTorrent id: Int) {
        set(["download_limit": Int(kbps), "download_limited": enabled], id)
    }

    func setUploadLimitKBps(_ kbps: UInt, enabled: Bool, forTorrent id: Int) {
        set(["upload_limit": Int(kbps), "upload_limited": enabled], id)
    }

    func setUsesSessionLimits(_ uses: Bool, forTorrent id: Int) { set(["honors_session_limits": uses], id) }

    func setRatioMode(_ mode: TRRatioMode, limit: Double, forTorrent id: Int) {
        set(["seed_ratio_mode": mode.rawValue, "seed_ratio_limit": limit], id)
    }

    func setIdleMode(_ mode: TRIdleMode, minutes: UInt, forTorrent id: Int) {
        set(["seed_idle_mode": mode.rawValue, "seed_idle_limit": Int(minutes)], id)
    }

    func setPeerLimit(_ limit: UInt, forTorrent id: Int) { set(["peer_limit": Int(limit)], id) }
    func setAltSpeedEnabled(_ enabled: Bool) { run { try await $0.call("session_set", ["alt_speed_enabled": enabled]) } }
}

enum QueueOrder {
    /// The moves that turn one order into another. Each shifts what is between, so dragging one transfer takes one move.
    static func moves(from current: [Int], to wanted: [Int]) -> [(id: Int, position: Int)] {
        func moves(_ positions: some Sequence<Int>) -> [(id: Int, position: Int)] {
            var order = current
            var moves: [(id: Int, position: Int)] = []
            for position in positions where order[position] != wanted[position] {
                order.removeAll { $0 == wanted[position] }
                order.insert(wanted[position], at: position)
                moves.append((wanted[position], position))
            }
            return moves
        }
        guard Set(current) == Set(wanted), current.count == wanted.count else { return wanted.enumerated().map { ($1, $0) } }
        let down = moves(wanted.indices), up = moves(wanted.indices.reversed())
        return down.count <= up.count ? down : up
    }
}
