import Foundation
import SwiftUI
import XCTest
@testable import Transmission

final class MacParityTests: XCTestCase {
    func testRicherGroupRulesAndLegacyDecoding() throws {
        // Legacy group JSON with matchAllRules = true decodes into matchMode = .all
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "name": "Linux",
          "colorPreset": "blue",
          "usesCustomSubfolder": false,
          "customSubfolder": "",
          "usesAutoAssignRules": true,
          "matchAllRules": true,
          "rules": [
            {"id": "22222222-2222-2222-2222-222222222222", "field": "Name", "op": "Contains", "value": "ubuntu"}
          ]
        }
        """
        let decoded = try JSONDecoder().decode(TransferGroup.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.matchMode, .all)
        XCTAssertTrue(decoded.matchesAutoAssign(name: "Ubuntu 26.04", trackers: []))
        XCTAssertFalse(decoded.matchesAutoAssign(name: "Fedora 44", trackers: []))

        // Comment, Any File, Is Not, Regex Matches, None mode, and nested rule groups
        let group = TransferGroup(
            name: "ISOs",
            colorPreset: .green,
            customColor: GroupColorRGBA(red: 0.2, green: 0.7, blue: 0.4),
            usesAutoAssignRules: true,
            matchMode: .all,
            rules: [
                GroupAutoAssignRule(field: .comment, op: .matches, value: #"official.*lts"#),
                GroupAutoAssignRule(field: .anyFile, op: .endsWith, value: ".iso"),
            ],
            subGroups: [
                GroupRuleGroup(matchMode: .none, rules: [
                    GroupAutoAssignRule(field: .name, op: .contains, value: "beta"),
                ]),
            ]
        )
        XCTAssertTrue(group.matchesAutoAssign(
            name: "Ubuntu 26.04",
            trackers: ["https://torrent.ubuntu.com/announce"],
            comment: "Official Ubuntu LTS release",
            files: ["ubuntu-26.04.iso", "SHA256SUMS"]
        ))
        XCTAssertFalse(group.matchesAutoAssign(
            name: "Ubuntu 26.04 Beta",
            trackers: ["https://torrent.ubuntu.com/announce"],
            comment: "Official Ubuntu LTS release",
            files: ["ubuntu-26.04.iso"]
        ))
        XCTAssertFalse(group.matchesAutoAssign(
            name: "Ubuntu 26.04",
            trackers: [],
            comment: "Official Ubuntu LTS release",
            files: ["README.txt"]
        ))

        // Magnet without metadata does not prematurely match None-mode file/comment rules
        let noBetaGroup = TransferGroup(
            name: "No PDFs",
            colorPreset: .red,
            usesAutoAssignRules: true,
            matchMode: .none,
            rules: [GroupAutoAssignRule(field: .anyFile, op: .endsWith, value: ".pdf")]
        )
        XCTAssertFalse(noBetaGroup.matchesAutoAssign(name: "Mystery", trackers: [], hasMetadata: false))
        XCTAssertTrue(noBetaGroup.matchesAutoAssign(name: "Mystery", trackers: [], files: ["movie.mkv"], hasMetadata: true))
        XCTAssertFalse(noBetaGroup.matchesAutoAssign(name: "Mystery", trackers: [], files: ["guide.pdf"], hasMetadata: true))

        // Invalid regex fails safely without throwing
        let invalidRegex = GroupAutoAssignRule(field: .name, op: .matches, value: "[unclosed")
        XCTAssertFalse(invalidRegex.matches(name: "anything", trackers: []))

        // Custom color round-trip
        let roundTripped = try JSONDecoder().decode(TransferGroup.self, from: JSONEncoder().encode(group))
        XCTAssertEqual(roundTripped.customColor, group.customColor)
        XCTAssertEqual(roundTripped.subGroups.count, 1)
    }

    func testRPCWhitelistValidation() {
        XCTAssertEqual(RemoteSettingsView.validatedWhitelistEntry("127.0.0.1"), "127.0.0.1")
        XCTAssertEqual(RemoteSettingsView.validatedWhitelistEntry(" 192.168.*.* "), "192.168.*.*")
        XCTAssertEqual(RemoteSettingsView.validatedWhitelistEntry("10.00.01.*"), "10.0.1.*")
        XCTAssertEqual(RemoteSettingsView.validatedWhitelistEntry("::1"), "::1")
        XCTAssertNil(RemoteSettingsView.validatedWhitelistEntry("192.168.1"))
        XCTAssertNil(RemoteSettingsView.validatedWhitelistEntry("256.0.0.1"))
        XCTAssertNil(RemoteSettingsView.validatedWhitelistEntry("abc.def.ghi.jkl"))
        XCTAssertNil(RemoteSettingsView.validatedWhitelistEntry(""))
        XCTAssertEqual(RemoteSettingsView.parseWhitelist("127.0.0.1, ::1, 127.0.0.1, 192.168.*.*"), ["127.0.0.1", "::1", "192.168.*.*"])
    }

    @MainActor
    func testServerLPDAndIncompleteDirChanges() {
        let initial = SessionSettingsModel(server: RPCObject([
            "lpd_enabled": true,
            "incomplete_dir": "/srv/incomplete",
            "incomplete_dir_enabled": true,
        ]))
        XCTAssertTrue(initial.lpdEnabled)
        XCTAssertEqual(initial.incompleteDir, "/srv/incomplete")
        XCTAssertTrue(initial.incompleteDirEnabled)

        var updated = initial
        updated.lpdEnabled = false
        updated.incompleteDir = "/srv/tmp"
        let diff = updated.serverChanges(from: initial)
        XCTAssertEqual(diff.keys.sorted(), ["incomplete_dir", "lpd_enabled"])
    }

    @MainActor
    func testSortingGroupingRemovalPromptsAndAlerts() {
        let suite = "parity-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = TransmissionStore(demoMode: true, defaults: defaults)

        // Sort by ETA puts finite ETA before unknown (-1)
        store.sortOption = .eta
        store.sortAscending = true
        let byETA = store.filteredTorrents
        XCTAssertEqual(byETA.first?.id, 1)

        // Sort by Tracker orders alphabetically by tracker host
        store.sortOption = .tracker
        store.sortAscending = true
        let byTracker = store.filteredTorrents
        XCTAssertEqual(byTracker.first?.trackerHosts.first, "download.kiwix.org:443")

        // GroupFilter.none returns only ungrouped transfers (item 4 in demo fixtures)
        store.groupFilter = .none
        XCTAssertEqual(store.filteredTorrents.map(\.id), [4])

        // Grouped sections put named groups first and ungrouped last
        store.groupFilter = .all
        let sections = store.groupedFilteredTorrents
        XCTAssertEqual(sections.map(\.title), ["Linux ISOs", "Open Media", "No Group"])
        XCTAssertEqual(sections.last?.items.map(\.id), [4])

        // Removal prompt modes
        let paused = store.torrents.first { $0.status == .stopped }!
        let seeding = store.torrents.first { $0.status == .seeding }!
        let downloading = store.torrents.first { $0.status == .downloading }!

        store.removalPromptMode = .always
        XCTAssertTrue(store.shouldPromptBeforeRemoving([paused]))

        store.removalPromptMode = .activeOnly
        XCTAssertFalse(store.shouldPromptBeforeRemoving([paused]))
        XCTAssertTrue(store.shouldPromptBeforeRemoving([seeding]))
        XCTAssertTrue(store.shouldPromptBeforeRemoving([downloading]))

        store.removalPromptMode = .downloadingOnly
        XCTAssertFalse(store.shouldPromptBeforeRemoving([paused]))
        XCTAssertFalse(store.shouldPromptBeforeRemoving([seeding]))
        XCTAssertTrue(store.shouldPromptBeforeRemoving([downloading]))

        // Suppressible alerts & Reset All Alerts
        XCTAssertFalse(store.hasSuppressedAlerts)
        store.suppressAlert(.removeCompleted)
        XCTAssertTrue(store.isAlertSuppressed(.removeCompleted))
        XCTAssertTrue(store.hasSuppressedAlerts)
        store.resetAllAlerts()
        XCTAssertFalse(store.isAlertSuppressed(.removeCompleted))
        XCTAssertFalse(store.hasSuppressedAlerts)

        // Manual-only add options gate
        store.showAddOptionsSheet = true
        store.showAddOptionsOnlyWhenManual = true
        let pending = PendingTorrentAdd(
            data: nil, magnetLink: nil, sourceFileURL: nil, name: "AutoAdded",
            hashString: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            totalSize: 1024, pieceCount: 1, pieceSize: 16384, isPrivate: false,
            comment: "", creator: "", trackers: [], files: [.init(id: 0, path: "a.bin", length: 1024)]
        )
        store.offer(pending, asks: true, manual: false)
        XCTAssertNil(store.pendingAdd)
        XCTAssertTrue(store.torrents.contains { $0.name == "AutoAdded" })

        let manualPending = PendingTorrentAdd(
            data: nil, magnetLink: nil, sourceFileURL: nil, name: "ManualAdded",
            hashString: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
            totalSize: 1024, pieceCount: 1, pieceSize: 16384, isPrivate: false,
            comment: "", creator: "", trackers: [], files: [.init(id: 0, path: "b.bin", length: 1024)]
        )
        store.offer(manualPending, asks: true, manual: true)
        XCTAssertEqual(store.pendingAdd?.name, "ManualAdded")
    }

    func testWatchFolderScanFiltersAndDeduplicates() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("watch-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data("torrent-bytes".utf8).write(to: dir.appendingPathComponent("sample.torrent"))
        try Data("ignore-me".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        try Data("hidden".utf8).write(to: dir.appendingPathComponent(".hidden.torrent"))

        let first = await WatchFolderMonitor.scan(location: .builtIn, builtInURL: dir, seen: [])
        XCTAssertEqual(first.map { $0.url.lastPathComponent }, ["sample.torrent"])

        let second = await WatchFolderMonitor.scan(location: .builtIn, builtInURL: dir, seen: Set(first.map(\.fingerprint)))
        XCTAssertTrue(second.isEmpty)
    }

    func testMagnetTransferUsesRedBarColor() {
        let magnet = TorrentItem(
            id: 99, hashString: "cccccccccccccccccccccccccccccccccccccccc",
            name: "Magnet", status: .downloading, hasMetadata: false,
            totalSize: 0, sizeWhenDone: 0, leftUntilDone: 0,
            percentComplete: 0, percentDone: 0, metadataPercentComplete: 0.5
        )
        XCTAssertEqual(magnet.barColor, TransmissionTheme.magnetRed)
    }
}
