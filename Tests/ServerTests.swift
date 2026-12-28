import XCTest
@testable import Transmission

final class ServerTests: XCTestCase {
    func testAddressesPeopleType() {
        func made(_ text: String) -> String? { Server.address(from: text)?.absoluteString }
        XCTAssertEqual(made("nas.local"), "http://nas.local:9091/transmission/rpc")
        XCTAssertEqual(made(" 192.168.1.5:8080 "), "http://192.168.1.5:8080/transmission/rpc")
        XCTAssertEqual(made("https://example.com"), "https://example.com/transmission/rpc")
        XCTAssertEqual(made("http://nas.local:9091/transmission/web/"), "http://nas.local:9091/transmission/rpc")
        XCTAssertEqual(made("https://example.com/seedbox/rpc"), "https://example.com/seedbox/rpc")
        XCTAssertEqual(made("https://me:secret@example.com"), "https://example.com/transmission/rpc")
        for wrong in ["", "ftp://nas.local", "my nas", "https://"] { XCTAssertNil(made(wrong), wrong) }
    }

    func testNamesOfOldServers() {
        XCTAssertEqual(LegacyName.parameter("seed_ratio_limit"), "seedRatioLimit")
        XCTAssertEqual(LegacyName.parameter("files_unwanted"), "files-unwanted")
        XCTAssertEqual(LegacyName.field("hash_string"), "hashString")
        for name in ["hashString", "hash-string", "hash_string"] { XCTAssertEqual(LegacyName.current(name), "hash_string") }
    }

    @MainActor
    func testASettingChangedHereLeavesTheOthersAlone() {
        var settings = SessionSettingsModel()
        let before = settings
        settings.altSpeedDownKBps = 77
        XCTAssertEqual(settings.serverChanges(from: before).keys.sorted(), ["alt_speed_down"])
        XCTAssertTrue(settings.serverChanges(from: settings).isEmpty)
    }

    @MainActor
    func testDraggingOneTransferTakesOneMove() {
        func moves(_ wanted: [Int]) -> [[Int]] { QueueOrder.moves(from: [1, 2, 3, 4], to: wanted).map { [$0.id, $0.position] } }
        XCTAssertEqual(moves([2, 3, 4, 1]), [[1, 3]])
        XCTAssertEqual(moves([4, 1, 2, 3]), [[4, 0]])
        XCTAssertEqual(moves([1, 2, 3, 4]), [])
        XCTAssertEqual(moves([4, 3, 2, 1]).count, 3)
    }

    func testTheOldNameOfAnEncryptionSetting() {
        XCTAssertEqual(SessionSettingsModel(server: RPCObject(["encryption": "tolerated"])).encryptionMode, 0)
        XCTAssertEqual(SessionSettingsModel(server: RPCObject(["encryption": "allowed"])).encryptionMode, 0)
        XCTAssertEqual(SessionSettingsModel(server: RPCObject(["encryption": "required"])).encryptionMode, 2)
    }

    @MainActor
    func testACurrentServer() async throws { try await runThrough(.current) }

    @MainActor
    func testAServerBefore41() async throws { try await runThrough(.legacy) }

    /// Controls a real engine through its Remote Access, as the screens do.
    @MainActor
    private func runThrough(_ dialect: ServerConnection.Dialect) async throws {
        let suite = "server-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        for name in ["Transmission", "Downloads"] {
            try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        let engine = TransmissionStore(demoMode: false, testFolder: folder, defaults: defaults)
        defer {
            engine.shutdownEngine()
            for name in [suite, suite + "-remote"] { defaults.removePersistentDomain(forName: name) }
            try? FileManager.default.removeItem(at: folder)
        }
        engine.editableSettings.portForwardingEnabled = false
        engine.editableSettings.rpcEnabled = true
        engine.editableSettings.startAddedTorrents = false
        engine.editableSettings.rpcPort = Int.random(in: 20_000...40_000)
        await engine.waitForSettings()

        let address = try XCTUnwrap(Server.address(from: "127.0.0.1:\(engine.settings.rpcPort)"))
        let store = TransmissionStore(
            server: Server(name: "Test", address: address), password: "",
            defaults: try XCTUnwrap(UserDefaults(suiteName: suite + "-remote")), onlyDialect: dialect
        )
        defer { store.stopWatchingServer() }
        // Opened before the first answer, it still goes to the server's folder and waits as set there.
        let early = "1111111111111111111111111111111111111111"
        store.showAddOptionsForMagnets = false
        store.offer(try PendingTorrentAdd(magnet: "magnet:?xt=urn:btih:\(early)"))
        try await wait("connected") { store.hasReachedServer }
        try await wait("early one added") { store.torrents.contains { $0.hashString == early } }
        XCTAssertEqual(store.torrents.first?.downloadDir, engine.settings.downloadDir)
        XCTAssertEqual(store.torrents.first?.status, .stopped)
        XCTAssertEqual(store.settings.downloadDir, engine.settings.downloadDir)

        func add(_ name: String) throws -> String {
            let info = "d5:filesld6:lengthi20000e4:pathl5:a.bineed6:lengthi20000e4:pathl5:b.bineee4:name\(name.utf8.count):\(name)12:piece lengthi16384e6:pieces60:"
            let data = Data("d8:announce26:http://127.0.0.1:1/announce4:info\(info)".utf8) + Data(repeating: 7, count: 60) + Data("ee".utf8)
            let pending = try PendingTorrentAdd(torrent: data, sourceFileURL: nil)
            store.confirmAdd(
                pending, unwantedFileIndexes: [1], groupID: nil, priority: .high, startImmediately: false, copyFolder: nil, trashSourceFile: false
            )
            return pending.hashString
        }
        let hash = try add("first")
        let other = try add("other")
        try await wait("both added") { store.torrents.count == 3 }
        let item = try XCTUnwrap(store.torrents.first { $0.hashString == hash })
        XCTAssertEqual(item.priority, .high)
        XCTAssertEqual(item.status, .stopped)
        XCTAssertEqual(item.sizeWhenDone, 20_000)
        XCTAssertEqual(item.name, "first")

        // What the server's own app shows is what was meant, for the right transfer.
        func onServer(_ hash: String) -> TorrentItem? {
            engine.refreshSnapshot()
            return engine.torrents.first { $0.hashString == hash }
        }
        store.setLabels(["x"], for: item)
        store.setDownloadLimit(kbps: 55, enabled: true, for: item.id)
        store.setRatioLimit(mode: 1, limit: 2.5, for: item.id)
        store.setSequentialDownload(true, for: item.id)
        store.setFilesWanted([], wanted: false, for: item.id)
        store.setFilesWanted([1], wanted: true, for: item.id)
        store.startTorrent(item.id)
        try await wait("started") { store.torrents.first { $0.hashString == hash }?.status.isActive == true }
        let changed = try XCTUnwrap(onServer(hash))
        XCTAssertEqual(changed.labels, ["x"])
        XCTAssertTrue(changed.usesDownloadLimit)
        XCTAssertEqual(changed.downloadLimitKBps, 55)
        XCTAssertEqual(changed.ratioMode, 1)
        XCTAssertEqual(changed.ratioLimit, 2.5)
        XCTAssertTrue(changed.isSequentialDownload)
        XCTAssertEqual(changed.sizeWhenDone, 40_000)
        XCTAssertEqual(onServer(other)?.status, .stopped)
        XCTAssertEqual(onServer(other)?.labels, [])

        let files = await store.details(.init(transferID: item.id, tab: .files))?.files?.all
        XCTAssertEqual(files?.map(\.name), ["first/a.bin", "first/b.bin"])
        let magnet = await store.magnetLink(for: item.id)
        XCTAssertTrue(magnet.contains(hash))
        let didAdd = await store.addTracker("http://127.0.0.1:2/announce", for: item.id)
        XCTAssertTrue(didAdd)
        XCTAssertEqual(engine.trackers(for: try XCTUnwrap(onServer(hash)).id).count, 2)

        store.editableSettings.downloadSpeedLimitKBps = 321
        store.editableSettings.downloadSpeedLimited = true
        await store.waitForSettings()
        XCTAssertNil(store.activeAlertMessage)
        XCTAssertEqual(engine.engineSettings?.downloadSpeedLimitKBps, 321)
        XCTAssertEqual(engine.engineSettings?.downloadSpeedLimited, true)
        store.editableSettings.encryptionMode = 0
        await store.waitForSettings()
        XCTAssertEqual(engine.engineSettings?.encryptionMode, 0)

        store.removeTorrent(item.id, deleteLocalData: false)
        try await wait("removed") { onServer(hash) == nil }
        XCTAssertNotNil(onServer(other))

        // A wrong server says so, and keeps what is shown.
        engine.editableSettings.rpcEnabled = false
        await engine.waitForSettings()
        store.refreshSnapshot()
        try await wait("not connected") { store.serverProblem != nil }
        XCTAssertEqual(Set(store.torrents.map(\.hashString)), [other, early])
    }

    @MainActor
    private func wait(_ what: String, until isDone: () -> Bool) async throws {
        let end = Date.now.addingTimeInterval(20)
        while !isDone() {
            guard Date.now < end else { return XCTFail("Not in time: \(what)") }
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                XCTFail("Cancelled while waiting: \(what)")
                throw error
            }
        }
    }
}
