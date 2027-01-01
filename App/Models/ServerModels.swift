import Foundation

// What a server says, as the models that the screens show.

extension TorrentItem {
    static let serverFields = [
        "activity_date", "added_date", "bandwidth_priority", "comment", "corrupt_ever", "creator", "date_created", "desired_available",
        "done_date", "download_dir", "download_limit", "download_limited", "downloaded_ever", "error", "error_string", "eta", "eta_idle",
        "file_count", "hash_string", "have_unchecked", "have_valid", "honors_session_limits", "is_finished", "is_private",
        "is_stalled", "labels", "left_until_done", "metadata_percent_complete", "name", "peer_limit", "peers_connected", "peers_from",
        "peers_getting_from_us", "peers_sending_to_us", "percent_complete", "percent_done", "piece_count", "piece_size",
        "queue_position", "rate_download", "rate_upload", "recheck_progress", "seconds_downloading", "seconds_seeding",
        "seed_idle_limit", "seed_idle_mode", "seed_ratio_limit", "seed_ratio_mode", "sequential_download", "size_when_done", "status",
        "total_size", "trackers", "upload_limit", "upload_limited", "upload_ratio", "uploaded_ever", "webseeds", "webseeds_sending_to_us",
    ]

    /// - Parameter id: The server's own IDs change when it starts again, so the connection gives out others.
    /// - Parameter sessionRatio: The server's ratio limit for transfers without their own, or `nil` if there is none.
    init(server o: RPCObject, id: Int, sessionRatio: Double?) {
        let from = o[object: "peers_from"] ?? RPCObject()
        let trackers = o[objects: "trackers"].compactMap { URL(string: $0.text("announce")) }
        let ratioMode = o.int("seed_ratio_mode")
        let limit = ratioMode == 0 ? sessionRatio : ratioMode == 1 ? o.double("seed_ratio_limit") : nil
        let ratio = o.double("upload_ratio")
        // Servers before 4.1 don't say how much of everything is there, only of what is wanted.
        let done = o.double("percent_done")
        self.init(
            id: id,
            hashString: o.text("hash_string"),
            name: o.text("name"),
            comment: o.text("comment"),
            creator: o.text("creator"),
            downloadDir: o.text("download_dir"),
            currentDir: o.text("download_dir"),
            errorString: o.text("error_string"),
            status: TorrentStatusKind(rawValue: o.int("status")) ?? .stopped,
            errorType: o.int("error"),
            priority: TorrentPriorityLevel(rawValue: o.int("bandwidth_priority")) ?? .normal,
            isPrivate: o.flag("is_private"),
            isFolder: o.int("file_count") > 1,
            hasMetadata: o.double("metadata_percent_complete", 1) >= 1,
            isFinished: o.flag("is_finished"),
            isStalled: o.flag("is_stalled"),
            isSequentialDownload: o.flag("sequential_download"),
            labels: o[texts: "labels"],
            canManualAnnounce: o.int("status") != 0,
            totalSize: o.bytes("total_size"),
            sizeWhenDone: o.bytes("size_when_done"),
            leftUntilDone: o.bytes("left_until_done"),
            desiredAvailable: o.bytes("desired_available"),
            haveValid: o.bytes("have_valid"),
            haveUnchecked: o.bytes("have_unchecked"),
            downloadedEver: o.bytes("downloaded_ever"),
            uploadedEver: o.bytes("uploaded_ever"),
            corruptEver: o.bytes("corrupt_ever"),
            pieceSize: UInt32(clamping: o.int("piece_size")),
            pieceCount: UInt32(clamping: o.int("piece_count")),
            fileCount: o.int("file_count"),
            trackerCount: trackers.count,
            webSeedCount: o[texts: "webseeds"].count,
            percentComplete: o.double("percent_complete", done),
            percentDone: done,
            metadataPercentComplete: o.double("metadata_percent_complete", 1),
            recheckProgress: o.double("recheck_progress"),
            seedRatioPercentDone: limit.map { $0 > 0 ? min(1, max(0, ratio / $0)) : 1 } ?? 1,
            uploadRatio: ratio,
            downloadSpeed: o.bytes("rate_download"),
            uploadSpeed: o.bytes("rate_upload"),
            eta: o.int("eta", -1),
            etaIdle: o.int("eta_idle", -1),
            queuePosition: o.int("queue_position"),
            peersConnected: o.int("peers_connected"),
            peersSendingToUs: o.int("peers_sending_to_us"),
            peersGettingFromUs: o.int("peers_getting_from_us"),
            webSeedsSendingToUs: o.int("webseeds_sending_to_us"),
            peersFromIncoming: from.int("from_incoming"),
            peersFromTracker: from.int("from_tracker"),
            peersFromDHT: from.int("from_dht"),
            peersFromPEX: from.int("from_pex"),
            peersFromResume: from.int("from_cache"),
            peersFromLTEP: from.int("from_ltep"),
            addedDate: o.date("added_date"),
            doneDate: o.date("done_date"),
            activityDate: o.date("activity_date"),
            dateCreated: o.date("date_created"),
            secondsDownloading: o.int("seconds_downloading"),
            secondsSeeding: o.int("seconds_seeding"),
            usesDownloadLimit: o.flag("download_limited"),
            downloadLimitKBps: o.int("download_limit"),
            usesUploadLimit: o.flag("upload_limited"),
            uploadLimitKBps: o.int("upload_limit"),
            usesSessionLimits: o.flag("honors_session_limits", true),
            ratioMode: ratioMode,
            ratioLimit: o.double("seed_ratio_limit"),
            idleMode: o.int("seed_idle_mode"),
            idleLimitMinutes: o.int("seed_idle_limit"),
            peerLimit: o.int("peer_limit"),
            trackerHosts: trackers.compactMap { url in url.host.map { host in url.port.map { "\(host):\($0)" } ?? host } }
        )
    }
}

extension TorrentFileItem {
    static let serverFields = ["files", "file_stats"]

    static func all(server o: RPCObject) -> [TorrentFileItem] {
        zip(o[objects: "files"], o[objects: "file_stats"]).enumerated().map { index, file in
            let length = file.0.bytes("length"), have = file.1.bytes("bytes_completed")
            return TorrentFileItem(
                id: index, name: file.0.text("name"), length: length, have: have,
                progress: length > 0 ? Double(have) / Double(length) : 1,
                priority: TorrentPriorityLevel(rawValue: file.1.int("priority")) ?? .normal, wanted: file.1.flag("wanted", true)
            )
        }
    }
}

extension TorrentTrackerItem {
    init(server o: RPCObject) {
        self.init(
            id: UInt32(clamping: o.int("id")),
            tier: o.int("tier"),
            announceURL: o.text("announce"),
            hostAndPort: URL(string: o.text("host")).flatMap { url in url.host.map { host in url.port.map { "\(host):\($0)" } ?? host } }
                ?? o.text("host"),
            siteName: o.text("sitename"),
            lastAnnounceResult: o.text("last_announce_result"),
            announceState: o.int("announce_state"),
            hasAnnounced: o.flag("has_announced"),
            isBackup: o.flag("is_backup"),
            lastAnnounceSucceeded: o.flag("last_announce_succeeded"),
            seederCount: o.int("seeder_count", -1),
            leecherCount: o.int("leecher_count", -1),
            downloadCount: o.int("download_count", -1),
            lastAnnouncePeerCount: o.int("last_announce_peer_count"),
            lastAnnounceTime: o.date("last_announce_time"),
            nextAnnounceTime: o.date("next_announce_time")
        )
    }
}

extension TorrentPeerItem {
    init(server o: RPCObject) {
        let client = o.text("client_name")
        self.init(
            address: o.text("address"), port: UInt16(clamping: o.int("port")),
            clientName: client.isEmpty ? String(localized: "Unknown Client") : client,
            flagString: o.text("flag_str"), progress: o.double("progress"),
            rateToClient: o.bytes("rate_to_client"), rateToPeer: o.bytes("rate_to_peer"),
            isEncrypted: o.flag("is_encrypted"), isUTP: o.flag("is_utp"), isIncoming: o.flag("is_incoming"),
            isSeed: o.double("progress") >= 1
        )
    }
}

extension TorrentWebSeedItem {
    init(server o: RPCObject) {
        self.init(url: o.text("url"), isDownloading: o.flag("is_downloading"), downloadBytesPerSec: o.bytes("download_bytes_per_second"))
    }
}

extension SessionStatsModel {
    init(server o: RPCObject) {
        let up = o.bytes("uploaded_bytes"), down = o.bytes("downloaded_bytes")
        self.init(
            ratio: down > 0 ? Double(up) / Double(down) : -1, uploadedBytes: up, downloadedBytes: down,
            filesAdded: o.bytes("files_added"), sessionCount: o.bytes("session_count"), secondsActive: o.int("seconds_active")
        )
    }
}

extension SessionSettingsModel {
    private static let encryptionNames = ["allowed", "preferred", "required"]

    init(server o: RPCObject) {
        self.init()
        downloadDir = o.text("download_dir")
        incompleteDir = o.text("incomplete_dir")
        incompleteDirEnabled = o.flag("incomplete_dir_enabled")
        renamePartialFiles = o.flag("rename_partial_files")
        startAddedTorrents = o.flag("start_added_torrents", true)
        defaultTrackers = o.text("default_trackers")
        downloadSpeedLimited = o.flag("speed_limit_down_enabled")
        downloadSpeedLimitKBps = o.int("speed_limit_down")
        uploadSpeedLimited = o.flag("speed_limit_up_enabled")
        uploadSpeedLimitKBps = o.int("speed_limit_up")
        altSpeedEnabled = o.flag("alt_speed_enabled")
        altSpeedDownKBps = o.int("alt_speed_down")
        altSpeedUpKBps = o.int("alt_speed_up")
        altSpeedTimeEnabled = o.flag("alt_speed_time_enabled")
        altSpeedTimeBeginMinutes = o.int("alt_speed_time_begin")
        altSpeedTimeEndMinutes = o.int("alt_speed_time_end")
        altSpeedTimeDayMask = o.int("alt_speed_time_day")
        ratioLimited = o.flag("seed_ratio_limited")
        ratioLimit = o.double("seed_ratio_limit")
        idleLimited = o.flag("idle_seeding_limit_enabled")
        idleLimitMinutes = o.int("idle_seeding_limit")
        downloadQueueEnabled = o.flag("download_queue_enabled")
        downloadQueueSize = o.int("download_queue_size")
        seedQueueEnabled = o.flag("seed_queue_enabled")
        seedQueueSize = o.int("seed_queue_size")
        queueStalledEnabled = o.flag("queue_stalled_enabled")
        queueStalledMinutes = o.int("queue_stalled_minutes")
        peerPort = o.int("peer_port")
        peerPortRandomOnStart = o.flag("peer_port_random_on_start")
        portForwardingEnabled = o.flag("port_forwarding_enabled")
        encryptionMode = Self.encryptionNames.firstIndex(of: o.text("encryption"))
            // The name before 4.1.
            ?? (o.text("encryption") == "tolerated" ? 0 : 1)
        peerLimitGlobal = o.int("peer_limit_global")
        peerLimitPerTorrent = o.int("peer_limit_per_torrent")
        dhtEnabled = o.flag("dht_enabled")
        pexEnabled = o.flag("pex_enabled")
        lpdEnabled = o.flag("lpd_enabled")
        utpEnabled = o.flag("utp_enabled")
        blocklistEnabled = o.flag("blocklist_enabled")
        blocklistURL = o.text("blocklist_url")
        blocklistRuleCount = o.int("blocklist_size")
    }

    private var serverValues: [String: any Sendable & Hashable] {
        [
            "download_dir": downloadDir, "incomplete_dir": incompleteDir, "incomplete_dir_enabled": incompleteDirEnabled,
            "rename_partial_files": renamePartialFiles, "start_added_torrents": startAddedTorrents, "default_trackers": defaultTrackers,
            "speed_limit_down_enabled": downloadSpeedLimited, "speed_limit_down": max(0, downloadSpeedLimitKBps),
            "speed_limit_up_enabled": uploadSpeedLimited, "speed_limit_up": max(0, uploadSpeedLimitKBps),
            "alt_speed_enabled": altSpeedEnabled, "alt_speed_down": max(0, altSpeedDownKBps), "alt_speed_up": max(0, altSpeedUpKBps),
            "alt_speed_time_enabled": altSpeedTimeEnabled, "alt_speed_time_begin": altSpeedTimeBeginMinutes,
            "alt_speed_time_end": altSpeedTimeEndMinutes, "alt_speed_time_day": altSpeedTimeDayMask,
            "seed_ratio_limited": ratioLimited, "seed_ratio_limit": ratioLimit,
            "idle_seeding_limit_enabled": idleLimited, "idle_seeding_limit": max(0, idleLimitMinutes),
            "download_queue_enabled": downloadQueueEnabled, "download_queue_size": max(1, downloadQueueSize),
            "seed_queue_enabled": seedQueueEnabled, "seed_queue_size": max(1, seedQueueSize),
            "queue_stalled_enabled": queueStalledEnabled, "queue_stalled_minutes": max(1, queueStalledMinutes),
            "peer_port": min(65_535, max(1, peerPort)), "peer_port_random_on_start": peerPortRandomOnStart,
            "port_forwarding_enabled": portForwardingEnabled, "encryption": Self.encryptionNames[min(2, max(0, encryptionMode))],
            "peer_limit_global": max(1, peerLimitGlobal), "peer_limit_per_torrent": max(1, peerLimitPerTorrent),
            "dht_enabled": dhtEnabled, "pex_enabled": pexEnabled, "lpd_enabled": lpdEnabled, "utp_enabled": utpEnabled,
            "blocklist_enabled": blocklistEnabled, "blocklist_url": blocklistURL,
        ]
    }

    /// What differs, as the server names it.
    func serverChanges(from earlier: SessionSettingsModel) -> ServerConnection.Parameters {
        let before = earlier.serverValues
        return serverValues.filter { name, value in AnyHashable(value) != before[name].map { AnyHashable($0) } }
    }
}

extension ServerConnection {
    struct Overview: Sendable {
        var torrents: [TorrentItem]
        var settings: SessionSettingsModel
        var version: String
        var rpcVersion: Int
        var sessionStats: SessionStatsModel
        var cumulativeStats: SessionStatsModel
        /// In the server's download folder, or `nil` when it doesn't say.
        var freeSpace: UInt64?
    }

    func overview() async throws -> Overview {
        let session = try await call("session_get")
        let settings = SessionSettingsModel(server: session)
        let ratio = settings.ratioLimited ? settings.ratioLimit : nil
        async let listCall = call("torrent_get", ["fields": TorrentItem.serverFields])
        async let statsCall = call("session_stats")
        let (list, stats) = try await (listCall, statsCall)
        return Overview(
            torrents: list[objects: "torrents"].map { TorrentItem(server: $0, id: id(for: $0.text("hash_string")), sessionRatio: ratio) },
            settings: settings,
            version: session.text("version"),
            rpcVersion: session.int("rpc_version"),
            sessionStats: SessionStatsModel(server: stats[object: "current_stats"] ?? RPCObject()),
            cumulativeStats: SessionStatsModel(server: stats[object: "cumulative_stats"] ?? RPCObject()),
            freeSpace: session.has("download_dir_free_space") && session.int("download_dir_free_space") >= 0
                ? session.bytes("download_dir_free_space") : nil
        )
    }

    private func transfer(_ id: Int, _ fields: [String]) async throws -> RPCObject {
        try await call("torrent_get", ["ids": hashes([id]), "fields": fields])[objects: "torrents"].first ?? RPCObject()
    }

    func files(of id: Int) async throws -> [TorrentFileItem] {
        TorrentFileItem.all(server: try await transfer(id, TorrentFileItem.serverFields))
    }

    func trackers(of id: Int) async throws -> [TorrentTrackerItem] {
        try await transfer(id, ["tracker_stats"])[objects: "tracker_stats"].map(TorrentTrackerItem.init(server:))
    }

    func trackerList(of id: Int) async throws -> String { try await transfer(id, ["tracker_list"]).text("tracker_list") }

    func magnetLink(of id: Int) async throws -> String { try await transfer(id, ["magnet_link"]).text("magnet_link") }

    func pieces(of ids: [Int], cellCount: Int) async throws -> [Int: [Float]] {
        guard !ids.isEmpty else { return [:] }
        let answer = try await call("torrent_get", ["ids": hashes(ids), "fields": ["hash_string", "pieces", "piece_count"]])
        return Dictionary(answer[objects: "torrents"].map {
            (id(for: $0.text("hash_string")), Self.completeness($0, cellCount: cellCount))
        }) { first, _ in first }
    }

    func availability(of ids: [Int], cellCount: Int) async throws -> [Int: [Int8]] {
        guard !ids.isEmpty else { return [:] }
        let answer = try await call("torrent_get", ["ids": hashes(ids), "fields": ["hash_string", "availability"]])
        return Dictionary(answer[objects: "torrents"].map {
            (id(for: $0.text("hash_string")), Self.availability($0, cellCount: cellCount))
        }) { first, _ in first }
    }

    /// - Returns: The new transfer, or the one that was there already.
    func add(_ parameters: Parameters) async throws -> (id: Int, hash: String, isNew: Bool) {
        let answer = try await call("torrent_add", parameters)
        guard let transfer = answer[object: "torrent_added"] ?? answer[object: "torrent_duplicate"] else { throw Problem.notTransmission }
        let hash = transfer.text("hash_string")
        return (id(for: hash), hash, answer.has("torrent_added"))
    }

    /// Changes settings, and returns those the server has now.
    func change(_ settings: Parameters) async throws -> SessionSettingsModel {
        if !settings.isEmpty { try await call("session_set", settings) }
        return SessionSettingsModel(server: try await call("session_get"))
    }

    func details(_ request: TransferDetails.Request) async throws -> TransferDetails {
        let id = request.transferID
        var details = TransferDetails()
        switch request.tab {
        case .overview:
            let showsAvailability = request.pieces == .availability
            let answer = try await transfer(
                id, TorrentFileItem.serverFields + ["pieces", "piece_count"] + (showsAvailability ? ["availability"] : [])
            )
            details.firstFiles = Array(TorrentFileItem.all(server: answer).prefix(TransferDetails.shownFiles))
            details.completeness = Self.completeness(answer, cellCount: request.cellCount)
            if showsAvailability { details.availability = Self.availability(answer, cellCount: request.cellCount) }
        case .files:
            details.files = .init(try await files(of: id))
        case .peers:
            let answer = try await transfer(id, ["peers", "webseeds", "webseeds_ex"])
            details.peers = answer[objects: "peers"].map(TorrentPeerItem.init(server:))
            details.webSeeds = answer.has("webseeds_ex")
                ? answer[objects: "webseeds_ex"].map(TorrentWebSeedItem.init(server:))
                : answer[texts: "webseeds"].map { TorrentWebSeedItem(url: $0, isDownloading: false, downloadBytesPerSec: 0) }
        case .trackers:
            details.trackers = try await trackers(of: id)
        case .options:
            break
        }
        return details
    }

    /// How much of each cell is there, from one bit per piece.
    static func completeness(_ answer: RPCObject, cellCount: Int) -> [Float] {
        let bits = [UInt8](Data(base64Encoded: answer.text("pieces")) ?? Data())
        let count = min(answer.int("piece_count"), bits.count * 8)
        return cells(count, cellCount).map { cell in
            Float(cell.count { bits[$0 / 8] & (0x80 >> UInt8($0 % 8)) != 0 }) / Float(cell.count)
        }
    }

    static func availability(_ answer: RPCObject, cellCount: Int) -> [Int8] {
        let pieces = answer[numbers: "availability"] ?? []
        return cells(pieces.count, cellCount).map { Int8(clamping: pieces[$0.lowerBound]) }
    }

    /// The pieces that each cell stands for.
    private static func cells(_ pieces: Int, _ wanted: Int) -> [Range<Int>] {
        let count = min(pieces, wanted)
        return (0..<max(0, count)).map { $0 * pieces / count..<($0 + 1) * pieces / count }
    }
}
