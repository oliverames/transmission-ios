import Foundation
import CryptoKit
import Network
import XCTest
@testable import Transmission

final class TransmissionBridgeTests: XCTestCase {
    private var tempRoot: URL!
    private var bridge: TRSessionBridge!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("tr-ios-tests-\(UUID().uuidString)", isDirectory: true)
        let configDir = tempRoot.appendingPathComponent("config", isDirectory: true)
        let downloadDir = tempRoot.appendingPathComponent("downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)

        bridge = TRSessionBridge(configDir: configDir.path, downloadDir: downloadDir.path)
        XCTAssertTrue(bridge.start(), "libtransmission session must start cleanly on iOS 27")
    }

    override func tearDownWithError() throws {
        bridge?.stop(withTimeout: 1.0)
        bridge = nil
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testSavedLogOutlivesTheAppAndStaysSmall() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        for batch in 0..<20 {
            await SavedLog(folder: folder, sizeLimit: 20_000).append((0..<20).map {
                LogEntryItem(level: .info, name: "test", message: "message \(batch * 20 + $0)")
            })
        }
        let reopened = SavedLog(folder: folder, sizeLimit: 20_000)
        let entries = await reopened.last(50)
        XCTAssertEqual(entries.map(\.message), (350..<400).map { "message \($0)" })
        let size = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
            .reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        XCTAssertLessThanOrEqual(size, 20_000)

        await reopened.clear()
        let cleared = await reopened.last(50)
        XCTAssertTrue(cleared.isEmpty)
    }

    /// What happened before the saved log was read matters most after a crash.
    @MainActor
    func testAFullSavedLogKeepsTheMessagesOfThisLaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        await SavedLog(folder: folder).append((0..<1000).map { LogEntryItem(level: .info, name: "test", message: "earlier \($0)") })

        let store = TransmissionStore(demoMode: true)
        store.note("before", about: "test")
        let load = Task { await store.loadSavedLog(in: folder) }
        await Task.yield()
        store.note("during", about: "test")
        await load.value

        // The app can write lines of its own meanwhile, such as about background time.
        let saved = await SavedLog(folder: folder).last(10).filter { $0.name == "test" }.map(\.message).suffix(3)
        XCTAssertEqual(Array(saved), ["earlier 999", "before", "during"])
        XCTAssertEqual(store.logEntries.count, 1000)
        XCTAssertEqual(store.logEntries.filter { $0.name == "test" }.suffix(2).map(\.message), ["before", "during"])
    }

    func testSessionStartsAndAppliesSettings() {
        XCTAssertTrue(bridge.isRunning)
        XCTAssertFalse(TRSessionBridge.shortVersionString.isEmpty)

        let settings = bridge.sessionSettings()
        settings.altSpeedEnabled = true
        settings.altSpeedDownKBps = 128
        settings.altSpeedUpKBps = 64
        settings.downloadQueueSize = 7
        settings.utpEnabled = true
        settings.dhtEnabled = true
        settings.verifyOnCompletion = true
        settings.defaultTrackers = "https://tracker.opentrackr.org/announce"
        bridge.applySessionSettings(settings)

        let reloaded = bridge.sessionSettings()
        XCTAssertTrue(reloaded.altSpeedEnabled)
        XCTAssertEqual(reloaded.altSpeedDownKBps, 128)
        XCTAssertEqual(reloaded.altSpeedUpKBps, 64)
        XCTAssertEqual(reloaded.downloadQueueSize, 7)
        XCTAssertTrue(reloaded.utpEnabled)
        XCTAssertTrue(reloaded.dhtEnabled)
        XCTAssertTrue(reloaded.verifyOnCompletion)
        XCTAssertEqual(reloaded.defaultTrackers, "https://tracker.opentrackr.org/announce")

        // Verify settings.json actually persisted across a full session restart
        let configDir = bridge.configDir
        let downloadDir = bridge.defaultDownloadDir
        bridge.stop(withTimeout: 1.0)
        bridge = TRSessionBridge(configDir: configDir, downloadDir: downloadDir)
        XCTAssertTrue(bridge.start())
        let afterRestart = bridge.sessionSettings()
        XCTAssertTrue(afterRestart.altSpeedEnabled)
        XCTAssertEqual(afterRestart.altSpeedDownKBps, 128)
        XCTAssertEqual(afterRestart.downloadQueueSize, 7)
        XCTAssertTrue(afterRestart.verifyOnCompletion)
        XCTAssertEqual(afterRestart.defaultTrackers, "https://tracker.opentrackr.org/announce")

        // Verify upstream Transmission Web UI is bundled for Remote Access
        let webIndex = Bundle.main.resourceURL?.appendingPathComponent("public_html/index.html")
        XCTAssertNotNil(webIndex)
        if let webIndex {
            XCTAssertTrue(FileManager.default.fileExists(atPath: webIndex.path))
        }
    }

    func testMagnetLinkInspectAddDuplicateAndControls() throws {
        let magnet = "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Ubuntu%20Test%20Image&tr=https%3A%2F%2Ftorrent.ubuntu.com%2Fannounce"

        let preview = try TRSessionBridge.inspectMagnetLink(magnet)
        XCTAssertEqual(preview.name, "Ubuntu Test Image")
        XCTAssertEqual(preview.hashString.lowercased(), "0123456789abcdef0123456789abcdef01234567")
        XCTAssertEqual(preview.trackers.first, "https://torrent.ubuntu.com/announce")
        XCTAssertEqual(preview.isMagnet, true)

        var error: NSError?
        var dupName: NSString?
        let torrentID = bridge.addMagnetLink(
            magnet,
            downloadDir: nil,
            paused: true,
            priority: .high,
            duplicateName: &dupName,
            error: &error
        )
        XCTAssertGreaterThan(torrentID, 0)
        XCTAssertNil(dupName)
        XCTAssertNil(error)

        let snap = bridge.torrent(withId: torrentID)
        XCTAssertNotNil(snap)
        XCTAssertEqual(snap?.priority, .high)
        XCTAssertEqual(snap?.activity, .stopped)

        // Duplicate detection
        let dupID = bridge.addMagnetLink(
            magnet,
            downloadDir: nil,
            paused: true,
            priority: .normal,
            duplicateName: &dupName,
            error: &error
        )
        XCTAssertEqual(dupID, -1)
        XCTAssertNotNil(dupName)

        // Per-torrent options round-trip
        bridge.setSequentialDownload(true, forTorrent: torrentID)
        bridge.setDownloadLimitKBps(250, enabled: true, forTorrent: torrentID)
        bridge.setRatioMode(.single, limit: 1.5, forTorrent: torrentID)

        let updated = bridge.torrent(withId: torrentID)
        XCTAssertEqual(updated?.isSequentialDownload, true)
        XCTAssertEqual(updated?.usesDownloadLimit, true)
        XCTAssertEqual(updated?.downloadLimitKBps, 250)
        XCTAssertEqual(updated?.ratioMode, .single)
        XCTAssertEqual(updated?.ratioLimit ?? 0, 1.5, accuracy: 0.01)

        bridge.removeTorrent(torrentID, deleteLocalData: false)
        // tr_torrentRemove completes asynchronously on libtransmission's session thread
        let deadline = Date().addingTimeInterval(2.0)
        while bridge.torrent(withId: torrentID) != nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertNil(bridge.torrent(withId: torrentID))
    }

    /// The app reads every transfer about once a second while the engine frees removed ones on its own thread.
    func testReadingTransfersWhileTheyAreRemoved() {
        for round in 0..<300 {
            let hash = String(format: "%040x", round + 1)
            let id = bridge.addMagnetLink(
                "magnet:?xt=urn:btih:\(hash)&dn=Removed%20\(round)&tr=https%3A%2F%2Ftracker.example%2Fannounce",
                downloadDir: nil,
                paused: true,
                priority: .normal,
                duplicateName: nil,
                error: nil
            )
            XCTAssertGreaterThan(id, 0)
            bridge.removeTorrent(id, deleteLocalData: false)

            let deadline = Date().addingTimeInterval(5)
            while bridge.torrent(withId: id) != nil, Date() < deadline {
                _ = bridge.allTorrents()
                _ = bridge.trackers(forTorrentId: id)
            }
            XCTAssertNil(bridge.torrent(withId: id))
        }
    }

    func testCreateInspectAndAddRealTorrentFile() throws {
        // Create a sample folder with nested files
        let sourceFolder = tempRoot.appendingPathComponent("SampleRelease", isDirectory: true)
        let subFolder = sourceFolder.appendingPathComponent("Docs", isDirectory: true)
        try FileManager.default.createDirectory(at: subFolder, withIntermediateDirectories: true)

        let payloadA = Data(repeating: 0x41, count: 65_536)
        let payloadB = Data("Transmission iOS 27 test readme".utf8)
        try payloadA.write(to: sourceFolder.appendingPathComponent("archive.bin"))
        try payloadB.write(to: subFolder.appendingPathComponent("README.txt"))

        let torrentOut = tempRoot.appendingPathComponent("SampleRelease.torrent")
        let exp = expectation(description: "Create .torrent via upstream tr_metainfo_builder")

        var createdOK = false
        var createError: String?
        _ = TRSessionBridge.createTorrent(
            fromPath: sourceFolder.path,
            outputPath: torrentOut.path,
            trackers: [["https://tracker.example.org/announce"]],
            comment: "Created by Transmission iOS 27 test",
            source: "unit-test",
            pieceSize: 32_768,
            isPrivate: true,
            anonymize: false
        ) { _ in
        } completion: { ok, err in
            createdOK = ok
            createError = err
            exp.fulfill()
        }

        wait(for: [exp], timeout: 10.0)
        XCTAssertTrue(createdOK, "Torrent creation failed: \(createError ?? "unknown")")

        let data = try Data(contentsOf: torrentOut)
        let preview = try TRSessionBridge.inspectTorrentData(data)
        XCTAssertEqual(preview.name, "SampleRelease")
        XCTAssertEqual(preview.isPrivate, true)
        XCTAssertEqual(preview.comment, "Created by Transmission iOS 27 test")
        XCTAssertEqual(preview.files.count, 2)

        var nsError: NSError?
        var dup: NSString?
        let id = bridge.addTorrentData(
            data,
            downloadDir: tempRoot.path,
            paused: true,
            priority: .normal,
            unwantedFileIndexes: nil,
            duplicateName: &dup,
            error: &nsError
        )
        XCTAssertGreaterThan(id, 0)

        let files = bridge.files(forTorrentId: id, limit: .max).map { TorrentFileItem(snapshot: $0) }
        XCTAssertEqual(files.count, 2)

        let tree = FileTreeNode.buildTree(from: files)
        XCTAssertEqual(tree.count, 2)
        XCTAssertTrue(tree.contains { $0.isFolder && $0.name == "Docs" })
        XCTAssertTrue(tree.contains { !$0.isFolder && $0.name == "archive.bin" })

        // Verify piece completeness query
        let completeness = bridge.pieceCompleteness(forTorrentId: id, cellCount: 32)
        XCTAssertGreaterThan(completeness.count, 0)

        // Verify tracker list edit
        XCTAssertTrue(bridge.setTrackerList("https://tracker.example.org/announce\n\nhttps://backup.example.org/announce", forTorrent: id))
        XCTAssertEqual(bridge.trackers(forTorrentId: id).count, 2)

        bridge.removeTorrent(id, deleteLocalData: false)
    }

    /// iOS can give the app a new container path on update; saved absolute paths must follow it.
    func testSavedPathsFollowTheAppContainerAfterItMoves() throws {
        let oldContainer = "/var/mobile/Containers/Data/Application/00000000-0000-0000-0000-000000000000"
        let settings = bridge.sessionSettings()
        settings.downloadDir = oldContainer + "/Documents/Downloads/Custom"
        bridge.applySessionSettings(settings)
        let id = addPausedMagnet(downloadDir: oldContainer + "/Documents/Downloads/Linux")
        XCTAssertGreaterThan(id, 0)

        try restartBridge()

        XCTAssertEqual(bridge.sessionSettings().downloadDir, NSHomeDirectory() + "/Documents/Downloads/Custom")
        XCTAssertEqual(bridge.allTorrents().map(\.downloadDir), [NSHomeDirectory() + "/Documents/Downloads/Linux"])
    }

    func testSequentialDownloadIsReportedAfterRestart() throws {
        let id = addPausedMagnet(downloadDir: nil)
        bridge.setSequentialDownload(true, forTorrent: id)
        try restartBridge()
        XCTAssertEqual(bridge.allTorrents().map(\.isSequentialDownload), [true])
    }

    /// iOS ends a suspended app without warning, so what is on disk after saving is all that survives.
    func testSavedTransfersSurviveTheAppBeingEnded() throws {
        let id = addPausedMagnet(downloadDir: nil)
        bridge.setSequentialDownload(true, forTorrent: id)
        bridge.saveTransfers()

        try reopenFromWhatIsOnDisk()
        XCTAssertEqual(bridge.allTorrents().map(\.isSequentialDownload), [true])
    }

    /// Otherwise the engine looks for the removed transfer's file, and logs an error, at every later launch.
    func testRemovedTransferIsForgottenWhenTheAppIsEnded() throws {
        let id = addPausedMagnet(downloadDir: nil)
        bridge.saveTransfers()
        XCTAssertEqual(try savedQueue().count, 1)

        bridge.removeTorrent(id, deleteLocalData: false)
        // Applying settings returns once the engine has finished the work queued before it.
        bridge.applySessionSettings(bridge.sessionSettings())
        XCTAssertEqual(try savedQueue(), [])

        try reopenFromWhatIsOnDisk()
        XCTAssertTrue(bridge.allTorrents().isEmpty)
    }

    func testMissingTransfersAreForgottenButUnreadableOnesAreReported() throws {
        _ = addPausedMagnet(downloadDir: nil)
        bridge.saveTransfers()
        let kept = try savedQueue()
        let configDir = URL(fileURLWithPath: bridge.configDir)
        bridge.stop(withTimeout: 1.0)

        // A folder can't be read as a torrent file.
        let unreadable = try XCTUnwrap(folder(holding: XCTUnwrap(kept.first), in: configDir)).appendingPathComponent("unreadable.torrent")
        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: true)
        try JSONEncoder().encode(["missing.torrent", "unreadable.torrent"] + kept)
            .write(to: configDir.appendingPathComponent("queue.json"))

        bridge = TRSessionBridge(configDir: configDir.path, downloadDir: tempRoot.appendingPathComponent("downloads").path)
        _ = bridge.drainLogMessages()
        XCTAssertTrue(bridge.start())
        XCTAssertEqual(bridge.allTorrents().count, 1)
        XCTAssertFalse(try savedQueue().contains("missing.torrent"))
        let errors = bridge.drainLogMessages().filter { $0.level == .error }.map(\.message)
        XCTAssertFalse(errors.contains { $0.contains("missing.torrent") }, "\(errors)")
        XCTAssertTrue(errors.contains { $0.contains("unreadable.torrent") }, "\(errors)")
    }

    /// The engine doesn't save the list again when a magnet link gets its details, which replace its file.
    func testATransferKeepsItsPlaceWhenItsMagnetLinkGotDetails() throws {
        for name in ["first.txt", "second.txt"] {
            var torrent = Data("d4:infod6:lengthi5e4:name\(name.utf8.count):\(name)12:piece lengthi16384e6:pieces20:".utf8)
            torrent.append(contentsOf: Insecure.SHA1.hash(data: Data(name.utf8)))
            torrent.append(Data("ee".utf8))
            let id = bridge.addTorrentData(
                torrent, downloadDir: tempRoot.appendingPathComponent("downloads").path, paused: true, priority: .normal,
                unwantedFileIndexes: nil, duplicateName: nil, error: nil
            )
            XCTAssertGreaterThan(id, 0)
        }
        bridge.saveTransfers()
        let configDir = URL(fileURLWithPath: bridge.configDir)
        bridge.stop(withTimeout: 1.0)

        var saved = try savedQueue()
        XCTAssertEqual(saved.count, 2)
        saved[0] = saved[0].replacingOccurrences(of: ".torrent", with: ".magnet")
        try JSONEncoder().encode(saved).write(to: configDir.appendingPathComponent("queue.json"))

        bridge = TRSessionBridge(configDir: configDir.path, downloadDir: tempRoot.appendingPathComponent("downloads").path)
        XCTAssertTrue(bridge.start())
        XCTAssertEqual(bridge.allTorrents().sorted { $0.queuePosition < $1.queuePosition }.map(\.name), ["first.txt", "second.txt"])
    }

    private func savedQueue() throws -> [String] {
        let file = URL(fileURLWithPath: bridge.configDir).appendingPathComponent("queue.json")
        return try JSONDecoder().decode([String].self, from: Data(contentsOf: file))
    }

    private func folder(holding name: String, in directory: URL) throws -> URL? {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) }
    }

    /// Losing either change would leave the transfer looking for its files in the wrong place.
    @MainActor
    func testRenamingAndMovingSurviveTheAppBeingEnded() async throws {
        let contents = Data("hello".utf8)
        let downloads = tempRoot.appendingPathComponent("downloads", isDirectory: true)
        try contents.write(to: downloads.appendingPathComponent("note.txt"))
        var torrent = Data("d4:infod6:lengthi5e4:name8:note.txt12:piece lengthi16384e6:pieces20:".utf8)
        torrent.append(contentsOf: Insecure.SHA1.hash(data: contents))
        torrent.append(Data("ee".utf8))
        let (id, percent) = try await addUsingFiles(torrent, in: downloads)
        XCTAssertEqual(percent, 100)

        let renamed = await bridge.renameTorrent(id, oldPath: "note.txt", newName: "renamed.txt")
        XCTAssertTrue(renamed.0, renamed.1 ?? "")
        let archive = downloads.appendingPathComponent("Archive", isDirectory: true)
        let moved = await bridge.moveTorrent(id, toDirectory: archive.path)
        XCTAssertTrue(moved.0, moved.1 ?? "")
        // Applying settings returns once the engine has finished the work queued before it.
        bridge.applySessionSettings(bridge.sessionSettings())

        try reopenFromWhatIsOnDisk()
        XCTAssertEqual(bridge.allTorrents().map(\.name), ["renamed.txt"])
        XCTAssertEqual(bridge.allTorrents().map(\.downloadDir), [archive.path])
        XCTAssertEqual(try Data(contentsOf: archive.appendingPathComponent("renamed.txt")), contents)
    }

    /// Downloads from a web server go through the app's own networking code, which has to keep to the limit by itself.
    func testSpeedLimitAppliesToDownloadsFromAWebServer() async throws {
        let contents = Data((0..<1_048_576).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
        let server = try RangeServer(contents: contents)
        let port = try await server.start()
        defer { server.stop() }

        let settings = bridge.sessionSettings()
        settings.altSpeedEnabled = true
        settings.altSpeedDownKBps = 100
        bridge.applySessionSettings(settings)

        var torrent = Data("d4:infod6:lengthi1048576e4:name8:file.bin12:piece lengthi1048576e6:pieces20:".utf8)
        torrent.append(contentsOf: Insecure.SHA1.hash(data: contents))
        let url = "http://127.0.0.1:\(port)/file.bin"
        torrent.append(Data("e8:url-list\(url.utf8.count):\(url)e".utf8))
        let downloads = tempRoot.appendingPathComponent("downloads", isDirectory: true)
        let id = bridge.addTorrentData(
            torrent, downloadDir: downloads.path, paused: false, priority: .normal,
            unwantedFileIndexes: nil, duplicateName: nil, error: nil
        )
        XCTAssertGreaterThan(id, 0)

        // At 100 KB a second the file takes ten seconds. Without the limit it is here at once.
        await fulfillment(of: [server.gotRequest], timeout: 30)
        try await Task.sleep(for: .seconds(3))
        XCTAssertGreaterThan(try XCTUnwrap(bridge.allTorrents().first).leftUntilDone, 0)

        settings.altSpeedEnabled = false
        bridge.applySessionSettings(settings)
        for _ in 0..<60 where bridge.allTorrents().first?.leftUntilDone != 0 {
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertEqual(bridge.allTorrents().first?.leftUntilDone, 0)
        XCTAssertEqual(try Data(contentsOf: downloads.appendingPathComponent("file.bin")), contents)
    }

    /// Finished downloads are verified unless that was turned off. The engine reports them as finished only after that.
    func testAFinishedDownloadIsVerifiedAndThenReported() async throws {
        XCTAssertTrue(bridge.sessionSettings().verifyOnCompletion)
        let finished = expectation(description: "The engine reported the download as finished")
        bridge.onTorrentCompleted = { _, completeness, _ in
            if completeness == .seed { finished.fulfill() }
        }

        let contents = Data((0..<65_536).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let server = try RangeServer(contents: contents)
        let port = try await server.start()
        defer { server.stop() }
        var torrent = Data("d4:infod6:lengthi65536e4:name8:file.bin12:piece lengthi65536e6:pieces20:".utf8)
        torrent.append(contentsOf: Insecure.SHA1.hash(data: contents))
        let url = "http://127.0.0.1:\(port)/file.bin"
        torrent.append(Data("e8:url-list\(url.utf8.count):\(url)e".utf8))
        let id = add(torrent, to: tempRoot.appending(path: "downloads"), paused: false)
        XCTAssertGreaterThan(id, 0)

        await fulfillment(of: [finished], timeout: 60)
        XCTAssertEqual(bridge.allTorrents().first?.leftUntilDone, 0)

        // iOS ends the app without closing the engine, which has to have saved the totals by then.
        bridge.saveTransfers()
        try reopenFromWhatIsOnDisk()
        XCTAssertEqual(bridge.cumulativeStats().downloadedBytes, 65_536)
        bridge.resetStats()
        try reopenFromWhatIsOnDisk()
        XCTAssertEqual(bridge.cumulativeStats().downloadedBytes, 0)
    }

    func testRulesPauseOnlyWhatRunsAndResumeOnlyThat() {
        var hold = UsageHold()
        XCTAssertEqual(hold.apply(.pause, running: ["a", "b"], speedLimitIsOn: false).pause, ["a", "b"])
        // The engine needs a moment to stop them, and "c" was paused by hand long before.
        hold.resumedOrPausedByHand(["b"])
        XCTAssertEqual(hold.apply(.pause, running: ["b"], speedLimitIsOn: false), .init())

        let changes = hold.apply(.proceed, running: ["b"], speedLimitIsOn: false)
        XCTAssertEqual(changes.resume, ["a"])
        XCTAssertEqual(hold, UsageHold())
    }

    func testATransferResumedThroughRemoteAccessKeepsRunning() {
        var hold = UsageHold()
        XCTAssertEqual(hold.apply(.pause, running: ["a"], speedLimitIsOn: false).pause, ["a"])
        XCTAssertEqual(hold.apply(.pause, running: ["a"], speedLimitIsOn: false).pause, ["a"], "The engine hasn't stopped it yet")
        XCTAssertEqual(hold.apply(.pause, running: [], speedLimitIsOn: false), .init())
        XCTAssertEqual(hold.apply(.pause, running: ["a"], speedLimitIsOn: false), .init())
    }

    func testARuleThatEndsBeforeTheEngineStoppedATransferStillResumesIt() {
        var hold = UsageHold()
        XCTAssertEqual(hold.apply(.pause, running: ["a"], speedLimitIsOn: false).pause, ["a"])
        XCTAssertEqual(hold.apply(.proceed, running: ["a"], speedLimitIsOn: false).resume, [])
        XCTAssertEqual(hold.apply(.proceed, running: [], speedLimitIsOn: false).resume, ["a"])
        XCTAssertEqual(hold, UsageHold())

        // One that never stops was started again by someone, so nothing waits for it for long.
        _ = hold.apply(.pause, running: ["a"], speedLimitIsOn: false)
        for _ in 0..<20 { XCTAssertEqual(hold.apply(.proceed, running: ["a"], speedLimitIsOn: false).resume, []) }
        XCTAssertEqual(hold.apply(.proceed, running: [], speedLimitIsOn: false).resume, [])
    }

    func testAWeeklyUpdateOnlyTakesOutTrackersThatAListAdded() {
        let mine = "udp://mine.example:1/announce"
        let (a, b, c) = ("udp://a.example:1/announce", "udp://b.example:1/announce", "udp://c.example:1/announce")
        let typed = "\(mine)\n\n\(b)"
        let first = TransmissionStore.trackers(typed, adding: "\(a)\n\(b)")
        let added = TransmissionStore.addedTrackers(to: typed, from: "\(a)\n\(b)", before: [])
        XCTAssertEqual(added, [a])
        XCTAssertEqual(TransmissionStore.trackers(first, adding: c, replacing: added), "\(mine)\n\n\(b)\n\n\(c)")
        XCTAssertEqual(TransmissionStore.addedTrackers(to: first, from: "\(a)\n\(c)", before: added), [a, c])
    }

    func testARuleDoesNotEndAScheduledSpeedLimit() throws {
        var hold = UsageHold()
        _ = hold.apply(.slowDown, running: [], speedLimitIsOn: false)
        XCTAssertNil(hold.apply(.proceed, running: [], speedLimitIsOn: true, speedLimitIsScheduled: true).speedLimit)

        var settings = SessionSettingsModel()
        settings.altSpeedTimeBeginMinutes = 22 * 60
        settings.altSpeedTimeEndMinutes = 6 * 60
        settings.altSpeedTimeDayMask = 1 << 6
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        // December 26, 2026 is a Saturday.
        let at = { (day: Int, hour: Int) in calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
        XCTAssertFalse(settings.speedLimitIsScheduled(at: at(26, 23), calendar: calendar))
        settings.altSpeedTimeEnabled = true
        XCTAssertTrue(settings.speedLimitIsScheduled(at: at(26, 23), calendar: calendar))
        XCTAssertTrue(settings.speedLimitIsScheduled(at: at(27, 5), calendar: calendar))
        XCTAssertFalse(settings.speedLimitIsScheduled(at: at(27, 23), calendar: calendar))
        XCTAssertFalse(settings.speedLimitIsScheduled(at: at(26, 5), calendar: calendar))
    }

    func testRulesLeaveSpeedLimitModeAsPeopleSetIt() {
        var hold = UsageHold()
        XCTAssertEqual(hold.apply(.slowDown, running: [], speedLimitIsOn: false).speedLimit, true)
        XCTAssertEqual(hold.apply(.proceed, running: [], speedLimitIsOn: true).speedLimit, false)

        // It was on before the rule applied, so it stays on afterwards.
        XCTAssertNil(hold.apply(.slowDown, running: [], speedLimitIsOn: true).speedLimit)
        XCTAssertNil(hold.apply(.proceed, running: [], speedLimitIsOn: true).speedLimit)

        // Turned off by hand while the rule applies.
        _ = hold.apply(.slowDown, running: [], speedLimitIsOn: false)
        hold.speedLimitTurnedOffByHand()
        XCTAssertNil(hold.apply(.slowDown, running: [], speedLimitIsOn: false).speedLimit)
    }

    func testTheStrictestRuleApplies() {
        var rules = UsageRules()
        XCTAssertNil(rules.current(in: [.cellular, .lowPowerMode]))
        rules[.cellular] = .slowDown
        rules[.lowPowerMode] = .pause
        XCTAssertEqual(rules.current(in: [.cellular])?.action, .slowDown)
        XCTAssertEqual(rules.current(in: [.cellular, .lowPowerMode])?.because, .lowPowerMode)
        XCTAssertNil(rules.current(in: [.lowDataMode]))
    }

    func testAHotspotFollowsTheCellularRuleUntilItHasItsOwn() {
        XCTAssertEqual(UsageRules.conditions(expensive: true, constrained: false, cellular: false, vpn: true), [.hotspot])
        XCTAssertEqual(UsageRules.conditions(expensive: true, constrained: false, cellular: true, vpn: false), [.cellular, .noVPN])
        var rules = UsageRules()
        rules[.cellular] = .pause
        XCTAssertEqual(rules[.hotspot], .pause)
        rules[.hotspot] = .proceed
        XCTAssertNil(rules.current(in: [.hotspot]))
    }

    func testDownloadsWaitForSomeRoomBeyondTheLimit() {
        var floor = SpaceFloor()
        floor.update(free: 900, keeping: 1_000)
        XCTAssertTrue(floor.isLow)
        floor.update(free: nil, keeping: 1_000)
        floor.update(free: 1_100, keeping: 1_000)
        XCTAssertTrue(floor.isLow)
        floor.update(free: 1_000 + SpaceFloor.margin, keeping: 1_000)
        XCTAssertFalse(floor.isLow)
    }

    func testKnownTrackersAreAddedOnceAndEachInItsOwnTier() {
        let list = "udp://a.example:1/announce\n\nudp://b.example:2/announce\n\n<html>\n"
        XCTAssertEqual(
            TransmissionStore.trackers("udp://a.example:1/announce\n", adding: list),
            "udp://a.example:1/announce\n\nudp://b.example:2/announce"
        )
        XCTAssertEqual(TransmissionStore.trackers("", adding: "https://c.example/announce"), "https://c.example/announce")
        // A later list takes out only what an earlier one added.
        XCTAssertEqual(
            TransmissionStore.trackers(
                "udp://mine.example:1\nudp://mine.example:2\n\nudp://old.example:1\n\nudp://kept.example:1",
                adding: "udp://kept.example:1\nudp://new.example:1",
                replacing: ["udp://old.example:1", "udp://kept.example:1"]
            ),
            "udp://mine.example:1\nudp://mine.example:2\n\nudp://kept.example:1\n\nudp://new.example:1"
        )
    }

    func testOnlyFilesThatNothingUsesAreLeftoversAndCanBeDeleted() async throws {
        let root = tempRoot.appending(path: "storage", directoryHint: .isDirectory)
        let paths = [
            "done.iso", "Album/01.flac", "Album/notes.txt", "Film.mkv.part", "Group/Sub/used.bin", "Group/Sub/old.bin",
            "Left/a.bin", "Left/deep/b.bin", ".hidden/c.bin", ".incomplete/old.part", "Kept/Folder/x.bin",
            "Copies/Done/copy.bin", "Copies/Done/Folder/copy.bin",
        ]
        for path in paths {
            let file = root.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 5_000).write(to: file)
        }
        let outside = tempRoot.appending(path: "outside.bin")
        try Data(repeating: 1, count: 5_000).write(to: outside)
        try FileManager.default.createDirectory(at: root.appending(path: "Empty"), withIntermediateDirectories: true)

        var scan = StorageScan(root: root)
        scan.keepFolder("Kept/Folder")
        scan.leaveAlone("Copies/Done")
        scan.add(names: ["DONE.iso"], in: [root.path], isComplete: true)
        scan.add(names: ["Album"], in: [root.path], isComplete: true)
        scan.add(names: ["Film.mkv"], in: [root.path, "/somewhere/else"], isComplete: false)
        scan.add(names: ["used.bin"], in: [root.path + "/Group/Sub"], isComplete: true)

        let report = await scan.report()
        XCTAssertEqual(Set(report.leftovers.map(\.path)), ["Group/Sub/old.bin", "Left", ".incomplete/old.part", "Kept/Folder/x.bin"])
        XCTAssertGreaterThan(report.finished, report.unfinished)
        XCTAssertGreaterThan(report.unfinished, 0)

        var ofCopies = StorageScan(root: root)
        ofCopies.leaveAlone("")
        ofCopies.add(names: ["used.bin"], in: [root.path + "/Group/Sub"], isComplete: true)
        let countsOnly = await ofCopies.report()
        XCTAssertEqual(countsOnly.leftovers, [])
        XCTAssertGreaterThan(countsOnly.finished, 0)

        // One that came into use since, and one that never was a leftover, both stay.
        scan.add(names: ["old.bin"], in: [root.path + "/Group/Sub"], isComplete: false)
        let forged = StorageReport.Leftover(path: "../outside.bin", size: 1, isFolder: false)
        let remaining = await scan.delete(report.leftovers + [forged])
        XCTAssertEqual(Set(remaining), ["old.bin", "outside.bin"])
        let left = paths.filter { FileManager.default.fileExists(atPath: root.appending(path: $0).path) }
        XCTAssertEqual(Set(left), Set(paths).subtracting(["Left/a.bin", "Left/deep/b.bin", ".incomplete/old.part", "Kept/Folder/x.bin"]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testTheSafariExtensionOnlyHandsOverWebAddresses() throws {
        func address(_ text: String) throws -> String? {
            TransmissionStore.torrentAddress(in: try XCTUnwrap(URL(string: text)))?.absoluteString
        }
        XCTAssertEqual(
            try address("transmission-add:https%3A%2F%2Fa.example%2Fget%2Fx%2520y.torrent%3Fid%3D1%26k%3Da%252Fb"),
            "https://a.example/get/x%20y.torrent?id=1&k=a%2Fb"
        )
        for refused in ["file%3A%2F%2F%2Fetc%2Fhosts", "magnet%3A%3Fxt%3D1", "https%3A%2F%2F", ""] {
            XCTAssertNil(try address("transmission-add:\(refused)"), refused)
        }
        XCTAssertNil(try address("https://a.example/x.torrent"))
    }

    func testSharedLinksAreHandedOutOnceAndInOrder() throws {
        let folder = tempRoot.appending(path: "Shared", directoryHint: .isDirectory)
        let magnet = SharedLinks.Item.link(try XCTUnwrap(URL(string: "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567")))
        try SharedLinks.save(magnet, in: folder)
        Thread.sleep(forTimeInterval: 0.01)
        try SharedLinks.save(.torrent(Data("d4:infoe".utf8)), in: folder)
        XCTAssertEqual(SharedLinks.take(from: folder), [magnet, .torrent(Data("d4:infoe".utf8))])
        XCTAssertEqual(SharedLinks.take(from: folder), [])

        // What build 6 saved still arrives after an update.
        try JSONEncoder().encode(magnet).write(to: folder.appending(path: "1.json"))
        XCTAssertEqual(SharedLinks.take(from: folder), [magnet])
    }

    func testOnlyFilesSmallEnoughToBeATorrentAreShared() async throws {
        let folder = tempRoot.appending(path: "Shared", directoryHint: .isDirectory)
        let file = tempRoot.appending(path: "movie.torrent")
        try Data("d4:infoe".utf8).write(to: file)
        try SharedLinks.save(torrentFile: file, in: folder)
        XCTAssertEqual(SharedLinks.take(from: folder), [.torrent(Data("d4:infoe".utf8))])

        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(SharedLinks.largestTorrentFile) + 1)
        try handle.close()
        // A URL remembers the size it was asked for before.
        let largeFile = URL(filePath: file.path)
        XCTAssertThrowsError(try SharedLinks.save(torrentFile: largeFile, in: folder))
        XCTAssertEqual(SharedLinks.take(from: folder), [])
        do {
            _ = try await PendingTorrentAdd.read(largeFile)
            XCTFail("Too large to be a torrent")
        } catch {}
    }

    func testAMagnetLinkIsFoundInSharedText() {
        let magnet = "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=A"
        XCTAssertEqual(SharedLinks.link(in: "Look at this:\n<\(magnet)> nice")?.absoluteString, magnet)
        XCTAssertEqual(SharedLinks.link(in: " https://example.org/a.torrent\n")?.absoluteString, "https://example.org/a.torrent")
        XCTAssertNil(SharedLinks.link(in: "See https://example.org for more"))
        XCTAssertNil(SharedLinks.link(in: "Hello"))
    }

    @MainActor
    func testOpenedFileCopiesAreNotLeftInTheInbox() async throws {
        let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let copy = inbox.appending(path: "\(UUID().uuidString).torrent")
        let torrent = "d4:infod6:lengthi5e4:name8:note.txt12:piece lengthi16384e6:pieces20:aaaaaaaaaaaaaaaaaaaaee"
        try Data(torrent.utf8).write(to: copy)

        let store = TransmissionStore(demoMode: true)
        store.showAddOptionsSheet = true
        await store.openTorrentFile(copy)
        XCTAssertEqual(store.pendingAdd?.name, "note.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    @MainActor
    func testOpeningATorrentOnlyDeletesAcceptedInboxCopies() async throws {
        let documents = URL.documentsDirectory
        let folder = documents.appending(path: "Downloads/\(UUID().uuidString)", directoryHint: .isDirectory)
        let inboxes = [folder.appending(path: "Inbox"), documents.appending(path: "Inbox")]
        let download = inboxes[0].appending(path: "a.torrent")
        let unreadable = inboxes[1].appending(path: "\(UUID().uuidString).torrent")
        for inbox in inboxes { try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true) }
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: unreadable)
        }
        try Data("d4:infod6:lengthi5e4:name8:note.txt12:piece lengthi16384e6:pieces20:aaaaaaaaaaaaaaaaaaaaee".utf8)
            .write(to: download)
        try Data("not a torrent".utf8).write(to: unreadable)

        let store = TransmissionStore(demoMode: true)
        store.showAddOptionsSheet = true
        await store.openTorrentFile(download)
        XCTAssertEqual(store.pendingAdd?.name, "note.txt")
        await store.openTorrentFile(unreadable)
        XCTAssertTrue(FileManager.default.fileExists(atPath: download.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unreadable.path))
    }

    private func downloading(_ id: Int, left: UInt64, peers: Int = 0) -> TorrentItem {
        TorrentItem(id: id, hashString: "\(id)", name: "File \(id)", status: .downloading, totalSize: 100, sizeWhenDone: 100, leftUntilDone: left,
                    percentComplete: 0, percentDone: 0, peersConnected: peers)
    }

    @MainActor
    func testOnlyADownloadThatJustRanCountsAsFailed() {
        func item(_ id: Int, status: TorrentStatusKind, errorType: Int = 0, left: UInt64 = 50) -> TorrentItem {
            TorrentItem(id: id, hashString: "\(id)", name: "File \(id)", errorString: errorType == 0 ? "" : "No space left on device",
                        status: status, errorType: errorType, totalSize: 100, sizeWhenDone: 100, leftUntilDone: left,
                        percentComplete: left == 0 ? 1 : 0.5, percentDone: left == 0 ? 1 : 0.5)
        }
        let before = [item(1, status: .downloading), item(2, status: .stopped, errorType: 3), item(3, status: .downloading), item(4, status: .seeding, left: 0)]
        let after = [
            item(1, status: .stopped, errorType: 3), item(2, status: .stopped, errorType: 3),
            item(3, status: .downloading, errorType: 2), item(4, status: .stopped, errorType: 3, left: 0),
        ]
        XCTAssertEqual(TransmissionStore.failedDownloads(in: after, since: before).map(\.id), [1])
        XCTAssertEqual(TransmissionStore.failedDownloads(in: after, since: after).map(\.id), [])
    }

    func testAClosedFolderHidesEverythingInIt() {
        func file(_ id: Int, _ name: String) -> TorrentFileItem {
            TorrentFileItem(id: id, name: name, length: 1, have: 0, progress: 0, priority: .normal, wanted: true)
        }
        let tree = FileTreeNode.buildTree(from: [file(0, "a/b/one"), file(1, "a/two"), file(2, "three")])
        XCTAssertEqual(tree.rows(collapsed: []).map(\.node.name), ["a", "b", "one", "two", "three"])
        XCTAssertEqual(tree.rows(collapsed: []).map(\.depth), [0, 1, 2, 1, 0])
        XCTAssertEqual(tree.rows(collapsed: ["dir-a"]).map(\.node.name), ["a", "three"])
    }

    /// An address can lead to the download itself instead of its torrent file.
    func testAnAddressIsNotReadPastTheSizeOfATorrentFile() async throws {
        let server = try RangeServer(contents: Data(count: PendingTorrentAdd.largestTorrentFile + 1))
        let port = try await server.start()
        defer { server.stop() }
        do {
            _ = try await PendingTorrentAdd(address: "http://127.0.0.1:\(port)/file.bin")
            XCTFail("A file this large is not a torrent file")
        } catch {
            XCTAssertEqual(error.localizedDescription, AddProblem.notATorrent.localizedDescription)
        }
    }

    func testStalledDownloadsDoNotCountAsMoving() {
        var pulse = DownloadPulse()
        let start = Date(timeIntervalSince1970: 1_000)
        pulse.update([downloading(1, left: 90)], at: start)
        XCTAssertFalse(pulse.isMoving(1, at: start), "A download nobody shares must not ask for background time at launch")

        pulse.start(1, at: start)
        XCTAssertTrue(pulse.isMoving(1, at: start + 5), "A new download gets time to find a peer")
        pulse.update([downloading(1, left: 80)], at: start + 20)
        pulse.update([downloading(1, left: 80)], at: start + 40)
        XCTAssertTrue(pulse.isMoving(1, at: start + 40))
        pulse.update([downloading(1, left: 80)], at: start + 46)
        XCTAssertFalse(pulse.isMoving(1, at: start + 46))
    }

    private final class FakeTask: ContinuedTask {
        let progress = Progress()
        var titles: [String] = []
        var results: [Bool] = []
        func updateTitle(_ title: String, subtitle: String) { titles.append(title) }
        func setTaskCompleted(success: Bool) { results.append(success) }
    }

    @MainActor
    func testABackgroundDownloadStoppedByAnErrorIsReportedAsFailed() {
        let task = FakeTask()
        let download = BackgroundDownload(task: task)
        let item = downloading(1, left: 40)
        download.update(downloads: [item], all: [item], speed: 5)
        download.end(failed: true)
        XCTAssertEqual(task.results, [false])
    }

    @MainActor
    func testPausedBackgroundDownloadIsHandedBackOnceAndNotAsAFailure() {
        for reason in [BackgroundPause.nothingArriving, .endedBySystem] {
            let task = FakeTask()
            let download = BackgroundDownload(task: task)
            let item = downloading(1, left: 40)
            download.update(downloads: [item], all: [item], speed: 5)
            XCTAssertEqual(task.progress.fractionCompleted, 0.6, accuracy: 0.001)

            download.end(pausedBecause: reason)
            download.end()
            download.update(downloads: [item], all: [item], speed: 5)
            XCTAssertEqual(task.results, [true])
            XCTAssertEqual(task.titles, ["File 1", "Paused in the background"])
        }
    }

    /// iOS ended these tasks as failed: each added transfer looked like progress, but the task's own never moved.
    @MainActor
    func testAddingTransfersDoesNotHideATaskThatStandsStill() {
        let start = Date(timeIntervalSince1970: 1_000)
        let task = FakeTask()
        let download = BackgroundDownload(task: task, at: start)
        var items: [TorrentItem] = []
        for step in 0..<3 {
            items.append(downloading(step + 1, left: 100))
            download.update(downloads: items, all: items, speed: 0, at: start + Double(step) * 10)
        }
        XCTAssertFalse(download.isStandingStill(at: start + 24))
        XCTAssertTrue(download.isStandingStill(at: start + 25))

        items[0] = downloading(1, left: 90)
        download.update(downloads: items, all: items, speed: 5, at: start + 26)
        XCTAssertFalse(download.isStandingStill(at: start + 50))
        XCTAssertTrue(download.isStandingStill(at: start + 51))
    }

    @MainActor
    func testBackgroundProgressNeverFallsWhenAMagnetLinkGetsItsSize() {
        let start = Date(timeIntervalSince1970: 1_000)
        let task = FakeTask()
        let download = BackgroundDownload(task: task, at: start)
        func magnet(_ part: Double) -> TorrentItem {
            TorrentItem(id: 1, hashString: "1", name: "Link", status: .downloading, hasMetadata: false, totalSize: 0,
                        sizeWhenDone: 0, leftUntilDone: 0, percentComplete: 0, percentDone: 0, metadataPercentComplete: part)
        }
        var fractions: [Double] = []
        for (step, item) in [magnet(0), magnet(0.5), magnet(1), downloading(1, left: 100), downloading(1, left: 99), downloading(1, left: 0)].enumerated() {
            download.update(downloads: [item], all: [item], speed: 1, at: start + Double(step))
            fractions.append(task.progress.fractionCompleted)
        }
        XCTAssertEqual(fractions, fractions.sorted())
        XCTAssertLessThan(fractions[2], fractions[4], "Data that arrives after the details must count as progress")
        XCTAssertEqual(try XCTUnwrap(fractions.last), 1, accuracy: 0.001)
    }

    func testLiveActivitiesStayWithTheirTransfersAndTheRestShareOne() {
        let items = (1...7).map { downloading($0, left: 50) }
        let plan = LiveActivityPlan(candidates: items, shown: ["6", "7"], limit: 5)
        XCTAssertEqual(plan.own, ["6", "7", "1", "2"])
        XCTAssertEqual(plan.rest, ["3", "4", "5"])
        XCTAssertEqual(LiveActivityPlan(candidates: Array(items.prefix(5)), shown: [], limit: 5).rest, [])

        var limit = LiveActivityLimit()
        let now = Date.now
        limit.lower(to: 3, at: now)
        XCTAssertEqual(limit.current(at: now.addingTimeInterval(60)), 3)
        XCTAssertEqual(limit.current(at: now.addingTimeInterval(601)), LiveActivityPlan.usualLimit)
    }

    func testAFailedMoveDoesNotBlockTheNextTry() throws {
        let manager = FileManager.default
        let source = tempRoot.appending(path: "old", directoryHint: .isDirectory)
        let target = tempRoot.appending(path: "Music/New", directoryHint: .isDirectory)
        try manager.createDirectory(at: source.appending(path: "Album/Art"), withIntermediateDirectories: true)
        try manager.createDirectory(at: tempRoot.appending(path: "Music"), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: source.appending(path: "Album/Art/1.jpg"))
        let move = TransferMove(files: ["Album/Art/1.jpg", "Album/2.flac"], source: source, destination: target)
        let missing = move.missingFolders()

        // What the engine leaves when it fails after the first file.
        try manager.createDirectory(at: target.appending(path: "Album/Art"), withIntermediateDirectories: true)
        try manager.moveItem(at: source.appending(path: "Album/Art/1.jpg"), to: target.appending(path: "Album/Art/1.jpg"))
        XCTAssertEqual(move.undo(madeFolders: missing), [])
        XCTAssertTrue(manager.fileExists(atPath: source.appending(path: "Album/Art/1.jpg").path))
        XCTAssertFalse(manager.fileExists(atPath: target.path))
        XCTAssertTrue(manager.fileExists(atPath: tempRoot.appending(path: "Music").path), "It was there before the move")
        XCTAssertNil(move.takenName())

        // A folder that someone has put something in stays.
        try manager.createDirectory(at: target.appending(path: "Album/Art"), withIntermediateDirectories: true)
        try Data().write(to: target.appending(path: "note.txt"))
        XCTAssertEqual(move.undo(madeFolders: missing), [])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: target.path), ["note.txt"])
    }

    func testConnectedPeersThatSendNothingCountAsStalledAfterTwoMinutes() {
        var watch = ArrivalWatch()
        let start = Date.now
        let item = downloading(1, left: 50, peers: 1)
        var quiet: Set<Int> = []
        for second in stride(from: 0.0, through: 119, by: 1) { quiet = watch.quiet(in: [item], at: start + second) }
        XCTAssertEqual(quiet, [])
        XCTAssertEqual(watch.quiet(in: [item], at: start + 120), [1])
        XCTAssertEqual(watch.quiet(in: [downloading(1, left: 49, peers: 1)], at: start + 121), [], "Data arrived")
        // iOS suspended the app for an hour.
        XCTAssertEqual(watch.quiet(in: [downloading(1, left: 49, peers: 1)], at: start + 3_721), [])
    }

    /// Leaving the field used to write back the number from before a tap on the stepper.
    func testLeavingANumberFieldKeepsWhatTheStepperChanged() {
        var speed = 100
        func store(_ typed: String) -> String {
            speed = min(max(Int(typed) ?? speed, 10), 500)
            return String(speed)
        }
        var draft = FieldDraft()
        draft.show(String(speed))

        speed = 200
        draft.valueChanged(to: String(speed))
        XCTAssertEqual(draft.shown, "200")
        draft.save(store)
        XCTAssertEqual(speed, 200)

        // A number that is too low is corrected when typing pauses, without changing the text under the cursor.
        draft.shown = "3"
        draft.save(store)
        draft.valueChanged(to: String(speed))
        XCTAssertEqual(speed, 10)
        XCTAssertEqual(draft.shown, "3")

        speed = 110
        draft.valueChanged(to: String(speed))
        draft.save(store)
        XCTAssertEqual(speed, 110)

        draft.shown = "300"
        draft.save(store)
        XCTAssertEqual(speed, 300)
    }

    func testSeedingShowsAgainOnlyWhenTheResultLeftByItself() {
        let now = Date.now
        let result = FinishedResult(activityID: "a", leavesAt: now + 1_800)
        XCTAssertEqual(result.fate(isShowing: true, at: now + 60), .showing)
        XCTAssertEqual(result.fate(isShowing: false, at: now + 60), .swipedAway)
        XCTAssertEqual(result.fate(isShowing: false, at: now + 1_801), .expired)
    }

    func testFoldersOutsideDownloadsAreRefused() throws {
        let folders = DownloadFolders(root: tempRoot.appending(path: "downloads", directoryHint: .isDirectory))
        for path in ["..", "../Other", "Movies/../..", "./x", ".hidden", "a//b"] {
            XCTAssertNil(folders.url(for: path), path)
        }
        XCTAssertEqual(DownloadFolders.cleaned(" /Movies/Old/ "), "Movies/Old")
        XCTAssertEqual(folders.path(of: tempRoot.appending(path: "downloads/Movies").path), "Movies")
        XCTAssertNil(folders.path(of: tempRoot.path))

        try FileManager.default.createSymbolicLink(at: folders.root.appending(path: "link"), withDestinationURL: tempRoot)
        XCTAssertNil(folders.url(for: "link"))
        XCTAssertNil(folders.url(for: "link/new"))
    }

    /// The engine calls such a rename a success, and the transfer then owns the other file.
    func testARenameNeverTakesAnotherFilesName() throws {
        let folder = tempRoot.appending(path: "names", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["film.mp4", "someone else.mp4", "unfinished.mp4.part"] {
            try Data().write(to: folder.appending(path: name))
        }
        func isTaken(_ name: String) throws -> Bool { try DownloadFolders.isTaken(name, renaming: "film.mp4", in: [folder.path]) }
        XCTAssertTrue(try isTaken("someone else.mp4"))
        XCTAssertTrue(try isTaken("unfinished.mp4"))
        XCTAssertFalse(try isTaken("Film.mp4"))
        XCTAssertFalse(try isTaken("new.mp4"))
    }

    @MainActor
    func testRenamingARealTransferLeavesOtherFilesAlone() async throws {
        let folder = tempRoot.appending(path: "rename", directoryHint: .isDirectory)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let mine = folder.appending(path: "mine.txt"), other = folder.appending(path: "other.txt")
        try Data("mine".utf8).write(to: mine)
        try Data("someone else's".utf8).write(to: other)

        let torrent = tempRoot.appending(path: "mine.torrent")
        let created = await withCheckedContinuation { continuation in
            _ = TRSessionBridge.createTorrent(
                fromPath: mine.path, outputPath: torrent.path, trackers: [], comment: nil, source: nil,
                pieceSize: 32_768, isPrivate: false, anonymize: false
            ) { _ in } completion: { ok, _ in continuation.resume(returning: ok) }
        }
        XCTAssertTrue(created)
        let (id, percent) = try await addUsingFiles(Data(contentsOf: torrent), in: folder)
        XCTAssertEqual(percent, 100)
        func fileNames() -> [String] { bridge.files(forTorrentId: id, limit: .max).map { TorrentFileItem(snapshot: $0).name } }

        let clash = await bridge.rename(id, oldPath: "mine.txt", newName: "other.txt")
        XCTAssertNotNil(clash)

        try manager.setAttributes([.posixPermissions: 0o300], ofItemAtPath: folder.path)
        let unreadable = await bridge.rename(id, oldPath: "mine.txt", newName: "new.txt")
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        XCTAssertNotNil(unreadable)

        XCTAssertEqual(try String(contentsOf: mine, encoding: .utf8), "mine")
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "someone else's")
        XCTAssertEqual(fileNames(), ["mine.txt"])

        let renamed = await bridge.rename(id, oldPath: "mine.txt", newName: "new.txt")
        XCTAssertNil(renamed)
        XCTAssertEqual(fileNames(), ["new.txt"])
        XCTAssertEqual(try String(contentsOf: folder.appending(path: "new.txt"), encoding: .utf8), "mine")
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "someone else's")
    }

    // MARK: Files that were there before

    /// The info part of a torrent of one file, with pieces of 16 KB.
    private func info(name: String, contents: Data, isPrivate: Bool = false) -> Data {
        var info = Data("d6:lengthi\(contents.count)e4:name\(name.utf8.count):\(name)12:piece lengthi16384e6:pieces".utf8)
        let pieces = stride(from: 0, to: contents.count, by: 16_384).map {
            Data(Insecure.SHA1.hash(data: contents[$0..<min($0 + 16_384, contents.count)]))
        }
        info.append(Data("\(pieces.count * 20):".utf8) + pieces.joined())
        return info + Data((isPrivate ? "7:privatei1ee" : "e").utf8)
    }

    private func torrent(name: String, contents: Data, isPrivate: Bool = false) -> Data {
        Data("d4:info".utf8) + info(name: name, contents: contents, isPrivate: isPrivate) + Data("e".utf8)
    }

    private func add(_ torrent: Data, to folder: URL, paused: Bool = true) -> Int {
        bridge.addTorrentData(
            torrent, downloadDir: folder.path, paused: paused, priority: .normal,
            unwantedFileIndexes: nil, duplicateName: nil, error: nil
        )
    }

    /// Compares a transfer with the files in `folder`, and returns the share that matches.
    @MainActor
    private func check(_ id: Int, in folder: URL) async throws -> Int {
        let made = try XCTUnwrap(bridge.torrent(withId: id)).downloadDir
        return await result { self.bridge.checkExistingFiles(of: id, inFolder: folder.path, leaving: made) }
    }

    @MainActor
    private func overwrite(_ id: Int, in folder: URL) async throws -> Int {
        let made = try XCTUnwrap(bridge.torrent(withId: id)).downloadDir
        return await result { self.bridge.overwriteExistingFiles(of: id, inFolder: folder.path, leaving: made) }
    }

    /// What the bridge reports about existing files after `action`.
    @MainActor
    private func result(of action: () -> Void) async -> Int {
        let checked = expectation(description: "The existing files were checked")
        var percent = -1
        bridge.onExistingFilesChecked = { _, result in
            percent = result
            checked.fulfill()
        }
        action()
        await fulfillment(of: [checked], timeout: 20)
        bridge.onExistingFilesChecked = nil
        return percent
    }

    /// Adds a torrent whose file is already there, and uses that file if it matches.
    @MainActor
    private func addUsingFiles(_ torrent: Data, in folder: URL) async throws -> (id: Int, percent: Int) {
        let id = add(torrent, to: folder)
        XCTAssertGreaterThan(id, 0)
        return (id, try await check(id, in: folder))
    }

    private func sample(seed: Int) -> Data {
        Data((0..<40_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8 &+ seed) })
    }

    @MainActor
    func testExistingFilesAreOnlyUsedWhenAllOfThemMatch() async throws {
        let wanted = sample(seed: 0)
        var different = wanted
        different[39_999] ^= 0xFF
        let cases = [("same", wanted, true), ("different", different, false), ("longer", wanted + Data("more".utf8), false)]
        for (name, onDisk, matches) in cases {
            let folder = tempRoot.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "\(name).bin")
            try onDisk.write(to: file)

            let (id, percent) = try await addUsingFiles(torrent(name: "\(name).bin", contents: wanted), in: folder)
            XCTAssertEqual(percent == 100, matches, name)
            let made = folder.appending(path: "\(name) 2")
            let transfer = try XCTUnwrap(bridge.torrent(withId: id))
            XCTAssertEqual(transfer.downloadDir, matches ? folder.path : made.path)
            XCTAssertEqual(TorrentItem(snapshot: transfer).status, .stopped, name)
            XCTAssertEqual(TorrentItem(snapshot: transfer).isComplete, matches, name)
            XCTAssertEqual(try Data(contentsOf: file), onDisk, name)

            // Nobody has said that the file may be overwritten, so neither of these may reach it.
            bridge.verifyTorrent(id)
            bridge.startTorrentNow(id)
            try await waitUntil { self.bridge.torrent(withId: id).map { TorrentItem(snapshot: $0).status.isActive } == true }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0 != made.lastPathComponent }, ["\(name).bin"])
            XCTAssertEqual(try Data(contentsOf: file), onDisk, name)

            // A transfer that was running runs again after the app was ended, such as by an update.
            bridge.waitForQueuedWork()
            try reopenFromWhatIsOnDisk()
            let saved = savedStates()
            func runsAgain() -> Bool {
                bridge.allTorrents().map(TorrentItem.init(snapshot:)).contains { $0.name == "\(name).bin" && $0.status.isActive }
            }
            for _ in 0..<100 where !runsAgain() { try await Task.sleep(for: .milliseconds(100)) }
            let now = bridge.allTorrents().map { "\($0.name): \(TorrentItem(snapshot: $0).status) \($0.errorString)" }
            XCTAssertTrue(runsAgain(), "\(name) stays paused. Saved: \(saved). Now: \(now)")
            XCTAssertEqual(try Data(contentsOf: file), onDisk, name)
        }
    }

    /// Each resume file, and whether it says that the transfer is paused.
    private func savedStates() -> [String] {
        let folder = URL(fileURLWithPath: bridge.configDir).appending(path: "resume")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.map { file in
            let data = (try? Data(contentsOf: file)) ?? Data()
            let isPaused = data.range(of: Data("6:pausedi1e".utf8)) != nil
            return "\(file.lastPathComponent.suffix(15)) \(data.count) bytes, paused: \(isPaused)"
        }
    }

    @MainActor
    private func waitUntil(line: UInt = #line, _ isTrue: () -> Bool) async throws {
        for _ in 0..<100 where !isTrue() { try await Task.sleep(for: .milliseconds(100)) }
        // The summary in GitHub Actions shows only this text.
        XCTAssertTrue(isTrue(), "Waited in vain at line \(line)", line: line)
    }

    /// iOS can end the app at any moment, and the file has to have its name and contents then.
    @MainActor
    func testEndingTheAppDuringACheckLeavesTheFileAlone() async throws {
        let downloads = tempRoot.appending(path: "downloads", directoryHint: .isDirectory)
        let file = downloads.appending(path: "big.bin")
        let onDisk = Data(repeating: 7, count: 50_000_000)
        try onDisk.write(to: file)
        var wanted = onDisk
        wanted[0] = 8
        let id = add(torrent(name: "big.bin", contents: wanted), to: downloads)
        let made = downloads.appending(path: "big 2")
        bridge.checkExistingFiles(of: id, inFolder: downloads.path, leaving: made.path)
        try reopenFromWhatIsOnDisk()

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: downloads.path), ["big.bin"])
        XCTAssertEqual(try Data(contentsOf: file), onDisk)
        let transfer = try XCTUnwrap(bridge.allTorrents().first)
        XCTAssertEqual(transfer.downloadDir, made.path)

        // Nothing was compared since the app was ended, so nothing may be overwritten yet.
        let unasked = try await overwrite(transfer.torrentId, in: downloads)
        XCTAssertLessThan(unasked, 100)
        XCTAssertEqual(bridge.allTorrents().first?.downloadDir, made.path)
        XCTAssertEqual(try Data(contentsOf: file), onDisk)

        // Overwriting is the person's choice, and keeps the parts that match.
        let overwritten = try await overwrite(transfer.torrentId, in: downloads)
        XCTAssertEqual(overwritten, 100)
        try await waitUntil { (self.bridge.allTorrents().first?.haveValid ?? 0) > 49_000_000 }
        XCTAssertEqual(bridge.allTorrents().first?.downloadDir, downloads.path)
    }

    /// Two torrents can hold the same files. Removing one with its data would delete the other's.
    @MainActor
    func testOnlyOneTransferTakesOverExistingFiles() async throws {
        let downloads = tempRoot.appending(path: "downloads", directoryHint: .isDirectory)
        let file = downloads.appending(path: "a.bin")
        let onDisk = sample(seed: 0)
        try onDisk.write(to: file)
        let first = add(torrent(name: "a.bin", contents: onDisk), to: downloads)
        let second = add(torrent(name: "a.bin", contents: onDisk, isPrivate: true), to: downloads)
        let other = add(torrent(name: "a.bin", contents: sample(seed: 5)), to: downloads)

        let mismatch = try await check(other, in: downloads)
        XCTAssertTrue((0..<100).contains(mismatch))
        let taken = try await check(first, in: downloads)
        XCTAssertEqual(taken, 100)

        let same = try await check(second, in: downloads)
        XCTAssertEqual(same, -1)
        let overwritten = try await overwrite(other, in: downloads)
        XCTAssertEqual(overwritten, -1)
        XCTAssertEqual(bridge.torrent(withId: first)?.downloadDir, downloads.path)
        XCTAssertEqual(bridge.torrent(withId: second)?.downloadDir, downloads.appending(path: "a 3").path)
        XCTAssertEqual(bridge.torrent(withId: other)?.downloadDir, downloads.appending(path: "a 4").path)

        bridge.removeTorrent(second, deleteLocalData: true)
        bridge.removeTorrent(other, deleteLocalData: true)
        bridge.waitForQueuedWork()
        XCTAssertEqual(try Data(contentsOf: file), onDisk)
    }

    /// Remote Access can rename a transfer at any time. The result is then about files with another name.
    @MainActor
    func testARenameDuringTheComparisonStartsItAgain() async throws {
        let downloads = tempRoot.appending(path: "downloads", directoryHint: .isDirectory)
        let matching = Data(repeating: 7, count: 50_000_000), others = Data(repeating: 9, count: 50_000_000)
        try matching.write(to: downloads.appending(path: "big.bin"))
        let other = downloads.appending(path: "other.bin")
        try others.write(to: other)
        let id = add(torrent(name: "big.bin", contents: matching), to: downloads)
        let made = downloads.appending(path: "big 2").path

        let renamed = expectation(description: "The transfer was renamed")
        let percent = await result {
            self.bridge.checkExistingFiles(of: id, inFolder: downloads.path, leaving: made)
            self.bridge.renameTorrent(id, oldPath: "big.bin", newName: "other.bin") { success, _ in
                XCTAssertTrue(success)
                renamed.fulfill()
            }
        }
        await fulfillment(of: [renamed], timeout: 20)
        XCTAssertEqual(percent, 0)
        XCTAssertEqual(bridge.torrent(withId: id)?.downloadDir, made)

        // The person was asked about "other.bin", so a new name needs a new answer.
        let renamedBack = expectation(description: "The transfer was renamed again")
        bridge.renameTorrent(id, oldPath: "other.bin", newName: "third.bin") { _, _ in renamedBack.fulfill() }
        await fulfillment(of: [renamedBack], timeout: 20)
        let third = downloads.appending(path: "third.bin")
        try others.write(to: third)
        let unasked = try await overwrite(id, in: downloads)
        XCTAssertEqual(unasked, 0)
        XCTAssertEqual(bridge.torrent(withId: id)?.downloadDir, made)
        XCTAssertEqual(try Data(contentsOf: third), others)
        XCTAssertEqual(try Data(contentsOf: other), others)
    }

    private func magnetMarks() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: bridge.configDir + "/MagnetsWithoutDetails")) ?? []
    }

    /// A mark that stayed would send the transfer away from its own files at the next launch.
    @MainActor
    func testATransferKeepsItsFilesAfterItsMagnetLinkWasRemoved() async throws {
        let downloads = tempRoot.appending(path: "downloads", directoryHint: .isDirectory)
        let contents = sample(seed: 0)
        let hash = Insecure.SHA1.hash(data: info(name: "a.bin", contents: contents)).map { String(format: "%02x", $0) }.joined()
        let magnet = bridge.addMagnetLink(
            "magnet:?xt=urn:btih:\(hash)", downloadDir: downloads.path, paused: true, priority: .normal, duplicateName: nil, error: nil
        )
        XCTAssertEqual(magnetMarks(), [hash])
        bridge.removeTorrent(magnet, deleteLocalData: false)
        bridge.waitForQueuedWork()
        XCTAssertEqual(magnetMarks(), [])

        // Even if a mark is left, such as by an app that was ended, a transfer with details has none.
        try Data().write(to: URL(fileURLWithPath: bridge.configDir + "/MagnetsWithoutDetails/\(hash)"))
        let id = add(torrent(name: "a.bin", contents: contents), to: downloads)
        XCTAssertEqual(magnetMarks(), [])

        try contents.write(to: downloads.appending(path: "a.bin"))
        bridge.verifyTorrent(id)
        try await waitUntil { self.bridge.torrent(withId: id).map { TorrentItem(snapshot: $0).isComplete } == true }
        bridge.saveTransfers()
        try reopenFromWhatIsOnDisk()
        let transfer = try XCTUnwrap(bridge.allTorrents().first)
        XCTAssertEqual(transfer.downloadDir, downloads.path)
        XCTAssertTrue(TorrentItem(snapshot: transfer).isComplete)
    }

    /// Talks to the engine as a browser or another app does.
    @MainActor
    private final class RemoteAccess {
        private let url: URL
        private var session = ""

        init(url: URL) { self.url = url }

        func call(_ method: String, _ arguments: [String: Any], succeeds: Bool = true) async throws {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: ["method": method, "arguments": arguments])
            for _ in 0..<2 {
                request.setValue(session, forHTTPHeaderField: "X-Transmission-Session-Id")
                let (data, response) = try await URLSession.shared.data(for: request)
                let answer = try XCTUnwrap(response as? HTTPURLResponse)
                if answer.statusCode == 409 {
                    session = answer.value(forHTTPHeaderField: "X-Transmission-Session-Id") ?? ""
                    continue
                }
                let result = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                XCTAssertEqual(result?["result"] as? String == "success", succeeds, method)
                return
            }
            XCTFail("Remote Access refused \(method)")
        }
    }

    /// The add screen applies these, and Remote Access doesn't show it.
    @MainActor
    func testTransfersAddedRemotelyGetTheUsualSettings() async throws {
        let store = try realStore()
        store.editableSettings.rpcEnabled = true
        store.editableSettings.rpcPort = Int.random(in: 20_000...40_000)
        await store.waitForSettings()
        let copies = tempRoot.appending(path: "Copies", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        store.defaultCopyFolder = try CopyFolder(url: copies)
        store.removeWhenFinishedSeedingDefault = true

        let remote = RemoteAccess(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(store.settings.rpcPort)/transmission/rpc")))
        let added = torrent(name: "a.bin", contents: sample(seed: 0))
        try await remote.call("torrent-add", ["metainfo": added.base64EncodedString(), "paused": true])
        try await waitUntil { !store.torrents.isEmpty }
        let item = try XCTUnwrap(store.torrents.first)
        try await waitUntil { store.finishedCopies.folder(for: item.hashString) != nil }
        XCTAssertTrue(store.shouldRemoveWhenFinishedSeeding(for: item))
    }

    /// Remote Access asks nobody, and can check or start a transfer that waits for an answer in the app.
    @MainActor
    func testRemoteAccessCannotReachFilesThatWereThereBefore() async throws {
        let downloads = tempRoot.appending(path: "downloads", directoryHint: .isDirectory)
        let file = downloads.appending(path: "a.bin")
        let mine = Data("mine".utf8)
        try mine.write(to: file)
        let settings = bridge.sessionSettings()
        settings.rpcEnabled = true
        settings.rpcPort = UInt16.random(in: 20_000...40_000)
        bridge.applySessionSettings(settings)

        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(settings.rpcPort)/transmission/rpc"))
        let remote = RemoteAccess(url: url)

        let magnet = String(repeating: "ab", count: 20)
        try await remote.call("torrent-add", ["filename": "magnet:?xt=urn:btih:\(magnet)", "paused": true])
        XCTAssertEqual(magnetMarks(), [magnet])
        try await remote.call("torrent-remove", ["ids": [magnet]])
        XCTAssertEqual(magnetMarks(), [])
        try await waitUntil { self.bridge.allTorrents().isEmpty }

        let added = torrent(name: "a.bin", contents: sample(seed: 0))
        try await remote.call("torrent-add", ["metainfo": added.base64EncodedString(), "download-dir": downloads.path, "paused": false])
        let id = try XCTUnwrap(bridge.allTorrents().first).torrentId
        XCTAssertEqual(bridge.torrent(withId: id)?.downloadDir, downloads.appending(path: "a 2").path)

        let percent = try await check(id, in: downloads)
        XCTAssertLessThan(percent, 100)
        try await remote.call("torrent-verify", ["ids": [id]])
        try await remote.call("torrent-start-now", ["ids": [id]])
        try await waitUntil { self.bridge.torrent(withId: id).map { TorrentItem(snapshot: $0).status == .downloading } == true }
        XCTAssertEqual(try Data(contentsOf: file), mine)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + ".part"))

        // Renaming goes straight to the engine, which must not take over another file either.
        let taken = downloads.appending(path: "a 2/taken.bin")
        try FileManager.default.createDirectory(at: taken.deletingLastPathComponent(), withIntermediateDirectories: true)
        try mine.write(to: taken)
        try await remote.call("torrent-rename-path", ["ids": [id], "path": "a.bin", "name": "taken.bin"], succeeds: false)
        XCTAssertEqual(bridge.torrent(withId: id)?.name, "a.bin")
        XCTAssertEqual(try Data(contentsOf: taken), mine)
    }

    func testANameThatIsTakenGetsANewFolder() throws {
        let downloads = tempRoot.appending(path: "downloads", directoryHint: .isDirectory)
        let file = downloads.appending(path: "a.bin")
        try sample(seed: 0).write(to: file)
        func added(_ seed: Int, name: String = "a.bin") -> String? {
            bridge.torrent(withId: add(torrent(name: name, contents: sample(seed: seed)), to: downloads))?.downloadDir
        }
        // Another transfer has this name, but no file yet.
        XCTAssertEqual(added(9, name: "a 2"), downloads.path)
        XCTAssertEqual(added(0), downloads.appending(path: "a 3").path)
        XCTAssertEqual(added(1), downloads.appending(path: "a 4").path)
        XCTAssertEqual(try Data(contentsOf: file), sample(seed: 0))

        // Without the file, the name is free for one transfer, and no other may share that one's file.
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(added(2), downloads.path)
        XCTAssertEqual(bridge.use(ofName: "A.bin", inFolder: downloads.path), .transfer)
        XCTAssertEqual(added(3), downloads.appending(path: "a 5").path)

        // The app can be ended at any moment, and a transfer that came back in the other's folder would write there.
        let folders = bridge.allTorrents().map(\.downloadDir).sorted()
        XCTAssertEqual(folders.count, 5)
        try reopenFromWhatIsOnDisk()
        XCTAssertEqual(bridge.allTorrents().map(\.downloadDir).sorted(), folders)
    }

    /// The engine saves the details of a magnet link just before it says so. The app can be ended in between.
    @MainActor
    func testAMagnetLinkEndedAsItsDetailsArriveGetsANewFolder() async throws {
        let downloads = tempRoot.appending(path: "downloads", directoryHint: .isDirectory)
        let file = downloads.appending(path: "real.bin")
        let mine = Data("mine".utf8)
        try mine.write(to: file)
        let hash = Insecure.SHA1.hash(data: info(name: "real.bin", contents: sample(seed: 0))).map { String(format: "%02x", $0) }.joined()
        let id = bridge.addMagnetLink(
            "magnet:?xt=urn:btih:\(hash)", downloadDir: downloads.path, paused: false, priority: .normal, duplicateName: nil, error: nil
        )
        XCTAssertGreaterThan(id, 0)
        bridge.waitForQueuedWork()
        bridge.saveTransfers()

        let saved = try XCTUnwrap(folder(holding: "\(hash).magnet", in: URL(fileURLWithPath: bridge.configDir)))
        let configDir = bridge.configDir, downloadDir = bridge.defaultDownloadDir
        bridge.stop(withTimeout: 1)
        try torrent(name: "real.bin", contents: sample(seed: 0)).write(to: saved.appending(path: "\(hash).torrent"))
        try FileManager.default.removeItem(at: saved.appending(path: "\(hash).magnet"))
        bridge = TRSessionBridge(configDir: configDir, downloadDir: downloadDir)
        XCTAssertTrue(bridge.start())

        XCTAssertEqual(bridge.allTorrents().map(\.downloadDir), [downloads.appending(path: "real 2").path])
        try await waitUntil { self.bridge.allTorrents().first.map { TorrentItem(snapshot: $0).status == .downloading } == true }
        XCTAssertEqual(try Data(contentsOf: file), mine)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + ".part"))
    }

    /// A magnet link can name another file than the one it brings, so only its details tell what would be overwritten.
    @MainActor
    func testAMagnetLinkWhoseRealNameIsTakenGetsANewFolder() async throws {
        let downloads = tempRoot.appending(path: "downloads", directoryHint: .isDirectory)
        let file = downloads.appending(path: "real.bin")
        let mine = Data("mine".utf8)
        try mine.write(to: file)

        let info = info(name: "real.bin", contents: sample(seed: 0))
        let hash = Data(Insecure.SHA1.hash(data: info))
        let kept = expectation(description: "The magnet link went to a new folder")
        bridge.onKeptApart = { _, use in
            XCTAssertEqual(use, .files)
            kept.fulfill()
        }
        let link = "magnet:?xt=urn:btih:\(hash.map { String(format: "%02x", $0) }.joined())&dn=other.bin"
        let id = bridge.addMagnetLink(link, downloadDir: downloads.path, paused: false, priority: .normal, duplicateName: nil, error: nil)
        XCTAssertGreaterThan(id, 0)
        XCTAssertEqual(bridge.torrent(withId: id)?.downloadDir, downloads.path)

        // The app that hosts the tests has an engine of its own, which already uses the usual port.
        let port = bridge.randomizePeerPort()
        // The engine turns peers away until the transfer has started.
        let peers = Task {
            while !Task.isCancelled {
                let peer = MetadataPeer(info: info, hash: hash, port: port)
                peer.start()
                try? await Task.sleep(for: .seconds(3))
                peer.stop()
            }
        }
        defer { peers.cancel() }
        await fulfillment(of: [kept], timeout: 60)
        XCTAssertEqual(bridge.torrent(withId: id)?.downloadDir, downloads.appending(path: "real 2").path)
        XCTAssertEqual(try Data(contentsOf: file), mine)

        // Choosing the file after all compares it first, and it doesn't match.
        let percent = try await check(id, in: downloads)
        XCTAssertLessThan(percent, 100)
        XCTAssertEqual(bridge.torrent(withId: id)?.downloadDir, downloads.appending(path: "real 2").path)
        XCTAssertEqual(try Data(contentsOf: file), mine)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + ".part"))
    }

    func testMovesNeverReplaceFilesAndCanBeUndone() throws {
        let manager = FileManager.default
        let source = tempRoot.appending(path: "from", directoryHint: .isDirectory)
        let target = tempRoot.appending(path: "to", directoryHint: .isDirectory)
        for folder in [source, target] {
            try manager.createDirectory(at: folder.appending(path: "Album"), withIntermediateDirectories: true)
        }
        try Data("1".utf8).write(to: source.appending(path: "Album/1.flac"))
        let move = TransferMove(files: ["Album/1.flac", "Album/2.flac"], source: source, destination: target)
        XCTAssertEqual(move.takenName(), "Album")

        // The second, unfinished file moved before the move failed.
        try Data("2".utf8).write(to: target.appending(path: "Album/2.flac.part"))
        XCTAssertEqual(move.undo(madeFolders: []), [])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: source.appending(path: "Album").path).sorted(), ["1.flac", "2.flac.part"])

        // A file now has the name of the folder it came from, so the last one can't go back.
        try Data("2".utf8).write(to: target.appending(path: "Album/2.flac"))
        try manager.removeItem(at: source.appending(path: "Album"))
        try Data().write(to: source.appending(path: "Album"))
        XCTAssertEqual(move.undo(madeFolders: []), ["Album/2.flac"])
        XCTAssertTrue(manager.fileExists(atPath: target.appending(path: "Album/2.flac").path))
        let message = try XCTUnwrap(MoveError.partlyMoved(files: ["Album/2.flac"], folder: "New").errorDescription)
        XCTAssertTrue(message.contains("Album/2.flac") && message.contains("Downloads › New"), message)
    }

    func testASearchSaysOnlyWhatIsKnown() {
        func tracker(answered: Bool?, peers: Int = 0) -> TorrentTrackerItem {
            TorrentTrackerItem(
                id: 1, tier: 0, announceURL: "", hostAndPort: "", siteName: "", lastAnnounceResult: "", announceState: 1,
                hasAnnounced: answered != nil, lastAnnounceSucceeded: answered == true, seederCount: -1, leecherCount: -1,
                downloadCount: -1, lastAnnouncePeerCount: peers
            )
        }
        func result(isOnline: Bool = true, known: Int = 0, _ trackers: [TorrentTrackerItem]) -> SearchResult? {
            SearchResult(isOnline: isOnline, peersKnown: known, trackers: trackers)
        }
        XCTAssertEqual(result([tracker(answered: true)]), .noPeersFound)
        XCTAssertEqual(result([tracker(answered: false)]), .trackersUnreachable)
        XCTAssertEqual(result(known: 14, [tracker(answered: true)]), .tryingPeers)
        XCTAssertEqual(result(isOnline: false, [tracker(answered: true)]), .offline)
        XCTAssertNil(result([]))
        XCTAssertNil(result([tracker(answered: true), tracker(answered: nil)]))
        XCTAssertNil(result([tracker(answered: true), tracker(answered: false)]))
        XCTAssertNil(result([tracker(answered: true, peers: 3)]))
    }

    func testRenamingKeepsTheEndingOfAFile() {
        func item(_ path: String, isFolder: Bool = false) -> RenameRequest {
            RenameRequest(transferID: 1, path: path, isFolder: isFolder)
        }
        XCTAssertEqual(item("Album/1.flac").editableName, "1")
        XCTAssertEqual(item("linux.iso").newName(from: "debian"), "debian.iso")
        XCTAssertEqual(item("linux.iso").newName(from: "debian.ISO"), "debian.ISO")
        XCTAssertEqual(item("Album v1.flac", isFolder: true).newName(from: "Album"), "Album")
        XCTAssertNil(item("linux.iso").newName(from: "../x"))
    }

    func testPrivateLogLeavesOutNamesFilesAndAddresses() {
        let time = Date(timeIntervalSince1970: 0)
        let entries = [
            LogEntryItem(level: .info, timestamp: time, name: "My Album", message: "Couldn't move '/var/mobile/My Album/1.flac' to '/var/x y'"),
            LogEntryItem(level: .info, timestamp: time, name: "announcer.cc:12", message: "https://t.example.org:443/abc?passkey=1 at 22:15:03"),
            LogEntryItem(level: .info, timestamp: time, name: "", message: "Peers 203.0.113.9:51413 and [2001:db8::1]:6881, tracker.example.org:1337 for My Album"),
            // A transfer that has left the list since.
            LogEntryItem(level: .info, timestamp: time, name: "Holiday", message: "Paused")
        ]
        let text = LogText.redacted(entries, transferNames: ["My Album"])
        for secret in ["My Album", "flac", "example", "passkey", "203.0", "db8", "x y", "Holiday"] {
            XCTAssertFalse(text.contains(secret), "\(secret) in \(text)")
        }
        XCTAssertTrue(text.contains("announcer.cc:12"))
        XCTAssertTrue(text.contains("22:15:03"))
        XCTAssertTrue(text.contains("1970-01-01T00:00:00Z"))
    }

    @MainActor
    func testFailedCopiesAreKeptAndTriedAgain() async throws {
        let suite = "copies-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = tempRoot.appending(path: "song.flac")
        let target = tempRoot.appending(path: "Picked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

        // The source does not exist yet, so the first copy fails.
        var copies = FinishedCopies(defaults: defaults)
        copies.setFolder(try CopyFolder(url: target), for: "a")
        await copies.copy([(source, "song.flac")], of: "Song", hash: "a", size: 4)?.value
        XCTAssertEqual(copies.unseenFailure?.id, "a")
        XCTAssertFalse(copies.isWaiting("a"), "A failed copy must not be tried again every second")

        // After a restart it is still reported and tried again.
        copies = FinishedCopies(defaults: defaults)
        XCTAssertEqual(copies.unseenFailure?.id, "a")
        try Data("song".utf8).write(to: source)
        await copies.copy([(source, "song.flac")], of: "Song", hash: "a", size: 4)?.value
        XCTAssertNil(copies.unseenFailure)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), ["song.flac"])

        copies = FinishedCopies(defaults: defaults)
        XCTAssertFalse(copies.isWaiting("a"), "A finished copy must not be made twice")
    }

    /// A store with an engine and settings of its own.
    @MainActor
    private func realStore(_ suite: String = "store-\(UUID().uuidString)") throws -> TransmissionStore {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let folder = tempRoot.appending(path: suite, directoryHint: .isDirectory)
        for name in ["Transmission", "Downloads"] {
            try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        let store = TransmissionStore(demoMode: false, testFolder: folder, defaults: defaults)
        addTeardownBlock { @MainActor in
            store.shutdownEngine()
            defaults.removePersistentDomain(forName: suite)
        }
        store.editableSettings.portForwardingEnabled = false
        return store
    }

    /// Adds a transfer without the options sheet and returns its hash.
    @MainActor
    private func add(_ name: String, _ contents: Data, to store: TransmissionStore, starts: Bool, copyTo folder: URL? = nil, byHand: Bool = false) throws -> String {
        let pending = try PendingTorrentAdd(torrent: torrent(name: name, contents: contents), sourceFileURL: nil)
        XCTAssertTrue(store.confirmAdd(
            pending, unwantedFileIndexes: [], groupID: nil, priority: .normal, startImmediately: starts,
            copyFolder: try folder.map { try CopyFolder(url: $0) }, trashSourceFile: false, byHand: byHand
        ))
        return pending.hashString
    }

    /// A player must never get a piece that is missing or wrong.
    @MainActor
    func testOnlyCheckedPiecesOfAFileAreReady() async throws {
        let contents = sample(seed: 5)
        var onDisk = contents
        onDisk[20_000] ^= 0xFF
        let downloads = tempRoot.appending(path: "downloads", directoryHint: .isDirectory)
        // A file that is there first would be left alone.
        let id = add(torrent(name: "film.mp4", contents: contents), to: downloads)
        try onDisk.write(to: downloads.appending(path: "film.mp4"))
        bridge.verifyTorrent(id)
        func ready(_ offset: UInt64, _ limit: UInt64 = 100_000, file: UInt = 0, of id: Int) async -> Int64 {
            await withCheckedContinuation { continuation in
                bridge.readyBytes(forTorrentId: id, fileIndex: file, offset: offset, limit: limit, asksFirst: true) {
                    continuation.resume(returning: $0)
                }
            }
        }
        // Pieces have 16,384 bytes, and the second one is wrong.
        for _ in 0..<100 where await ready(0, of: id) == 0 { try await Task.sleep(for: .milliseconds(100)) }
        let start = await ready(0, of: id)
        XCTAssertEqual(start, 16_384)
        let middle = await ready(16_000, 100, of: id)
        XCTAssertEqual(middle, 100)
        let wrong = await ready(17_000, of: id)
        XCTAssertEqual(wrong, 0)
        let end = await ready(32_768, of: id)
        XCTAssertEqual(end, 7_232)
        let past = await ready(40_000, of: id)
        XCTAssertEqual(past, 0)
        let noFile = await ready(0, file: 1, of: id)
        XCTAssertEqual(noFile, -1)
        let noTransfer = await ready(0, of: id + 100)
        XCTAssertEqual(noTransfer, -1)
    }

    @MainActor
    func testPauseAllAndStartAllReachEveryTransfer() async throws {
        let store = try realStore()
        for seed in 1...3 { _ = try add("\(seed).bin", sample(seed: seed), to: store, starts: false) }
        store.refreshSnapshot()
        XCTAssertEqual(store.torrents.count, 3)
        store.startAll()
        try await waitUntil { store.refreshSnapshot(); return store.torrents.allSatisfy { $0.status.isActive } }
        store.pauseAll()
        try await waitUntil { store.refreshSnapshot(); return store.torrents.allSatisfy { $0.status == .stopped } }
    }

    @MainActor
    func testARuleOnlyResumesWhatItPaused() async throws {
        let store = try realStore()
        store.usageRules[.cellular] = .pause
        let running = try add("running.bin", sample(seed: 1), to: store, starts: true)
        let paused = try add("paused.bin", sample(seed: 2), to: store, starts: false)
        func isActive(_ hash: String) -> Bool {
            store.refreshSnapshot()
            return store.torrents.first { $0.hashString == hash }?.status.isActive ?? false
        }
        store.connectionChanged(isOnline: true, conditions: [])
        try await waitUntil { isActive(running) }

        store.connectionChanged(isOnline: true, conditions: [.cellular])
        try await waitUntil { !isActive(running) }
        XCTAssertEqual(store.torrents.first { $0.hashString == running }?.heldBy, .cellular)
        XCTAssertNil(store.torrents.first { $0.hashString == paused }?.heldBy)

        store.connectionChanged(isOnline: true, conditions: [])
        try await waitUntil { isActive(running) }
        XCTAssertFalse(isActive(paused), "Someone paused this one")
    }

    /// At launch the app doesn't know the connection for a moment.
    @MainActor
    func testLowPowerModePausesBeforeTheConnectionIsKnown() async throws {
        let store = try realStore()
        store.usageRules[.lowPowerMode] = .pause
        let hash = try add("a.bin", sample(seed: 1), to: store, starts: true)
        func item() -> TorrentItem? {
            store.refreshSnapshot()
            return store.torrents.first { $0.hashString == hash }
        }
        try await waitUntil { item()?.status.isActive == true }
        store.testLowPowerMode = true
        try await waitUntil { item()?.status == .stopped }
        XCTAssertEqual(item()?.heldBy, .lowPowerMode)

        store.testLowPowerMode = false
        XCTAssertEqual(item()?.status, .stopped, "The connection could be cellular")
        store.connectionChanged(isOnline: true, conditions: [])
        try await waitUntil { item()?.status.isActive == true }
    }

    @MainActor
    func testATransferStartedByHandIgnoresTheRuleThatPausesTheOthers() async throws {
        let store = try realStore()
        store.usageRules[.cellular] = .pause
        store.connectionChanged(isOnline: true, conditions: [.cellular])
        let automatic = try add("automatic.bin", sample(seed: 1), to: store, starts: true)
        let chosen = try add("chosen.bin", sample(seed: 2), to: store, starts: true, byHand: true)
        func status(_ hash: String) -> TorrentStatusKind? {
            store.refreshSnapshot()
            return store.torrents.first { $0.hashString == hash }?.status
        }
        try await waitUntil { status(automatic) == .stopped && status(chosen)?.isActive == true }
    }

    /// A tap on Resume must not get around this rule, unlike the others.
    @MainActor
    func testNothingRunsWithoutTheVPN() async throws {
        let store = try realStore()
        store.usageRules.requiresVPN = true
        let hash = try add("a.bin", sample(seed: 1), to: store, starts: true, byHand: true)
        let paused = try add("b.bin", sample(seed: 2), to: store, starts: false)
        func item(_ hash: String) -> TorrentItem? { store.torrents.first { $0.hashString == hash } }
        XCTAssertEqual(item(hash)?.status, .stopped, "Nobody knows yet whether there is a VPN")

        store.connectionChanged(isOnline: true, conditions: [])
        try await waitUntil { store.refreshSnapshot(); return item(hash)?.status.isActive == true }
        store.connectionChanged(isOnline: true, conditions: [.noVPN])
        try await waitUntil { store.refreshSnapshot(); return item(hash)?.status == .stopped }
        store.startTorrent(try XCTUnwrap(item(hash)?.id))
        store.startTorrentNow(try XCTUnwrap(item(hash)?.id))
        XCTAssertEqual(item(hash)?.status, .stopped)
        XCTAssertEqual(item(hash)?.heldBy, .noVPN)

        store.connectionChanged(isOnline: true, conditions: [])
        try await waitUntil { store.refreshSnapshot(); return item(hash)?.status.isActive == true }
        XCTAssertEqual(item(paused)?.status, .stopped)
    }

    @MainActor
    func testLabelsFilterTheListAndTCPCanGoFirst() async throws {
        let store = try realStore()
        let hash = try add("a.bin", sample(seed: 1), to: store, starts: false)
        _ = try add("b.bin", sample(seed: 2), to: store, starts: false)
        func item() throws -> TorrentItem { try XCTUnwrap(store.torrents.first { $0.hashString == hash }) }
        store.refreshSnapshot()
        store.addLabels(" Linux, \"Quoted\" é ,,Linux", to: try item())
        try await waitUntil { store.refreshSnapshot(); return store.labels.count == 2 }
        XCTAssertEqual(try item().labels, ["Linux", "\"Quoted\" é"])
        XCTAssertEqual(Set(store.labels), ["Linux", "\"Quoted\" é"])
        store.selectedLabelFilter = "Linux"
        XCTAssertEqual(store.filteredTorrents.map(\.hashString), [hash])
        store.setLabels([], for: try item())
        try await waitUntil { store.refreshSnapshot(); return store.labels.isEmpty }
        XCTAssertNil(store.selectedLabelFilter)
        XCTAssertEqual(store.filteredTorrents.count, 2)

        XCTAssertEqual(store.engineSettings?.prefersTCP, false)
        store.editableSettings.prefersTCP = true
        try await waitUntil { store.engineSettings?.prefersTCP == true }
        XCTAssertEqual(store.engineSettings?.utpEnabled, true)
        store.editableSettings.utpEnabled = false
        try await waitUntil { store.engineSettings?.utpEnabled == false }
        XCTAssertEqual(store.engineSettings?.prefersTCP, false)
    }

    @MainActor
    func testATransfersFilesAreNotLeftoversButThoseOfARemovedOneAre() async throws {
        let store = try realStore()
        let hash = try add("a.bin", sample(seed: 1), to: store, starts: false)
        let folder = store.defaultDownloadDirectoryURL
        for name in ["a.bin", "b.bin"] { try sample(seed: 1).write(to: folder.appending(path: name)) }
        store.refreshSnapshot()
        var report = await store.storageReport()
        XCTAssertEqual(report.leftovers.map(\.path), ["b.bin"])
        store.removeTorrent(try XCTUnwrap(store.torrents.first { $0.hashString == hash }?.id), deleteLocalData: false)
        try await waitUntil { store.refreshSnapshot(); return store.torrents.isEmpty }
        report = await store.storageReport()
        XCTAssertEqual(Set(report.leftovers.map(\.path)), ["a.bin", "b.bin"])
        let remaining = await store.deleteLeftovers(report.leftovers)
        XCTAssertEqual(remaining, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }, [])
    }

    /// A copy may be all that is left of a transfer that was removed with its files.
    @MainActor
    func testCopiesInDownloadsAreNeverLeftovers() async throws {
        let store = try realStore()
        let done = store.defaultDownloadDirectoryURL.appending(path: "Done", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: done, withIntermediateDirectories: true)
        for folder in [done, store.defaultDownloadDirectoryURL] { try sample(seed: 1).write(to: folder.appending(path: "a.bin")) }
        store.defaultCopyFolder = try CopyFolder(url: done)
        var report = await store.storageReport()
        XCTAssertEqual(report.leftovers.map(\.path), ["a.bin"])
        store.defaultCopyFolder = nil
        report = await store.storageReport()
        XCTAssertEqual(report.leftovers.map(\.path), ["a.bin"], "It was a folder for copies once")
    }

    @MainActor
    func testRenamedEarlierCopyFolderInDownloadsIsNotLeftover() async throws {
        let store = try realStore()
        let done = store.defaultDownloadDirectoryURL.appending(path: "Done", directoryHint: .isDirectory)
        let renamed = store.defaultDownloadDirectoryURL.appending(path: "Renamed Done", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: done, withIntermediateDirectories: true)
        for folder in [done, store.defaultDownloadDirectoryURL] { try sample(seed: 1).write(to: folder.appending(path: "a.bin")) }

        store.defaultCopyFolder = try CopyFolder(url: done)
        store.defaultCopyFolder = nil
        try FileManager.default.moveItem(at: done, to: renamed)

        let report = await store.storageReport()
        XCTAssertEqual(report.leftovers.map(\.path), ["a.bin"])
    }

    /// Build 10 saved only the paths of earlier copy folders.
    @MainActor
    func testCopyFolderKnownOnlyByPathIsNotLeftoverOnceRenamed() async throws {
        let suite = "store-\(UUID().uuidString)"
        try XCTUnwrap(UserDefaults(suiteName: suite)).set(["Done"], forKey: "tr.ios.copyFoldersInDownloads")
        let downloads = tempRoot.appending(path: "\(suite)/Downloads", directoryHint: .isDirectory)
        try addFolder("Done", in: downloads)
        let store = try realStore(suite)
        var report = await store.storageReport()
        XCTAssertEqual(report.leftovers, [])

        try FileManager.default.moveItem(at: downloads.appending(path: "Done"), to: downloads.appending(path: "Renamed"))
        try addFolder("Other", in: downloads)
        report = await store.storageReport()
        XCTAssertEqual(report.leftovers.map(\.path), ["Other"])
    }

    /// Nobody can tell which folder it is now, so none that is there is listed.
    @MainActor
    func testCopyFolderRenamedBeforeTheUpdateIsNotLeftover() async throws {
        let suite = "store-\(UUID().uuidString)"
        try XCTUnwrap(UserDefaults(suiteName: suite)).set(["Done"], forKey: "tr.ios.copyFoldersInDownloads")
        let downloads = tempRoot.appending(path: "\(suite)/Downloads", directoryHint: .isDirectory)
        try addFolder("Renamed", in: downloads)
        try sample(seed: 1).write(to: downloads.appending(path: "a.bin"))
        let store = try realStore(suite)
        var report = await store.storageReport()
        XCTAssertEqual(report.leftovers.map(\.path), ["a.bin"])

        try FileManager.default.moveItem(at: downloads.appending(path: "Renamed"), to: downloads.appending(path: "Renamed Again"))
        try addFolder("Later", in: downloads)
        report = await store.storageReport()
        XCTAssertEqual(Set(report.leftovers.map(\.path)), ["a.bin", "Later"])
    }

    private func addFolder(_ name: String, in downloads: URL) throws {
        let folder = downloads.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try sample(seed: 1).write(to: folder.appending(path: "a.bin"))
    }

    @MainActor
    func testExistingFilesAreUsedOnceTheVPNIsBack() async throws {
        let store = try realStore()
        store.usageRules.requiresVPN = true
        store.connectionChanged(isOnline: true, conditions: [.noVPN])
        var hashes: [String] = []
        for (name, matches) in [("same.bin", true), ("other.bin", false)] {
            try sample(seed: matches ? 1 : 2).write(to: store.defaultDownloadDirectoryURL.appending(path: name))
            let pending = try PendingTorrentAdd(torrent: torrent(name: name, contents: sample(seed: 1)), sourceFileURL: nil)
            XCTAssertTrue(store.confirmAdd(
                pending, unwantedFileIndexes: [], groupID: nil, priority: .normal, startImmediately: true,
                copyFolder: nil, trashSourceFile: false, usesExistingFiles: true
            ))
            hashes.append(pending.hashString)
        }
        func item(_ index: Int) -> TorrentItem? {
            store.refreshSnapshot()
            return store.torrents.first { $0.hashString == hashes[index] }
        }
        try await waitUntil { item(0)?.isComplete == true && item(0)?.heldBy == .noVPN && !store.existingFilesQuestions.isEmpty }
        XCTAssertEqual(item(0)?.status, .stopped)

        store.connectionChanged(isOnline: true, conditions: [])
        try await waitUntil { item(0)?.status == .seeding }
        XCTAssertEqual(item(1)?.status, .stopped, "Its question has no answer yet")
        XCTAssertEqual(store.existingFilesQuestions.map(\.hash), [hashes[1]])
    }

    /// The engine starts a transfer by itself after its check.
    @MainActor
    func testACheckThatEndsWithoutTheVPNStartsNothing() async throws {
        // The engine pauses a check whenever a new second begins, so one that runs then lasts long enough to be seen.
        let suite = "store-\(UUID().uuidString)"
        let configuration = tempRoot.appending(path: "\(suite)/Transmission", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: configuration, withIntermediateDirectories: true)
        try Data(#"{"sleep_per_seconds_during_verify": 1500}"#.utf8).write(to: configuration.appending(path: "settings.json"))
        let store = try realStore(suite)
        store.usageRules.requiresVPN = true
        store.connectionChanged(isOnline: true, conditions: [])
        let contents = Data(repeating: 7, count: 200_000_000)
        try contents.write(to: store.defaultDownloadDirectoryURL.appending(path: "big.bin"))
        let pending = try PendingTorrentAdd(torrent: torrent(name: "big.bin", contents: contents), sourceFileURL: nil)
        XCTAssertTrue(store.confirmAdd(
            pending, unwantedFileIndexes: [], groupID: nil, priority: .normal, startImmediately: true,
            copyFolder: nil, trashSourceFile: false, usesExistingFiles: true
        ))
        func item() -> TorrentItem? {
            store.refreshSnapshot()
            return store.torrents.first { $0.hashString == pending.hashString }
        }
        try await waitUntil { item()?.status == .seeding }
        for attempt in 0..<10 where item()?.status != .checking {
            try await waitUntil { item()?.status == .seeding }
            let now = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
            try await Task.sleep(for: .seconds(now.rounded(.up) - now + 0.98 - 0.03 * Double(attempt)))
            store.verifyTorrent(try XCTUnwrap(item()?.id))
            for _ in 0..<50 where item()?.status != .checking { try await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertEqual(item()?.status, .checking)
        store.connectionChanged(isOnline: true, conditions: [.noVPN])
        XCTAssertEqual(store.torrents.first?.heldBy, .noVPN, "It is held before the check ends")
        // The app stops what runs at its next look, so the look that would find it running must not be thrown away.
        var stoppedLooks = 0
        for _ in 0..<1_500 where stoppedLooks < 20 {
            let status = try XCTUnwrap(item()?.status)
            XCTAssertFalse(status.isTransferring, "It started without the VPN")
            stoppedLooks = status == .stopped ? stoppedLooks + 1 : 0
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(stoppedLooks, 20)
        XCTAssertEqual(item()?.heldBy, .noVPN)
        XCTAssertEqual(item()?.isComplete, true, "The check was finished")

        store.connectionChanged(isOnline: true, conditions: [])
        try await waitUntil { item()?.status == .seeding }
    }

    @MainActor
    func testDownloadsStillWaitForSpaceAfterARestart() async throws {
        let suite = "store-\(UUID().uuidString)"
        let before = try realStore(suite)
        before.connectionChanged(isOnline: true, conditions: [])
        before.minimumFreeSpace = 1_000_000_000
        before.testFreeSpace = 5_000_000_000
        let hash = try add("a.bin", sample(seed: 1), to: before, starts: true)
        func status(in store: TransmissionStore) -> TorrentStatusKind? {
            store.refreshSnapshot()
            return store.torrents.first { $0.hashString == hash }?.status
        }
        try await waitUntil { status(in: before) == .downloading }
        before.testFreeSpace = 500_000_000
        try await waitUntil { status(in: before) == .stopped }
        before.shutdownEngine()

        let store = try realStore(suite)
        XCTAssertEqual(store.torrents.first?.status, .stopped)
        XCTAssertEqual(store.torrents.first?.heldBy, .lowSpace)
        store.connectionChanged(isOnline: true, conditions: [])
        store.testFreeSpace = 1_100_000_000
        XCTAssertEqual(status(in: store), .stopped, "Some room beyond the limit is needed")

        store.testFreeSpace = 5_000_000_000
        try await waitUntil { status(in: store) == .downloading }
    }

    /// The engine starts saved transfers while it loads them, before the app knows the connection.
    @MainActor
    func testARestartWithoutTheVPNStartsNothing() async throws {
        let suite = "store-\(UUID().uuidString)"
        let before = try realStore(suite)
        let running = try add("a.bin", sample(seed: 1), to: before, starts: true)
        let paused = try add("b.bin", sample(seed: 2), to: before, starts: false)
        try await waitUntil { before.refreshSnapshot(); return before.torrents.first { $0.hashString == running }?.status.isActive == true }
        before.shutdownEngine()

        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        var rules = UsageRules()
        rules.requiresVPN = true
        defaults.set(try JSONEncoder().encode(rules), forKey: "tr.ios.usageRules")
        let store = try realStore(suite)
        func item(_ hash: String) -> TorrentItem? { store.torrents.first { $0.hashString == hash } }
        XCTAssertEqual(item(running)?.status, .stopped)
        XCTAssertEqual(item(running)?.heldBy, .noVPN)
        XCTAssertNil(item(paused)?.heldBy)

        store.connectionChanged(isOnline: true, conditions: [])
        try await waitUntil { store.refreshSnapshot(); return item(running)?.status.isActive == true }
        XCTAssertEqual(item(paused)?.status, .stopped)
    }

    @MainActor
    func testDownloadsPauseBeforeTheDeviceIsFull() async throws {
        let store = try realStore()
        store.connectionChanged(isOnline: true, conditions: [])
        store.minimumFreeSpace = 1_000_000_000
        store.testFreeSpace = 5_000_000_000
        let hash = try add("a.bin", sample(seed: 1), to: store, starts: true)
        func item() -> TorrentItem? {
            store.refreshSnapshot()
            return store.torrents.first { $0.hashString == hash }
        }
        try await waitUntil { item()?.status == .downloading }
        store.testFreeSpace = 500_000_000
        try await waitUntil { item()?.status == .stopped }
        XCTAssertEqual(item()?.heldBy, .lowSpace)
        store.testFreeSpace = 5_000_000_000
        try await waitUntil { item()?.status == .downloading }
    }

    @MainActor
    func testAFocusPausesAllButHighPriority() async throws {
        let store = try realStore()
        store.connectionChanged(isOnline: true, conditions: [])
        let normal = try add("a.bin", sample(seed: 1), to: store, starts: true)
        let high = try add("b.bin", sample(seed: 2), to: store, starts: true)
        func status(_ hash: String) -> TorrentStatusKind? {
            store.refreshSnapshot()
            return store.torrents.first { $0.hashString == hash }?.status
        }
        try await waitUntil { status(normal)?.isActive == true && status(high)?.isActive == true }
        store.setPriority(.high, for: try XCTUnwrap(store.torrents.first { $0.hashString == high }?.id))
        store.focusRule = FocusRule(action: .pause, keepsHighPriority: true)
        try await waitUntil { status(normal) == .stopped }
        XCTAssertEqual(status(high)?.isActive, true)
        store.focusRule = nil
        try await waitUntil { status(normal)?.isActive == true }
    }

    /// Settings reach the engine a moment later, and the last value has to win.
    @MainActor
    func testTheLastOfSeveralQuickSettingsWins() async throws {
        let store = try realStore()
        for limit in 101...120 { store.editableSettings.altSpeedDownKBps = limit }
        XCTAssertEqual(store.settings.altSpeedDownKBps, 120)
        await store.waitForSettings()
        XCTAssertEqual(store.settings.altSpeedDownKBps, 120)
        XCTAssertEqual(store.engineSettings?.altSpeedDownKBps, 120)
    }

    /// Removing a transfer gives up a copy that isn't finished.
    @MainActor
    func testATransferIsOnlyRemovedOnceItIsCopied() async throws {
        let store = try realStore()
        let contents = sample(seed: 1)
        let target = tempRoot.appending(path: "Copies", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        store.removeWhenFinishedSeedingDefault = true
        let hash = try add("song.bin", contents, to: store, starts: false, copyTo: target)
        let id = try XCTUnwrap(store.addedTorrentID)
        try contents.write(to: store.defaultDownloadDirectoryURL.appending(path: "song.bin"))
        store.verifyTorrent(id)
        try await waitUntil { store.refreshSnapshot(); return store.torrents.first?.isComplete ?? false }
        store.startTorrent(id)
        try await waitUntil { store.refreshSnapshot(); return store.torrents.first?.status == .seeding }
        // Starting a transfer that is past its ratio turns the ratio off, so the limit comes later.
        store.editableSettings.ratioLimited = true
        store.editableSettings.ratioLimit = 0
        try await waitUntil { store.refreshSnapshot(); return store.torrents.isEmpty }
        XCTAssertNil(store.finishedCopies.folder(for: hash))
        XCTAssertEqual(try Data(contentsOf: target.appending(path: "song.bin")), contents)
    }

    @MainActor
    func testADownloadThatSkippedTheSheetWarnsOnceWhenItDoesNotFit() throws {
        let store = try realStore()
        store.showAddOptionsSheet = false
        store.editableSettings.startAddedTorrents = false
        // Leaves half a file of room.
        store.testFreeSpace = 20_000

        store.offer(try PendingTorrentAdd(torrent: torrent(name: "small.bin", contents: sample(seed: 1).prefix(16_384))))
        XCTAssertNil(store.activeAlertMessage)
        store.offer(try PendingTorrentAdd(torrent: torrent(name: "large.bin", contents: sample(seed: 2))))
        XCTAssertTrue(store.activeAlertMessage?.contains("large.bin") ?? false)
        store.activeAlertMessage = nil
        store.refreshSnapshot()
        XCTAssertNil(store.activeAlertMessage)

        // The options sheet has already said so.
        _ = try add("chosen.bin", sample(seed: 3), to: store, starts: false)
        store.refreshSnapshot()
        XCTAssertNil(store.activeAlertMessage)
    }

    @MainActor
    func testACopyIsRememberedAndOnlyCountsWhileItIsComplete() async throws {
        let suite = "copies-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = tempRoot.appending(path: "01.flac")
        try Data("song".utf8).write(to: source)
        let target = tempRoot.appending(path: "Picked", directoryHint: .isDirectory)
        // The name is taken, so the copy gets another one.
        try FileManager.default.createDirectory(at: target.appending(path: "Album"), withIntermediateDirectories: true)

        var stopped = 0
        var copies = FinishedCopies(defaults: defaults)
        copies.setFolder(try CopyFolder(url: target), stopsSeeding: true, for: "a")
        copies.setFolder(try CopyFolder(url: target), for: "b")
        await copies.copy([(source, "Album/01.flac")], of: "Album", hash: "a", size: 4) { stopped += 1 }?.value
        XCTAssertEqual(stopped, 1)
        await copies.copy([(source, "Album/01.flac")], of: "Album", hash: "b", size: 4) { stopped += 1 }?.value
        XCTAssertEqual(stopped, 1, "Seeding goes on unless stopping was chosen")

        copies = FinishedCopies(defaults: defaults)
        let copy = try XCTUnwrap(copies.finishedCopy(of: "a"))
        let holdsAll = await copy.holds([("Album/01.flac", 4)], apartFrom: tempRoot)
        XCTAssertTrue(holdsAll)
        let holdsMore = await copy.holds([("Album/01.flac", 4), ("Album/02.flac", 4)], apartFrom: tempRoot)
        XCTAssertFalse(holdsMore)
        try FileManager.default.removeItem(at: target.appending(path: "Album 2/01.flac"))
        let holdsDeleted = await copy.holds([("Album/01.flac", 4)], apartFrom: tempRoot)
        XCTAssertFalse(holdsDeleted, "Deleting the original would lose the only copy")

        // The copy was deleted, and then the transfer itself was moved there.
        let moved = tempRoot.appending(path: "Moved", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: moved.appending(path: "Album"), withIntermediateDirectories: true)
        try Data("song".utf8).write(to: moved.appending(path: "Album/01.flac"))
        let itself = FinishedCopies.Copy(folder: try CopyFolder(url: moved), name: "Album", transferSize: 4)
        let holdsApart = await itself.holds([("Album/01.flac", 4)], apartFrom: tempRoot)
        XCTAssertTrue(holdsApart)
        let holdsItself = await itself.holds([("Album/01.flac", 4)], apartFrom: moved)
        XCTAssertFalse(holdsItself, "The transfer's own file is not a copy")

        copies.forget("a")
        XCTAssertNil(FinishedCopies(defaults: defaults).finishedCopy(of: "a"))
    }

    @MainActor
    func testCopyWithMissingFilesIsReportedAndKept() throws {
        let suite = "copies-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let copies = FinishedCopies(defaults: defaults)
        copies.setFolder(try CopyFolder(url: tempRoot), for: "a")

        XCTAssertNil(copies.copy(nil, of: "Song", hash: "a", size: 4))
        let failure = try XCTUnwrap(copies.unseenFailure)
        copies.markSeen(failure)
        XCTAssertNil(copies.unseenFailure)
        copies.retryFailedCopies()
        XCTAssertTrue(copies.isWaiting("a"))
    }

    @MainActor
    func testChoosingNoFolderClearsAnEarlierChoice() throws {
        let suite = "copies-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let copies = FinishedCopies(defaults: defaults)
        copies.setFolder(try CopyFolder(url: tempRoot), for: "a")
        copies.setFolder(nil, for: "a")
        XCTAssertFalse(copies.isWaiting("a"))
        XCTAssertFalse(FinishedCopies(defaults: defaults).isWaiting("a"))
    }

    func testCopiesOfFinishedFilesNeverReplaceAnything() async throws {
        let source = tempRoot.appending(path: "Album/Disc 1/01.flac")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("song".utf8).write(to: source)
        let target = tempRoot.appending(path: "Picked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let folder = try JSONDecoder().decode(CopyFolder.self, from: JSONEncoder().encode(CopyFolder(url: target)))

        let first = try await folder.copy([(source, "Album/Disc 1/01.flac")], id: "a")
        try Data("edited".utf8).write(to: first.appending(path: "Disc 1/01.flac"))
        let second = try await folder.copy([(source, "Album/Disc 1/01.flac")], id: "a")

        XCTAssertEqual(try String(contentsOf: first.appending(path: "Disc 1/01.flac"), encoding: .utf8), "edited")
        XCTAssertEqual(second.lastPathComponent, "Album 2")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).sorted(), ["Album", "Album 2"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    private func reopenFromWhatIsOnDisk() throws {
        let onDisk = tempRoot.appendingPathComponent("ended-\(UUID().uuidString)", isDirectory: true)
        // The engine saves by renaming a new file, so one can disappear or be left out while they are copied.
        func resumeFiles(in folder: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder + "/resume")) ?? []).filter { $0.hasSuffix(".resume") }.sorted()
        }
        for attempt in 1...5 {
            do {
                try FileManager.default.copyItem(at: URL(fileURLWithPath: bridge.configDir), to: onDisk)
                if attempt == 5 || resumeFiles(in: onDisk.path) == resumeFiles(in: bridge.configDir) { break }
            } catch CocoaError.fileNoSuchFile where attempt < 5 {}
            try? FileManager.default.removeItem(at: onDisk)
        }
        let downloadDir = bridge.defaultDownloadDir
        bridge.stop(withTimeout: 1.0)
        bridge = TRSessionBridge(configDir: onDisk.path, downloadDir: downloadDir)
        XCTAssertTrue(bridge.start())
    }

    func testPreparingSeedDataNeverReplacesAnExistingDownload() async throws {
        let downloads = tempRoot.appendingPathComponent("downloads", isDirectory: true)
        let existing = downloads.appendingPathComponent("movie.bin")
        try Data("existing".utf8).write(to: existing)
        let picked = tempRoot.appendingPathComponent("movie.bin")
        try Data("picked".utf8).write(to: picked)

        do {
            _ = try await SeedSource.prepare(picked, in: downloads)
            XCTFail("A name collision must not be resolved by overwriting")
        } catch is SeedSource.NameTaken {}
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))

        let reused = try await SeedSource.prepare(existing, in: downloads)
        XCTAssertEqual(reused, existing)

        do {
            _ = try await SeedSource.prepare(tempRoot, in: downloads)
            XCTFail("A folder must not be copied into itself")
        } catch is SeedSource.ContainsDownloads {}
    }

    /// The engine applies these on its own thread, so reading them back at once used to return the old values.
    func testNetworkSettingsAreCurrentRightAfterApplying() {
        XCTAssertEqual(bridge.randomizePeerPort(), UInt16(bridge.sessionSettings().peerPort))
        for enabled in [false, true, false] {
            let settings = bridge.sessionSettings()
            settings.dhtEnabled = enabled
            settings.portForwardingEnabled = enabled
            settings.peerPort = enabled ? 51413 : 51414
            settings.downloadQueueSize = enabled ? 3 : 4
            bridge.applySessionSettings(settings)

            let reloaded = bridge.sessionSettings()
            XCTAssertEqual(reloaded.dhtEnabled, enabled)
            XCTAssertEqual(reloaded.portForwardingEnabled, enabled)
            XCTAssertEqual(reloaded.peerPort, enabled ? 51413 : 51414)
            XCTAssertEqual(reloaded.downloadQueueSize, enabled ? 3 : 4)
        }
    }

    @MainActor
    func testBackgroundTaskIdentifiersArePermittedForThisBundle() throws {
        let permitted = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])
        XCTAssertEqual(Set(permitted), [
            BackgroundTransferCoordinator.refreshTaskIdentifier,
            BackgroundTransferCoordinator.processingTaskIdentifier,
            BackgroundTransferCoordinator.continuedTaskPrefix + ".*"
        ])
    }

    private func addPausedMagnet(downloadDir: String?) -> Int {
        bridge.addMagnetLink(
            "magnet:?xt=urn:btih:89abcdef0123456789abcdef0123456789abcdef&dn=Restart%20Test",
            downloadDir: downloadDir, paused: true, priority: .normal, duplicateName: nil, error: nil
        )
    }

    private func restartBridge() throws {
        let configDir = bridge.configDir
        let downloadDir = bridge.defaultDownloadDir
        bridge.stop(withTimeout: 1.0)
        bridge = TRSessionBridge(configDir: configDir, downloadDir: downloadDir)
        XCTAssertTrue(bridge.start())
    }

    @MainActor
    func testUnfinishedProgressNeverReadsAsComplete() {
        XCTAssertEqual(TRFormat.percent(0.99996), "99.9%")
        XCTAssertEqual(TRFormat.percent(1), "100%")
        XCTAssertEqual(TRFormat.percent(0.5), "50.0%")
    }

    @MainActor
    func testWidgetsAndSystemButtonsShareTheAppsState() async throws {
        let store = TransmissionStore(demoMode: true)
        store.connectToSystem()
        defer { TransferControl.handler = nil }

        let before = store.makeSnapshot()
        XCTAssertEqual(before.totalCount, store.torrents.count)
        XCTAssertEqual(before.transfers.first?.state, .downloading, "Downloads come first")
        XCTAssertLessThan(before.overallProgress, 1)

        try await TransferControl.perform(.setSpeedLimits(true))
        XCTAssertTrue(store.makeSnapshot().speedLimitsEnabled)

        try await TransferControl.perform(.pauseAll)
        let after = store.makeSnapshot()
        XCTAssertEqual(after.downloadingCount + after.seedingCount, 0)
        XCTAssertFalse(store.torrents.contains { $0.status.isActive })
    }

    @MainActor
    func testOpeningATransferFromTheSystemFindsItByInfoHash() throws {
        let store = TransmissionStore(demoMode: true)
        let item = try XCTUnwrap(store.torrents.last)
        XCTAssertTrue(store.openTransfer(hash: item.hashString))
        XCTAssertEqual(store.selectedTorrentID, item.id)
        XCTAssertFalse(store.openTransfer(hash: "removed"))
    }

    func testTransferGroupAutoAssignRules() {
        let group = TransferGroup(
            name: "Ubuntu",
            colorPreset: .orange,
            usesCustomSubfolder: true,
            customSubfolder: "Linux",
            usesAutoAssignRules: true,
            matchAllRules: false,
            rules: [
                GroupAutoAssignRule(field: .name, op: .contains, value: "ubuntu"),
                GroupAutoAssignRule(field: .tracker, op: .contains, value: "ubuntu.com")
            ]
        )

        XCTAssertTrue(group.matchesAutoAssign(name: "Ubuntu 26.04 LTS", trackers: []))
        XCTAssertTrue(group.matchesAutoAssign(name: "Release ISO", trackers: ["torrent.ubuntu.com:443"]))
        XCTAssertFalse(group.matchesAutoAssign(name: "Fedora 44", trackers: ["fedoraproject.org"]))
    }

    @MainActor
    func testBackgroundProgressContinuesAdvancingDuringRecheckAfterDownloadCompletes() {
        let start = Date(timeIntervalSince1970: 1_000)
        let task = FakeTask()
        let download = BackgroundDownload(task: task, at: start)

        let nearlyDone = downloading(1, left: 10)
        download.update(downloads: [nearlyDone], all: [nearlyDone], speed: 10, at: start)
        let done = downloading(1, left: 0)
        download.update(downloads: [done], all: [done], speed: 10, at: start + 1)
        let afterDownload = task.progress.completedUnitCount

        var checkingHalf = done
        checkingHalf = TorrentItem(
            id: 1, hashString: "1", name: "Test", status: .checking, hasMetadata: true,
            totalSize: 100, sizeWhenDone: 100, leftUntilDone: 0, percentComplete: 1, percentDone: 1,
            recheckProgress: 0.5
        )
        download.update(downloads: [checkingHalf], all: [checkingHalf], speed: 0, at: start + 2)
        XCTAssertGreaterThan(task.progress.completedUnitCount, afterDownload)
        XCTAssertFalse(download.isStandingStill(at: start + 26))
    }

    func testDanglingSymlinkCannotEscapeDownloadsFolder() throws {
        let root = tempRoot.appending(path: "symlink-test-root", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let outside = tempRoot.appending(path: "NonExistentOutsideDir")
        let link = root.appending(path: "escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let folders = DownloadFolders(root: root)
        XCTAssertNil(folders.url(for: "escape"))
        XCTAssertNil(folders.url(for: "escape/sub"))
    }

    func testExistingFilesPlaceAbbreviatesPrivateHomePaths() throws {
        let privatePath = "/private" + NSHomeDirectory() + "/Documents/Downloads"
        let place = ExistingFiles.Place(original: privatePath, made: privatePath + "/Sub")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let encoded = try encoder.encode(place)
        let json = String(decoding: encoded, as: UTF8.self)
        XCTAssertTrue(json.contains("~/Documents/Downloads"), "Expected tilde-abbreviated path in \(json)")
    }

    func testLogRedactionPreservesMetadataAndRedactsV2Hashes() {
        let v2Hash = String(repeating: "ab", count: 32)
        let entry = LogEntryItem(
            level: .info,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            name: "Info",
            message: "Info matched hash \(v2Hash) for Transfer 1"
        )
        let redacted = LogText.redacted([entry], transferNames: ["Info", "Transfer 1"])
        XCTAssertTrue(redacted.contains("[Info]"), "Severity label must remain intact: \(redacted)")
        XCTAssertFalse(redacted.contains(v2Hash), "BitTorrent v2 hash must be redacted")
        XCTAssertTrue(redacted.contains("[hash]"))
    }

    func testSharedLinksTrimsMagnetPunctuationAndRejectsHostlessHTTP() {
        let prose = "Check this out (magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567)."
        XCTAssertEqual(
            SharedLinks.link(in: prose)?.absoluteString,
            "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567"
        )
        XCTAssertNil(SharedLinks.link(in: "https://"))
        XCTAssertNil(SharedLinks.link(in: "http://"))
    }

    func testFileTreeNodeMixedSubfolderPriorityDoesNotReportUniformParentPriority() {
        let files = [
            TorrentFileItem(id: 0, name: "Root/Sub/a.bin", length: 10, have: 0, progress: 0, priority: .low, wanted: true),
            TorrentFileItem(id: 1, name: "Root/Sub/b.bin", length: 10, have: 0, progress: 0, priority: .high, wanted: true),
            TorrentFileItem(id: 2, name: "Root/c.bin", length: 10, have: 0, progress: 0, priority: .high, wanted: true)
        ]
        let tree = FileTreeNode.buildTree(from: files)
        let sub = tree.first { $0.name == "Sub" }
        XCTAssertNil(sub?.priority)
        let parentFiles = [
            TorrentFileItem(id: 0, name: "Top/A/Sub/a.bin", length: 10, have: 0, progress: 0, priority: .low, wanted: true),
            TorrentFileItem(id: 1, name: "Top/A/Sub/b.bin", length: 10, have: 0, progress: 0, priority: .high, wanted: true),
            TorrentFileItem(id: 2, name: "Top/A/c.bin", length: 10, have: 0, progress: 0, priority: .high, wanted: true)
        ]
        let parentTree = FileTreeNode.buildTree(from: parentFiles)
        XCTAssertNil(parentTree.first { $0.name == "A" }?.priority)
    }

    @MainActor
    func testDeleteGroupClearsActiveFilterAndAssignments() throws {
        let store = TransmissionStore(demoMode: true)
        let group = TransferGroup(name: "Temp", colorPreset: .blue)
        store.groups.append(group)
        let item = try XCTUnwrap(store.torrents.first)
        store.setGroup(group.id, for: item)
        store.groupFilter = .group(group.id)

        store.deleteGroup(group.id)
        XCTAssertEqual(store.groupFilter, .all)
        XCTAssertNil(store.group(for: item))
    }

    func testUnrelatedExistingFolderWithSameNameDoesNotMatch100Percent() async throws {
        let sourceDir = tempRoot.appending(path: "multi-src/Album", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 16_384).write(to: sourceDir.appending(path: "track1.bin"))
        try Data(repeating: 0x42, count: 16_384).write(to: sourceDir.appending(path: "track2.bin"))

        let torrentPath = tempRoot.appending(path: "album.torrent")
        let created = XCTestExpectation(description: "Created multi-file torrent")
        _ = TRSessionBridge.createTorrent(
            fromPath: sourceDir.path,
            outputPath: torrentPath.path,
            trackers: [],
            comment: nil,
            source: nil,
            pieceSize: 16_384,
            isPrivate: false,
            anonymize: true,
            progress: { _ in },
            completion: { ok, _ in
                XCTAssertTrue(ok)
                created.fulfill()
            }
        )
        await fulfillment(of: [created], timeout: 10)
        let torrentData = try Data(contentsOf: torrentPath)

        // Create an unrelated folder in Downloads with the same name "Album" containing a totally different file.
        let downloads = URL(filePath: bridge.defaultDownloadDir, directoryHint: .isDirectory)
        let unrelated = downloads.appending(path: "Album", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        try Data("unrelated user photo".utf8).write(to: unrelated.appending(path: "vacation.txt"))

        let id = bridge.addTorrentData(
            torrentData,
            downloadDir: downloads.path,
            paused: true,
            priority: .normal,
            unwantedFileIndexes: nil,
            duplicateName: nil,
            error: nil
        )
        XCTAssertGreaterThan(id, 0)
        let made = try XCTUnwrap(bridge.torrent(withId: id)?.downloadDir)
        XCTAssertNotEqual(made, downloads.path, "Transfer should start in a separate folder")

        let checked = XCTestExpectation(description: "Existing files compared")
        var reportedPercent = -999
        bridge.onExistingFilesChecked = { torId, percent in
            if torId == id {
                reportedPercent = percent
                checked.fulfill()
            }
        }
        bridge.checkExistingFiles(of: id, inFolder: downloads.path, leaving: made)
        await fulfillment(of: [checked], timeout: 10)
        XCTAssertEqual(reportedPercent, 0, "An unrelated folder with none of the torrent's files must report 0%, not 100%")
        XCTAssertEqual(bridge.torrent(withId: id)?.downloadDir, made, "Transfer must stay in its own folder")
    }

    func testSessionSettingsOnStoppedBridgeReturnsNonNilDefaultTrackers() {
        let stopped = TRSessionBridge(
            configDir: tempRoot.appending(path: "stopped-cfg").path,
            downloadDir: tempRoot.appending(path: "stopped-dl").path
        )
        let snap = stopped.sessionSettings()
        XCTAssertEqual(snap.defaultTrackers, "")
    }

    @MainActor
    func testRPCStartWithoutVPNMakesNoTrackerConnection() async throws {
        let tracker = try TrackerTrap()
        let trackerPort = try await tracker.start()
        defer { tracker.stop() }
        let announce = "http://127.0.0.1:\(trackerPort)/announce"

        let store = try realStore()
        store.editableSettings.rpcEnabled = true
        store.editableSettings.rpcPort = Int.random(in: 20_000...40_000)
        await store.waitForSettings()

        let first = Data("d8:announce\(announce.utf8.count):\(announce)4:info".utf8)
            + info(name: "vpn-a.bin", contents: sample(seed: 11)) + Data("e".utf8)
        let second = Data("d8:announce\(announce.utf8.count):\(announce)4:info".utf8)
            + info(name: "vpn-b.bin", contents: sample(seed: 12)) + Data("e".utf8)
        let pending = try PendingTorrentAdd(torrent: first, sourceFileURL: nil)
        XCTAssertTrue(store.confirmAdd(
            pending, unwantedFileIndexes: [], groupID: nil, priority: .normal, startImmediately: false,
            copyFolder: nil, trashSourceFile: false
        ))
        store.refreshSnapshot()
        let id = try XCTUnwrap(store.torrents.first { $0.hashString == pending.hashString }?.id)

        store.usageRules.requiresVPN = true
        store.connectionChanged(isOnline: true, conditions: [.noVPN])

        let remote = RemoteAccess(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(store.settings.rpcPort)/transmission/rpc")))
        try await remote.call("torrent-start", ["ids": [id]], succeeds: false)
        try await remote.call("torrent-start-now", ["ids": [id]], succeeds: false)
        try await remote.call("torrent-reannounce", ["ids": [id]], succeeds: false)
        try await remote.call("torrent-add", ["metainfo": second.base64EncodedString(), "paused": false])

        try await Task.sleep(for: .milliseconds(500))
        store.refreshSnapshot()
        XCTAssertEqual(store.torrents.count, 2)
        for item in store.torrents {
            XCTAssertEqual(item.status, .stopped, "\(item.name) must stay stopped without a VPN")
        }
        XCTAssertEqual(tracker.connections, 0, "No tracker connection may be made without a VPN")

        // Once the VPN connects, RPC start is allowed again.
        store.connectionChanged(isOnline: true, conditions: [])
        try await remote.call("torrent-start", ["ids": [id]])
    }
}

private final class TrackerTrap: @unchecked Sendable {
    private let listener: NWListener
    private let lock = NSLock()
    private var count = 0

    var connections: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
    }

    func start() async throws -> UInt16 {
        let ready = XCTestExpectation(description: "The trap tracker is listening")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { [self] connection in
            lock.lock()
            count += 1
            lock.unlock()
            connection.cancel()
        }
        listener.start(queue: .global())
        await XCTWaiter().fulfillment(of: [ready], timeout: 10)
        return try XCTUnwrap(listener.port).rawValue
    }

    func stop() {
        listener.cancel()
    }
}

/// Serves one file over HTTP, including the partial requests that web seeds make.
private final class RangeServer: Sendable {
    let gotRequest = XCTestExpectation(description: "The engine asked the web server for data")
    private let listener: NWListener
    private let contents: Data

    init(contents: Data) throws {
        self.contents = contents
        listener = try NWListener(using: .tcp, on: .any)
    }

    func start() async throws -> UInt16 {
        let ready = XCTestExpectation(description: "The web server is listening")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { [self] connection in
            connection.start(queue: .global())
            answer(connection, received: "")
        }
        listener.start(queue: .global())
        await XCTWaiter().fulfillment(of: [ready], timeout: 10)
        return try XCTUnwrap(listener.port).rawValue
    }

    func stop() {
        listener.cancel()
    }

    private func answer(_ connection: NWConnection, received: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, isDone, error in
            let request = received + String(decoding: data ?? Data(), as: UTF8.self)
            guard request.hasSuffix("\r\n\r\n") else {
                if isDone || error != nil { connection.cancel() } else { answer(connection, received: request) }
                return
            }
            guard request.localizedCaseInsensitiveContains("range:") else {
                let head = "HTTP/1.1 200 OK\r\nContent-Length: \(contents.count)\r\n\r\n"
                connection.send(content: Data(head.utf8) + contents, completion: .idempotent)
                return
            }
            guard let match = request.firstMatch(of: /bytes=(\d+)-(\d+)/),
                  let first = Int(match.1), let last = Int(match.2), first <= last, last < contents.count
            else {
                connection.cancel()
                return
            }
            gotRequest.fulfill()
            let head = """
                HTTP/1.1 206 Partial Content\r
                Content-Range: bytes \(first)-\(last)/\(contents.count)\r
                Content-Length: \(last - first + 1)\r
                \r

                """
            connection.send(content: Data(head.utf8) + contents[first...last], completion: .idempotent)
            answer(connection, received: "")
        }
    }
}

/// A peer that gives the engine the details of a magnet link, and nothing else.
private final class MetadataPeer: Sendable {
    private let connection: NWConnection
    private let info: Data
    private let hash: Data

    init(info: Data, hash: Data, port: UInt16) {
        self.info = info
        self.hash = hash
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    }

    func start() {
        connection.start(queue: .global())
        // The sixth reserved byte says that this peer knows the extension messages.
        connection.send(
            content: Data([19]) + Data("BitTorrent protocol".utf8) + Data([0, 0, 0, 0, 0, 0x10, 0, 0]) + hash + Data("-XX0001-000000000001".utf8),
            completion: .idempotent
        )
        receive(68) { [self] _ in
            send(id: 0, Data("d1:md11:ut_metadatai3ee13:metadata_sizei\(info.count)ee".utf8))
            readMessage(metadataID: 3)
        }
    }

    func stop() { connection.cancel() }

    private func send(id: UInt8, _ payload: Data) {
        let length = withUnsafeBytes(of: UInt32(payload.count + 2).bigEndian) { Data($0) }
        connection.send(content: length + Data([20, id]) + payload, completion: .idempotent)
    }

    private func receive(_ count: Int, then handle: @escaping @Sendable (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, _ in
            if let data, data.count == count { handle(data) }
        }
    }

    private func readMessage(metadataID: UInt8) {
        receive(4) { [self] length in
            let count = length.reduce(0) { $0 << 8 | Int($1) }
            guard count > 0 else { return readMessage(metadataID: metadataID) }
            receive(count) { [self] message in
                var metadataID = metadataID
                let bytes = [UInt8](message), text = String(decoding: message, as: UTF8.self)
                if bytes.starts(with: [20, 0]) {
                    // Its own number for these messages.
                    if let match = text.firstMatch(of: /ut_metadatai(\d+)e/), let id = UInt8(match.1) { metadataID = id }
                } else if bytes.starts(with: [20, 3]), text.contains("msg_typei0e") {
                    send(id: metadataID, Data("d8:msg_typei1e5:piecei0e10:total_sizei\(info.count)ee".utf8) + info)
                }
                readMessage(metadataID: metadataID)
            }
        }
    }
}
