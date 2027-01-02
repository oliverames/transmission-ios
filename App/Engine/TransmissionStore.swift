import Compression
import Foundation
import Network
import SwiftUI
import UIKit
import UserNotifications
import WidgetKit

enum PortCheckStatus: Equatable, Sendable {
    case unknown
    case checking
    case open
    case closed
    case error(String)
}

enum AddRequest: Identifiable {
    case magnet, file, url, create

    var id: Self { self }
}

/// A transfer's pieces bar in the list, and how much it had when the bar was made.
struct ListPieces: Equatable, Sendable {
    static let cellCount = 72

    let bytes: UInt64
    let cells: [Float]
}

/// A transfer's availability bar in the list, refreshed when its progress or connected peers change.
struct ListAvailability: Equatable, Sendable {
    static let cellCount = 72

    let stateKey: String
    let cells: [Int8]
}

/// A group section shown when the transfer list is grouped by Transfer Group.
struct TransferGroupSection: Identifiable {
    let id: String
    let group: TransferGroup?
    let items: [TorrentItem]

    var title: String { group?.name ?? String(localized: "No Group") }

    var ratio: Double {
        let downloaded = items.reduce(UInt64(0)) { $0 + $1.downloadedEver }
        let uploaded = items.reduce(UInt64(0)) { $0 + $1.uploadedEver }
        guard downloaded > 0 else { return uploaded > 0 ? -2 : -1 }
        return Double(uploaded) / Double(downloaded)
    }

    var downloadSpeed: UInt64 { items.reduce(0) { $0 + $1.downloadSpeed } }
    var uploadSpeed: UInt64 { items.reduce(0) { $0 + $1.uploadSpeed } }
}

enum SuppressibleAlert: String, CaseIterable, Sendable {
    case removeCompleted
    case remainingSpace
    case resetStats
}

@MainActor
@Observable
final class TransmissionStore {
    // MARK: - Live State

    private(set) var torrents: [TorrentItem] = [] {
        didSet {
            let new = TransferCounts(torrents)
            if new != counts { counts = new }
            var down: UInt64 = 0
            var up: UInt64 = 0
            for item in torrents {
                down &+= item.downloadSpeed
                up &+= item.uploadSpeed
            }
            if down != totalDownloadSpeed { totalDownloadSpeed = down }
            if up != totalUploadSpeed { totalUploadSpeed = up }
        }
    }
    private(set) var counts = TransferCounts()
    private(set) var totalDownloadSpeed: UInt64 = 0
    private(set) var totalUploadSpeed: UInt64 = 0
    /// Goes up when something other than the passing of time may have changed the transfers.
    private(set) var changeCount = 0
    /// The pieces bars of the list, while Settings shows them.
    private(set) var listPieces: [Int: ListPieces] = [:]
    /// The availability bars of the list, when Availability bar mode is enabled.
    private(set) var listAvailability: [Int: ListAvailability] = [:]
    private(set) var settings = SessionSettingsModel()
    private(set) var sessionStats = SessionStatsModel()
    private(set) var cumulativeStats = SessionStatsModel()
    private(set) var portForwardingState: TRPortForwardingState = .unmapped
    private(set) var portCheckStatus: PortCheckStatus = .unknown
    private(set) var logEntries: [LogEntryItem] = []
    @ObservationIgnored private var lastProgressSave = Date.now
    @ObservationIgnored private var lastStateSave = Date.distantPast
    @ObservationIgnored private var portCheckToken = 0
    @ObservationIgnored private var searchStarts: [Int: Date] = [:]
    @ObservationIgnored private var arrivals = ArrivalWatch()
    private(set) var globalSpeedHistory: [SpeedSample] = []
    private(set) var torrentSpeedHistory: [Int: [SpeedSample]] = [:]

    // MARK: - UI & Filter State

    var selectedFilter: TransferFilter = .all
    var groupFilter: GroupFilter = .all
    var selectedLabelFilter: String? = nil
    /// The labels of all transfers, by name.
    private(set) var labels: [String] = []
    var isFiltered: Bool { selectedFilter != .all || groupFilter != .all || selectedLabelFilter != nil }

    func clearFilters() {
        selectedFilter = .all
        groupFilter = .all
        selectedLabelFilter = nil
    }

    var sortOption: TransferSort = .queueOrder {
        didSet { defaults.set(sortOption.rawValue, forKey: Keys.sortOption) }
    }
    var sortAscending: Bool = true {
        didSet { defaults.set(sortAscending, forKey: Keys.sortAscending) }
    }
    var searchText: String = ""
    /// The open inspector. Both the compact stack and the split view read this, so it survives folding.
    var selectedTorrentID: Int? = nil
    var inspectorTab: InspectorTab = .overview
    /// Only a split view opens a transfer as soon as it is added; a compact stack stays on the list.
    var selectsAddedTorrents = false
    /// The transfer that was just added. The list scrolls to it, because it goes to the end of the queue.
    private(set) var addedTorrentID: Int?
    /// Set by a menu command, keyboard shortcut or Home Screen quick action to open one of the add screens.
    var requestedAdd: AddRequest? = nil
    /// Goes up when Siri, Spotlight or a notification opens a transfer, even one that is already selected.
    private(set) var openedTransferCount = 0

    // MARK: - Presentation State

    var pendingAdd: PendingTorrentAdd? = nil
    var moveRequest: MoveRequest? = nil
    /// Opens once the move screen has closed, because only one of them fits on the screen.
    @ObservationIgnored var copyAfterMoving: Int? = nil
    private var queuedAdds: [PendingTorrentAdd] = []
    var activeAlertMessage: String? = nil
    var existingFilesQuestions: [ExistingFilesQuestion] = []
    private(set) var existingFiles = ExistingFiles() {
        didSet {
            if existingFiles != oldValue, let data = try? JSONEncoder().encode(existingFiles) {
                defaults.set(data, forKey: Keys.existingFiles)
            }
        }
    }
    private(set) var isUpdatingBlocklist = false
    private(set) var blocklistUpdatedAt: Date? {
        didSet { defaults.set(blocklistUpdatedAt, forKey: Keys.blocklistUpdatedAt) }
    }
    @ObservationIgnored private var nextBlocklistUpdate = Date.distantPast
    var blocklistUpdateStatus: String? = nil

    // MARK: - App Preferences (persisted in UserDefaults)

    var rowStyle: TransferRowStyle = .detailed {
        didSet { defaults.set(rowStyle.rawValue, forKey: Keys.rowStyle) }
    }
    var listBarStyle: ListBarStyle = .standard {
        didSet {
            defaults.set(listBarStyle.rawValue, forKey: Keys.listBarStyle)
            defaults.set(listBarStyle == .pieces, forKey: Keys.showPiecesBar)
            if hasLoadedPreferences { startPolling() }
        }
    }
    var showPiecesBarInList: Bool {
        get { listBarStyle == .pieces }
        set { listBarStyle = newValue ? .pieces : .standard }
    }
    var useGroupsInList: Bool = false {
        didSet { defaults.set(useGroupsInList, forKey: Keys.useGroupsInList) }
    }
    var collapsedGroupSectionIDs: Set<String> = []
    var statusBarMetric: StatusBarMetric = .totalRatio {
        didSet { defaults.set(statusBarMetric.rawValue, forKey: Keys.statusBarMetric) }
    }
    var removalPromptMode: RemovalPromptMode = .always {
        didSet { defaults.set(removalPromptMode.rawValue, forKey: Keys.removalPromptMode) }
    }
    var suppressedAlerts: Set<String> = [] {
        didSet { defaults.set(Array(suppressedAlerts), forKey: Keys.suppressedAlerts) }
    }
    var peerSortOption: PeerSortOption = .downloadSpeed {
        didSet { defaults.set(peerSortOption.rawValue, forKey: Keys.peerSortOption) }
    }
    var peerSortAscending: Bool = false {
        didSet { defaults.set(peerSortAscending, forKey: Keys.peerSortAscending) }
    }
    var showAddOptionsSheet: Bool = true {
        didSet { defaults.set(showAddOptionsSheet, forKey: Keys.showAddOptions) }
    }
    /// A torrent with one file has nothing to choose.
    var showAddOptionsOnlyForSeveralFiles: Bool = false {
        didSet { defaults.set(showAddOptionsOnlyForSeveralFiles, forKey: Keys.showAddOptionsOnlyForSeveralFiles) }
    }
    var showAddOptionsOnlyWhenManual: Bool = false {
        didSet { defaults.set(showAddOptionsOnlyWhenManual, forKey: Keys.showAddOptionsOnlyWhenManual) }
    }
    var showAddOptionsForMagnets: Bool = true {
        didSet { defaults.set(showAddOptionsForMagnets, forKey: Keys.showAddOptionsForMagnets) }
    }
    var watchFolderEnabled: Bool = false {
        didSet {
            defaults.set(watchFolderEnabled, forKey: Keys.watchFolderEnabled)
            if hasLoadedPreferences { configureWatchFolder() }
        }
    }
    var watchFolderLocation: WatchFolderLocation = .builtIn {
        didSet {
            defaults.set(try? JSONEncoder().encode(watchFolderLocation), forKey: Keys.watchFolderLocation)
            if hasLoadedPreferences { configureWatchFolder() }
        }
    }
    var updatesBlocklistWeekly: Bool = false {
        didSet {
            defaults.set(updatesBlocklistWeekly, forKey: Keys.updatesBlocklistWeekly)
            nextBlocklistUpdate = .distantPast
        }
    }
    /// Keeps the popular trackers among the default ones current.
    var updatesTrackersWeekly: Bool = false {
        didSet {
            defaults.set(updatesTrackersWeekly, forKey: Keys.updatesTrackersWeekly)
            nextTrackersUpdate = .distantPast
        }
    }
    @ObservationIgnored private var nextTrackersUpdate = Date.distantPast
    var announcesWebInterface: Bool = false {
        didSet {
            defaults.set(announcesWebInterface, forKey: Keys.announcesWebInterface)
            announceWebInterface()
        }
    }
    var usageRules = UsageRules() {
        didSet {
            defaults.set(try? JSONEncoder().encode(usageRules), forKey: Keys.usageRules)
            syncRPCStartBlock()
            if hasLoadedPreferences { refreshSnapshot() }
        }
    }
    /// What the current Focus asks for. iOS tells the app when it changes, also in the background.
    var focusRule: FocusRule? {
        didSet {
            guard focusRule != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(focusRule), forKey: Keys.focusRule)
            if hasLoadedPreferences { refreshSnapshot() }
        }
    }
    /// Downloads pause when less than this many bytes are free. 0 lets them fill the device.
    var minimumFreeSpace: UInt64 = 0 {
        didSet {
            defaults.set(Int(minimumFreeSpace), forKey: Keys.minimumFreeSpace)
            if hasLoadedPreferences { startPolling() }
        }
    }
    var trashSourceTorrentAfterAdd: Bool = false {
        didSet { defaults.set(trashSourceTorrentAfterAdd, forKey: Keys.trashSourceTorrent) }
    }
    var backgroundDownloadsEnabled: Bool = true {
        didSet {
            defaults.set(backgroundDownloadsEnabled, forKey: Keys.backgroundDownloads)
            if hasLoadedPreferences && !backgroundDownloadsEnabled { backgroundCoordinator.cancelScheduledWork() }
        }
    }
    var liveActivitiesEnabled: Bool = true {
        didSet {
            defaults.set(liveActivitiesEnabled, forKey: Keys.liveActivities)
            // While loading there are no transfers yet, and that would end an activity that is still on screen.
            if hasLoadedPreferences { syncSystemIntegrations() }
        }
    }
    var completionNotificationsEnabled: Bool = true {
        didSet {
            defaults.set(completionNotificationsEnabled, forKey: Keys.completionNotifications)
            if completionNotificationsEnabled {
                Task { await requestNotificationPermission() }
            }
        }
    }
    var seedingNotificationsEnabled: Bool = false {
        didSet {
            defaults.set(seedingNotificationsEnabled, forKey: Keys.seedingNotifications)
            if seedingNotificationsEnabled {
                Task { await requestNotificationPermission() }
            }
        }
    }
    var downloadCompleteSound: CompletionSound = .systemDefault {
        didSet { defaults.set(downloadCompleteSound.rawValue, forKey: Keys.downloadCompleteSound) }
    }
    var seedingCompleteSound: CompletionSound = .systemDefault {
        didSet { defaults.set(seedingCompleteSound.rawValue, forKey: Keys.seedingCompleteSound) }
    }
    var keepScreenAwakeWhileActive: Bool = false {
        didSet {
            defaults.set(keepScreenAwakeWhileActive, forKey: Keys.keepScreenAwake)
            updateIdleTimer()
        }
    }
    var removeWhenFinishedSeedingDefault: Bool = false {
        didSet { defaults.set(removeWhenFinishedSeedingDefault, forKey: Keys.removeWhenFinishedSeedingDefault) }
    }
    var badgeIconWithActiveCount: Bool = true {
        didSet {
            defaults.set(badgeIconWithActiveCount, forKey: Keys.badgeIconWithActiveCount)
            updateAppBadge()
            if hasLoadedPreferences && badgeIconWithActiveCount {
                Task { await requestNotificationPermission() }
            }
        }
    }
    /// Session settings for direct binding: every write is applied to the engine, and reads always show
    /// the engine's current values, so two open editors cannot overwrite each other.
    var editableSettings: SessionSettingsModel {
        get { settings }
        set { applySettings(newValue) }
    }
    var removeWhenFinishedSeedingHashes: Set<String> = [] {
        didSet { defaults.set(Array(removeWhenFinishedSeedingHashes), forKey: Keys.removeWhenFinishedSeedingHashes) }
    }
    var logLevel: LogSeverity = .info {
        didSet {
            defaults.set(logLevel.rawValue, forKey: Keys.logLevel)
            bridge?.setLogLevel(TRLogLevel(rawValue: logLevel.rawValue) ?? .info)
        }
    }

    // MARK: - Transfer Groups (Mac GroupsController parity)

    var groups: [TransferGroup] = [] {
        didSet { saveGroups() }
    }
    /// Maps torrent hashString -> TransferGroup.id
    var torrentGroupAssignments: [String: UUID] = [:] {
        didSet { saveGroupAssignments() }
    }

    // MARK: - Files App

    /// Where a new transfer also saves its finished files, unless the add sheet picks another folder.
    var defaultCopyFolder: CopyFolder? {
        didSet {
            defaults.set(try? JSONEncoder().encode(defaultCopyFolder), forKey: Keys.defaultCopyFolder)
            if let defaultCopyFolder { rememberCopyFolder(defaultCopyFolder) }
        }
    }
    /// Whether a new transfer stops seeding once it is copied, unless the add sheet says otherwise.
    var stopsSeedingAfterCopy: Bool = false {
        didSet { defaults.set(stopsSeedingAfterCopy, forKey: Keys.stopsSeedingAfterCopy) }
    }
    let finishedCopies: FinishedCopies
    @ObservationIgnored private var wasInBackground = false
    @ObservationIgnored private var hasBeenActive = false
    var filesToExport: FilesToExport?
    let feeds: Feeds
    /// A settings page to open, such as from a notification.
    var requestedSettings: SettingsCategory?
    /// The magnet link that is shown as a QR code.
    var shownCode: QRCode?

    // MARK: - Coordinators

    let liveActivity = LiveActivityCoordinator()
    private let spotlight = TransferSpotlightIndex()
    @ObservationIgnored private var publishedSnapshot: TransfersSnapshot?
    @ObservationIgnored private var hasLoadedPreferences = false
    let backgroundCoordinator = BackgroundTransferCoordinator.shared

    // MARK: - Internals

    private var bridge: TRSessionBridge?
    /// The server that this store shows, or `nil` for this device.
    let server: Server?
    var isServer: Bool { server != nil }
    private var remote: ServerEngine?
    private var engine: (any TransferEngine)? { bridge ?? remote }
    /// The settings as the server last said them.
    @ObservationIgnored private var serverSettings = SessionSettingsModel()
    private(set) var serverVersion = ""
    private var serverRPCVersion = 0
    /// Transmission 4.0 and later take a whole list of trackers.
    var canEditTrackers: Bool { !isServer || serverRPCVersion >= 17 }
    /// Transmission 4.1 and later can.
    var canDownloadInOrder: Bool { !isServer || serverRPCVersion >= 18 }
    /// The free space where the server keeps downloads.
    private(set) var serverFreeSpace: UInt64?
    private(set) var hasReachedServer = false
    /// Why the server can't be reached now.
    private(set) var serverProblem: String?
    private var pollTask: Task<Void, Never>?
    private let isDemoMode: Bool
    private let defaults: UserDefaults
    /// Holds the engine's folders in place of the app's own, for tests.
    private let testFolder: URL?
    @ObservationIgnored var testFreeSpace: UInt64?
    @ObservationIgnored var testLowPowerMode: Bool?
    private let maxHistorySamples = 90
    private let maxLogEntries = 1000
    @ObservationIgnored private var savedLog: SavedLog?
    /// What was logged before the saved log was ready.
    @ObservationIgnored private var unsavedLog: [LogEntryItem] = []
    @ObservationIgnored private var portMessages: [String: Date] = [:]
    @ObservationIgnored private let connection = NWPathMonitor()
    @ObservationIgnored private var isOnline = true
    /// What the connection costs. Without a connection it stays as it was, so nothing starts between two networks.
    @ObservationIgnored private var connectionConditions: Set<UsageRules.Condition>?
    /// The rule that pauses transfers now.
    private(set) var pausingCondition: UsageRules.Condition?
    /// The downloads that wait for more free space.
    /// Transfers that the engine starts by itself once it has checked their files, because they ran or were told to.
    @ObservationIgnored private var startsWhenChecked: Set<String> = []
    @ObservationIgnored private var spaceHold = UsageHold() {
        didSet {
            guard spaceHold != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(spaceHold), forKey: Keys.spaceHold)
        }
    }
    private var spaceFloor = SpaceFloor()
    @ObservationIgnored private var usageHold = UsageHold() {
        didSet {
            guard usageHold != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(usageHold), forKey: Keys.usageHold)
        }
    }
    @ObservationIgnored private let webInterface = WebInterfaceAnnouncer()
    /// Downloads seen running, by hash. The engine stops a finished one to verify it, and then no longer says that it ran.
    /// Kept across launches, because iOS can end the app before that is done.
    @ObservationIgnored private var unfinishedDownloads: Set<String> = [] {
        didSet {
            guard unfinishedDownloads != oldValue else { return }
            defaults.set(Array(unfinishedDownloads), forKey: Keys.unfinishedDownloads)
        }
    }
    /// Downloads added without anyone seeing whether they fit, by hash. A magnet link has no size until its details arrive.
    @ObservationIgnored private var unmeasuredDownloads: Set<String> = [] {
        didSet {
            guard unmeasuredDownloads != oldValue else { return }
            defaults.set(Array(unmeasuredDownloads), forKey: Keys.unmeasuredDownloads)
        }
    }
    /// Magnet links no group's rules matched yet, by hash. Their full name and trackers can still match one.
    @ObservationIgnored private var ungroupedMagnets: Set<String> = [] {
        didSet {
            guard ungroupedMagnets != oldValue else { return }
            defaults.set(Array(ungroupedMagnets), forKey: Keys.ungroupedMagnets)
        }
    }
    /// Settings the engine hasn't got yet, and the work that gives them to it.
    @ObservationIgnored private var waitingSettings: SessionSettingsModel?
    @ObservationIgnored private var settingsWork: Task<Void, Never>?
    @ObservationIgnored private var settingsVersion = 0
    /// Reads opened and shared files one after the other, so they are offered in the order they came.
    @ObservationIgnored private var openingWork: Task<Void, Never>?
    /// Progress that iOS allows the widgets to show only later.
    @ObservationIgnored private var widgetsAreBehind = false
    @ObservationIgnored private var badgeCount: Int?
    /// More than zero while several commands run as one, so the refresh waits for the last.
    @ObservationIgnored private var commandsTogether = 0
    @ObservationIgnored private var refreshAfterRemoval: Task<Void, Never>?
    /// Finished seeding and marked for removal, but still being copied.
    @ObservationIgnored private var removedOnceCopied: Set<String> = [] {
        didSet { if removedOnceCopied != oldValue { defaults.set(Array(removedOnceCopied), forKey: Keys.removedOnceCopied) } }
    }
    @ObservationIgnored private let watchMonitor = WatchFolderMonitor()
    /// Insertion-ordered fingerprints of files already seen in the watch folder (oldest trimmed beyond 500).
    @ObservationIgnored private var seenWatchedFiles: [String] = [] {
        didSet {
            if seenWatchedFiles.count > 500 {
                seenWatchedFiles = Array(seenWatchedFiles.suffix(500))
            }
            if seenWatchedFiles != oldValue {
                defaults.set(seenWatchedFiles, forKey: Keys.seenWatchedFiles)
            }
        }
    }
    @ObservationIgnored private var lastWatchScan = Date.distantPast
    @ObservationIgnored private var heldOrder: (key: String, places: [Int: Int], since: Date)?

    private enum Keys {
        static let rowStyle = "tr.ios.rowStyle"
        static let showPiecesBar = "tr.ios.showPiecesBar"
        static let listBarStyle = "tr.ios.listBarStyle"
        static let useGroupsInList = "tr.ios.useGroupsInList"
        static let statusBarMetric = "tr.ios.statusBarMetric"
        static let removalPromptMode = "tr.ios.removalPromptMode"
        static let suppressedAlerts = "tr.ios.suppressedAlerts"
        static let peerSortOption = "tr.ios.peerSortOption"
        static let peerSortAscending = "tr.ios.peerSortAscending"
        static let showAddOptions = "tr.ios.showAddOptions"
        static let showAddOptionsOnlyWhenManual = "tr.ios.showAddOptionsOnlyWhenManual"
        static let watchFolderEnabled = "tr.ios.watchFolderEnabled"
        static let watchFolderLocation = "tr.ios.watchFolderLocation"
        static let seenWatchedFiles = "tr.ios.seenWatchedFiles"
        static let trashSourceTorrent = "tr.ios.trashSourceTorrent"
        static let backgroundDownloads = "tr.ios.backgroundDownloads"
        static let liveActivities = "tr.ios.liveActivities"
        static let completionNotifications = "tr.ios.completionNotifications"
        static let seedingNotifications = "tr.ios.seedingNotifications"
        static let downloadCompleteSound = "tr.ios.downloadCompleteSound"
        static let seedingCompleteSound = "tr.ios.seedingCompleteSound"
        static let keepScreenAwake = "tr.ios.keepScreenAwake"
        static let removeWhenFinishedSeedingDefault = "tr.ios.removeWhenFinishedSeedingDefault"
        static let removeWhenFinishedSeedingHashes = "tr.ios.removeWhenFinishedSeedingHashes"
        static let removedOnceCopied = "tr.ios.removedOnceCopied"
        static let copyFoldersInDownloads = "tr.ios.copyFoldersInDownloads"
        static let copyFolderBookmarks = "tr.ios.copyFolderBookmarks"
        static let missingCopyFolders = "tr.ios.missingCopyFolders"
        static let updatesTrackersWeekly = "tr.ios.updatesTrackersWeekly"
        static let popularTrackers = "tr.ios.popularTrackers"
        static let trackersUpdatedAt = "tr.ios.trackersUpdatedAt"
        static let badgeIconWithActiveCount = "tr.ios.badgeIconWithActiveCount"
        static let logLevel = "tr.ios.logLevel"
        static let groups = "tr.ios.groups"
        static let groupAssignments = "tr.ios.groupAssignments"
        static let defaultCopyFolder = "tr.ios.defaultCopyFolder"
        static let existingFiles = "tr.ios.existingFiles"
        static let stopsSeedingAfterCopy = "tr.ios.stopSeedingAfterCopy"
        static let showAddOptionsOnlyForSeveralFiles = "tr.ios.showAddOptionsOnlyForSeveralFiles"
        static let showAddOptionsForMagnets = "tr.ios.showAddOptionsForMagnets"
        static let updatesBlocklistWeekly = "tr.ios.updatesBlocklistWeekly"
        static let blocklistUpdatedAt = "tr.ios.blocklistUpdatedAt"
        static let announcesWebInterface = "tr.ios.announcesWebInterface"
        static let usageRules = "tr.ios.usageRules"
        static let sortOption = "tr.ios.sortOption"
        static let sortAscending = "tr.ios.sortAscending"
        static let usageHold = "tr.ios.usageHold"
        static let spaceHold = "tr.ios.spaceHold"
        static let focusRule = "tr.ios.focusRule"
        static let minimumFreeSpace = "tr.ios.minimumFreeSpace"
        static let unfinishedDownloads = "tr.ios.unfinishedDownloads"
        static let unmeasuredDownloads = "tr.ios.unmeasuredDownloads"
        static let ungroupedMagnets = "tr.ios.ungroupedMagnets"
        static let verifiesByDefault = "tr.ios.verifiesByDefault"
    }

    // MARK: - Computed Properties

    var activeTorrentCount: Int {
        counts.running
    }

    var downloadingTorrentCount: Int {
        counts[.downloading]
    }

    var seedingTorrentCount: Int {
        counts[.seeding]
    }

    var completedTorrentCount: Int {
        counts[.completed]
    }

    var pausedTorrentCount: Int {
        counts[.paused]
    }

    /// What the transfers are doing, for when no data moves.
    var activitySummary: String {
        let paused = pausedTorrentCount
        return paused > 0 && activeTorrentCount > 0 ? "\(activityState) • \(String(localized: "\(paused) paused"))" : activityState
    }

    /// The same without the paused count, for when space is short.
    var activityState: String {
        guard counts[.all] > 0 else { return String(localized: "No transfers") }
        guard activeTorrentCount > 0 else { return String(localized: "All paused") }
        // The most promising download speaks for the rest.
        let order: [TransferPhase] = [.finishing, .connecting, .gettingDetails, .nothingArriving, .tryingPeers, .findingPeers, .trackersUnreachable, .noPeersFound, .offline, .checking, .waiting]
        switch order.first(where: counts.phases.contains) {
        case .noPeersFound: return String(localized: "No peers found")
        case let phase?: return phase.label
        case nil: return seedingTorrentCount > 0 ? TransferPhase.seeding.label : String(localized: "Idle")
        }
    }

    /// How many transfers run, with the paused ones counted apart.
    var transferCountSummary: String {
        let paused = pausedTorrentCount
        return paused > 0
            ? String(localized: "\(activeTorrentCount) active, \(paused) paused")
            : String(localized: "\(activeTorrentCount) active")
    }

    var errorTorrentCount: Int {
        counts[.errors]
    }

    var transmissionVersion: String {
        TRSessionBridge.shortVersionString
    }

    var transmissionLongVersion: String {
        TRSessionBridge.longVersionString
    }

    var defaultDownloadDirectoryURL: URL {
        if let testFolder { return testFolder.appending(path: "Downloads", directoryHint: .isDirectory) }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return docs.appendingPathComponent("Downloads", isDirectory: true)
    }

    var defaultWatchDirectoryURL: URL {
        if let testFolder { return testFolder.appending(path: "Watch", directoryHint: .isDirectory) }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return docs.appendingPathComponent("Watch", isDirectory: true)
    }

    var statusBarMetricText: String {
        switch statusBarMetric {
        case .totalRatio:
            String(localized: "Ratio \(TRFormat.ratio(cumulativeStats.ratio))")
        case .sessionRatio:
            String(localized: "Session \(TRFormat.ratio(sessionStats.ratio))")
        case .totalTransfer:
            String(localized: "↓ \(TRFormat.bytes(cumulativeStats.downloadedBytes)) · ↑ \(TRFormat.bytes(cumulativeStats.uploadedBytes))")
        case .sessionTransfer:
            String(localized: "↓ \(TRFormat.bytes(sessionStats.downloadedBytes)) · ↑ \(TRFormat.bytes(sessionStats.uploadedBytes))")
        }
    }

    var hasSuppressedAlerts: Bool { !suppressedAlerts.isEmpty }

    func isAlertSuppressed(_ alert: SuppressibleAlert) -> Bool {
        suppressedAlerts.contains(alert.rawValue)
    }

    func suppressAlert(_ alert: SuppressibleAlert) {
        suppressedAlerts.insert(alert.rawValue)
    }

    func resetAllAlerts() {
        suppressedAlerts.removeAll()
    }

    func shouldPromptBeforeRemoving(_ items: [TorrentItem]) -> Bool {
        switch removalPromptMode {
        case .always: true
        case .activeOnly: items.contains { $0.status.isActive }
        case .downloadingOnly: items.contains { $0.status == .downloading || $0.status == .downloadWait }
        }
    }

    /// Relative path inside Downloads for the local incomplete folder, or `nil` when using the hidden `.incomplete` default.
    var incompleteSubfolder: String? {
        guard !isServer, !settings.incompleteDir.isEmpty else { return nil }
        guard let relative = downloadFolders.path(of: settings.incompleteDir),
              !relative.isEmpty, relative != StorageScan.incompleteFolder else { return nil }
        return relative
    }

    func setIncompleteSubfolder(_ path: String?) {
        guard !isServer else { return }
        if let path, let cleaned = DownloadFolders.cleaned(path), !cleaned.isEmpty,
           let url = downloadFolders.url(for: cleaned) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            editableSettings.incompleteDir = url.path
        } else {
            editableSettings.incompleteDir = defaultDownloadDirectoryURL
                .appendingPathComponent(StorageScan.incompleteFolder, isDirectory: true).path
        }
    }

    var configDirectoryURL: URL {
        if let testFolder { return testFolder.appending(path: "Transmission", directoryHint: .isDirectory) }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport.appendingPathComponent("Transmission", isDirectory: true)
    }

    var filteredTorrents: [TorrentItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = torrents.filter { item in
            guard selectedFilter.includes(item) else { return false }

            // Group filter
            switch groupFilter {
            case .all:
                break
            case .none:
                guard group(for: item) == nil else { return false }
            case .group(let groupID):
                guard torrentGroupAssignments[item.hashString] == groupID else { return false }
            }

            if let label = selectedLabelFilter, !item.labels.contains(label) { return false }

            // Search query
            if !query.isEmpty {
                let nameMatch = item.name.lowercased().contains(query)
                let hashMatch = item.hashString.lowercased().contains(query)
                let trackerMatch = item.trackerHosts.contains { $0.lowercased().contains(query) }
                let labelMatch = item.labels.contains { $0.lowercased().contains(query) }
                guard nameMatch || hashMatch || trackerMatch || labelMatch else { return false }
            }

            return true
        }

        return holdingOrder(of: filtered)
    }

    /// `filteredTorrents` split into sections matching Mac's "Use Groups" view, in group order with ungrouped transfers last.
    var groupedFilteredTorrents: [TransferGroupSection] {
        grouped(filteredTorrents)
    }

    func grouped(_ items: [TorrentItem]) -> [TransferGroupSection] {
        var byGroup: [UUID: [TorrentItem]] = [:]
        var ungrouped: [TorrentItem] = []
        let validIDs = Set(groups.map(\.id))
        for item in items {
            if let id = torrentGroupAssignments[item.hashString], validIDs.contains(id) {
                byGroup[id, default: []].append(item)
            } else {
                ungrouped.append(item)
            }
        }
        var sections: [TransferGroupSection] = []
        for group in groups {
            if let list = byGroup[group.id], !list.isEmpty {
                sections.append(TransferGroupSection(id: group.id.uuidString, group: group, items: list))
            }
        }
        if !ungrouped.isEmpty {
            sections.append(TransferGroupSection(id: "none", group: nil, items: ungrouped))
        }
        return sections
    }

    func deleteGroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
        if groupFilter == .group(id) { groupFilter = .all }
        torrentGroupAssignments = torrentGroupAssignments.filter { $0.value != id }
        feeds.clearGroup(id)
    }

    private func precedes(_ lhs: TorrentItem, _ rhs: TorrentItem) -> Bool {
        func byName() -> Bool {
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
        switch sortOption {
        case .queueOrder: return (lhs.queuePosition, lhs.id) < (rhs.queuePosition, rhs.id)
        case .name: return byName()
        case .state: return lhs.status == rhs.status ? byName() : lhs.status.rawValue > rhs.status.rawValue
        case .progress: return lhs.displayProgress == rhs.displayProgress ? byName() : lhs.displayProgress < rhs.displayProgress
        case .eta:
            let left = lhs.eta >= 0 ? lhs.eta : Int.max
            let right = rhs.eta >= 0 ? rhs.eta : Int.max
            return left == right ? byName() : left < right
        case .activity:
            let (left, right) = (lhs.downloadSpeed + lhs.uploadSpeed, rhs.downloadSpeed + rhs.uploadSpeed)
            return left == right ? byName() : left > right
        case .dateAdded:
            let (left, right) = (lhs.addedDate ?? .distantPast, rhs.addedDate ?? .distantPast)
            return left == right ? byName() : left > right
        case .size: return lhs.totalSize == rhs.totalSize ? byName() : lhs.totalSize > rhs.totalSize
        case .tracker:
            let left = lhs.trackerHosts.first ?? ""
            let right = rhs.trackerHosts.first ?? ""
            if left.isEmpty != right.isEmpty { return !left.isEmpty }
            let order = left.localizedStandardCompare(right)
            return order == .orderedSame ? byName() : order == .orderedAscending
        case .ratio: return lhs.uploadRatio == rhs.uploadRatio ? byName() : lhs.uploadRatio > rhs.uploadRatio
        }
    }

    /// Speeds and progress change every second. Rows change places at most every ten, so they don't move under a finger.
    private func holdingOrder(of filtered: [TorrentItem], at now: Date = .now) -> [TorrentItem] {
        if [.activity, .progress, .ratio, .eta].contains(sortOption) {
            let key = "\(sortOption.rawValue) \(sortAscending)"
            if let held = heldOrder, held.key == key, now.timeIntervalSince(held.since) < 10,
               filtered.allSatisfy({ held.places[$0.id] != nil }) {
                return filtered.sorted { held.places[$0.id]! < held.places[$1.id]! }
            }
            let sorted = filtered.sorted { sortAscending ? precedes($0, $1) : precedes($1, $0) }
            heldOrder = (key, Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1.id, $0) }), now)
            return sorted
        }
        return filtered.sorted { sortAscending ? precedes($0, $1) : precedes($1, $0) }
    }

    // MARK: - Init & Lifecycle

    /// One engine per process: the window, Siri, widgets and background tasks all use this.
    static let shared = TransmissionStore()

    /// - Parameter testFolder: Runs the engine there, apart from the app's own and without watching the connection.
    init(
        demoMode: Bool = {
            #if DEBUG
            ProcessInfo.processInfo.arguments.contains("--ui-testing-demo")
            #else
            false
            #endif
        }(),
        testFolder: URL? = nil,
        defaults: UserDefaults = .standard
    ) {
        server = nil
        self.isDemoMode = demoMode
        self.testFolder = testFolder
        self.defaults = defaults
        finishedCopies = FinishedCopies(defaults: defaults)
        feeds = Feeds(defaults: demoMode ? nil : defaults)
        loadPreferences()
        hasLoadedPreferences = true
        backgroundCoordinator.attach(store: self)

        if demoMode {
            populateDemoFixtures()
            startPolling()
        } else {
            startEngine()
            if testFolder == nil { watchConnection() }
        }
    }

    /// Shows a server. Widgets, rules, background time and everything else about this device stay with `shared`.
    /// - Parameter defaults: Holds what belongs to the server only, such as its groups.
    init(server: Server, password: String, defaults: UserDefaults, onlyDialect: ServerConnection.Dialect? = nil) {
        self.server = server
        isDemoMode = false
        testFolder = nil
        self.defaults = defaults
        finishedCopies = FinishedCopies(defaults: defaults)
        feeds = Feeds(defaults: nil)
        // The list starts out looking as it does for this device.
        for key in [Keys.rowStyle, Keys.showPiecesBar, Keys.listBarStyle, Keys.useGroupsInList, Keys.statusBarMetric, Keys.removalPromptMode, Keys.showAddOptions, Keys.showAddOptionsOnlyForSeveralFiles, Keys.showAddOptionsOnlyWhenManual, Keys.showAddOptionsForMagnets]
        where defaults.object(forKey: key) == nil {
            defaults.set(UserDefaults.standard.object(forKey: key), forKey: key)
        }
        loadPreferences()
        hasLoadedPreferences = true
        let connection = ServerConnection(address: server.address, username: server.username, password: password, onlyDialect: onlyDialect)
        remote = ServerEngine(connection) { [weak self] in
            // A command can fail after another server or this device is shown.
            (self ?? Servers.shared.store).activeAlertMessage = $0.localizedDescription
        }
        startPolling()
    }

    func stopWatchingServer() {
        guard server != nil else { return }
        pollTask?.cancel()
        pollTask = nil
    }

    private func loadPreferences() {
        let ud = defaults
        unfinishedDownloads = Set(ud.stringArray(forKey: Keys.unfinishedDownloads) ?? [])
        unmeasuredDownloads = Set(ud.stringArray(forKey: Keys.unmeasuredDownloads) ?? [])
        ungroupedMagnets = Set(ud.stringArray(forKey: Keys.ungroupedMagnets) ?? [])
        if let raw = ud.object(forKey: Keys.sortOption) as? TransferSort.RawValue, let option = TransferSort(rawValue: raw) {
            sortOption = option
            sortAscending = ud.object(forKey: Keys.sortAscending) as? Bool ?? true
        }
        if let raw = ud.string(forKey: Keys.rowStyle), let style = TransferRowStyle(rawValue: raw) {
            rowStyle = style
        }
        if let raw = ud.string(forKey: Keys.listBarStyle), let style = ListBarStyle(rawValue: raw) {
            listBarStyle = style
        } else if ud.object(forKey: Keys.showPiecesBar) != nil {
            listBarStyle = ud.bool(forKey: Keys.showPiecesBar) ? .pieces : .standard
        }
        useGroupsInList = ud.bool(forKey: Keys.useGroupsInList)
        if let raw = ud.string(forKey: Keys.statusBarMetric), let metric = StatusBarMetric(rawValue: raw) {
            statusBarMetric = metric
        }
        if let raw = ud.string(forKey: Keys.removalPromptMode), let mode = RemovalPromptMode(rawValue: raw) {
            removalPromptMode = mode
        }
        suppressedAlerts = Set(ud.stringArray(forKey: Keys.suppressedAlerts) ?? [])
        if let raw = ud.string(forKey: Keys.peerSortOption), let sort = PeerSortOption(rawValue: raw) {
            peerSortOption = sort
        }
        if ud.object(forKey: Keys.peerSortAscending) != nil {
            peerSortAscending = ud.bool(forKey: Keys.peerSortAscending)
        }
        if ud.object(forKey: Keys.showAddOptions) != nil {
            showAddOptionsSheet = ud.bool(forKey: Keys.showAddOptions)
        }
        if ud.object(forKey: Keys.trashSourceTorrent) != nil {
            trashSourceTorrentAfterAdd = ud.bool(forKey: Keys.trashSourceTorrent)
        }
        showAddOptionsOnlyForSeveralFiles = ud.bool(forKey: Keys.showAddOptionsOnlyForSeveralFiles)
        showAddOptionsOnlyWhenManual = ud.bool(forKey: Keys.showAddOptionsOnlyWhenManual)
        // Until this choice was added, one setting covered both.
        showAddOptionsForMagnets = ud.object(forKey: Keys.showAddOptionsForMagnets) as? Bool ?? showAddOptionsSheet
        watchFolderEnabled = ud.bool(forKey: Keys.watchFolderEnabled)
        if let data = ud.data(forKey: Keys.watchFolderLocation),
           let decoded = try? JSONDecoder().decode(WatchFolderLocation.self, from: data) {
            watchFolderLocation = decoded
        }
        seenWatchedFiles = ud.stringArray(forKey: Keys.seenWatchedFiles) ?? []
        stopsSeedingAfterCopy = ud.bool(forKey: Keys.stopsSeedingAfterCopy)
        updatesBlocklistWeekly = ud.bool(forKey: Keys.updatesBlocklistWeekly)
        blocklistUpdatedAt = ud.object(forKey: Keys.blocklistUpdatedAt) as? Date
        announcesWebInterface = ud.bool(forKey: Keys.announcesWebInterface)
        if let data = ud.data(forKey: Keys.usageRules), let decoded = try? JSONDecoder().decode(UsageRules.self, from: data) {
            usageRules = decoded
        }
        if let data = ud.data(forKey: Keys.usageHold), let decoded = try? JSONDecoder().decode(UsageHold.self, from: data) {
            usageHold = decoded
        }
        if let data = ud.data(forKey: Keys.spaceHold), let decoded = try? JSONDecoder().decode(UsageHold.self, from: data) {
            spaceHold = decoded
        }
        minimumFreeSpace = UInt64(max(0, ud.integer(forKey: Keys.minimumFreeSpace)))
        // Until the free space is known again, downloads that waited for some still do.
        spaceFloor = SpaceFloor(isLow: !spaceHold.paused.isEmpty)
        if let data = ud.data(forKey: Keys.focusRule), let decoded = try? JSONDecoder().decode(FocusRule.self, from: data) {
            focusRule = decoded
        }
        if ud.object(forKey: Keys.backgroundDownloads) != nil {
            backgroundDownloadsEnabled = ud.bool(forKey: Keys.backgroundDownloads)
        }
        if ud.object(forKey: Keys.liveActivities) != nil {
            liveActivitiesEnabled = ud.bool(forKey: Keys.liveActivities)
        }
        if ud.object(forKey: Keys.completionNotifications) != nil {
            completionNotificationsEnabled = ud.bool(forKey: Keys.completionNotifications)
        }
        seedingNotificationsEnabled = ud.bool(forKey: Keys.seedingNotifications)
        if let raw = ud.string(forKey: Keys.downloadCompleteSound), let sound = CompletionSound(rawValue: raw) {
            downloadCompleteSound = sound
        }
        if let raw = ud.string(forKey: Keys.seedingCompleteSound), let sound = CompletionSound(rawValue: raw) {
            seedingCompleteSound = sound
        }
        if ud.object(forKey: Keys.keepScreenAwake) != nil {
            keepScreenAwakeWhileActive = ud.bool(forKey: Keys.keepScreenAwake)
        }
        if ud.object(forKey: Keys.removeWhenFinishedSeedingDefault) != nil {
            removeWhenFinishedSeedingDefault = ud.bool(forKey: Keys.removeWhenFinishedSeedingDefault)
        }
        if ud.object(forKey: Keys.badgeIconWithActiveCount) != nil {
            badgeIconWithActiveCount = ud.bool(forKey: Keys.badgeIconWithActiveCount)
        }
        if let hashes = ud.stringArray(forKey: Keys.removeWhenFinishedSeedingHashes) {
            removeWhenFinishedSeedingHashes = Set(hashes)
        }
        removedOnceCopied = Set(ud.stringArray(forKey: Keys.removedOnceCopied) ?? [])
        updatesTrackersWeekly = ud.bool(forKey: Keys.updatesTrackersWeekly)
        if ud.object(forKey: Keys.logLevel) != nil, let lvl = LogSeverity(rawValue: ud.integer(forKey: Keys.logLevel)) {
            logLevel = lvl
        }
        if let data = ud.data(forKey: Keys.groups), let decoded = try? JSONDecoder().decode([TransferGroup].self, from: data) {
            groups = decoded
        } else {
            // The Mac app starts with the same seven.
            groups = [.red, .orange, .yellow, .green, .blue, .purple, .gray].map { (color: GroupColorPreset) in
                TransferGroup(name: color.title, colorPreset: color)
            }
        }
        if let data = ud.data(forKey: Keys.groupAssignments),
           let decoded = try? JSONDecoder().decode([String: UUID].self, from: data) {
            torrentGroupAssignments = decoded
        }
        if let data = ud.data(forKey: Keys.existingFiles), let decoded = try? JSONDecoder().decode(ExistingFiles.self, from: data) {
            existingFiles = decoded
        }
        if let data = ud.data(forKey: Keys.defaultCopyFolder) {
            defaultCopyFolder = try? JSONDecoder().decode(CopyFolder.self, from: data)
        }
        Task {
            guard let folder = defaultCopyFolder, let renewed = await folder.renewedIfStale(),
                  defaultCopyFolder == folder else { return }
            defaultCopyFolder = renewed
        }
    }

    private func saveGroups() {
        guard !isDemoMode else { return }
        if let data = try? JSONEncoder().encode(groups) {
            defaults.set(data, forKey: Keys.groups)
        }
    }

    private func saveGroupAssignments() {
        if let data = try? JSONEncoder().encode(torrentGroupAssignments) {
            defaults.set(data, forKey: Keys.groupAssignments)
        }
    }

    private func startEngine() {
        let sessionBridge = TRSessionBridge(
            configDir: configDirectoryURL.path,
            downloadDir: defaultDownloadDirectoryURL.path
        )

        sessionBridge.onTorrentCompleted = { [weak self] torrentId, completeness, wasRunning in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshSnapshot()
                guard completeness != .leech else { return }
                guard let item = self.torrents.first(where: { $0.id == torrentId }) else { return }
                let ranBefore = self.unfinishedDownloads.remove(item.hashString) != nil
                if wasRunning || ranBefore { self.postCompletionNotification(for: item) }
            }
        }

        sessionBridge.onMetadataRetrieved = { [weak self] torrentId in
            Task { @MainActor [weak self] in
                self?.refreshSnapshot()
                self?.didLearnName(of: torrentId)
                self?.groupByRules(torrentId, isNew: false)
            }
        }

        sessionBridge.onKeptApart = { [weak self] torrentId, use in
            MainActor.assumeIsolated { self?.didKeepApart(torrentId, use: use) }
        }

        sessionBridge.onExistingFilesChecked = { [weak self] torrentId, percent in
            MainActor.assumeIsolated { self?.didCheckExistingFiles(of: torrentId, percent: percent) }
        }

        sessionBridge.onRatioLimitHit = { [weak self] torrentId in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handleFinishedSeeding(torrentId: torrentId)
            }
        }

        sessionBridge.onIdleLimitHit = { [weak self] torrentId in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handleFinishedSeeding(torrentId: torrentId)
            }
        }

        sessionBridge.onAltSpeedChanged = { [weak self] active, byHand in
            Task { @MainActor [weak self] in
                // The app has already noted its own changes, so this one came through Remote Access.
                if byHand, !active, self?.settings.altSpeedEnabled == true { self?.usageHold.speedLimitTurnedOffByHand() }
                self?.settings.altSpeedEnabled = active
                self?.syncSystemIntegrations()
            }
        }

        sessionBridge.onAddedRemotely = { [weak self] torrentId in
            MainActor.assumeIsolated { self?.didAddRemotely(torrentId) }
        }

        sessionBridge.onRPCChanged = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // The web client may have changed a setting, and the next edit here writes all of them.
                if let bridge = self.bridge, self.settingsWork == nil {
                    let current = SessionSettingsModel(snapshot: bridge.sessionSettings())
                    if self.settings.altSpeedEnabled && !current.altSpeedEnabled { self.usageHold.speedLimitTurnedOffByHand() }
                    self.settings = current
                }
                self.refreshSnapshot()
                self.forgetQuestionsOfRunningTransfers()
            }
        }

        sessionBridge.setLogLevel(TRLogLevel(rawValue: logLevel.rawValue) ?? .info)
        sessionBridge.setBlocksRPCStart(waitsForVPN)
        // Nobody knows yet whether there is a VPN, and the engine starts saved transfers while it loads them.
        let started: Bool
        if usageRules.requiresVPN, let running = sessionBridge.startWithTransfersPaused() {
            usageHold.hold(running)
            started = true
        } else {
            started = !usageRules.requiresVPN && sessionBridge.start()
        }
        guard started else {
            activeAlertMessage = String(localized: "Failed to initialize libtransmission session.")
            return
        }

        self.bridge = sessionBridge
        let logFolder = URL(filePath: sessionBridge.configDir, directoryHint: .isDirectory)
        Task { await loadSavedLog(in: logFolder) }
        self.settings = SessionSettingsModel(snapshot: sessionBridge.sessionSettings())
        // Earlier versions saved this as off without anyone choosing it.
        if !defaults.bool(forKey: Keys.verifiesByDefault) {
            defaults.set(true, forKey: Keys.verifiesByDefault)
            editableSettings.verifyOnCompletion = true
        }
        announceWebInterface()
        let unfinished = unfinishedDownloads
        refreshSnapshot()
        unfinishedDownloads.formIntersection(torrents.filter { !$0.isComplete }.map(\.hashString))
        for item in torrents where item.isComplete && unfinished.contains(item.hashString) {
            postCompletionNotification(for: item)
        }
        resumeExistingFilesChecks()
        Task { await noteCopyFoldersInDownloads() }
        configureWatchFolder()
        startPolling()
    }

    func configureWatchFolder() {
        guard !isDemoMode, !isServer else { return }
        guard watchFolderEnabled else {
            watchMonitor.stop()
            return
        }
        if case .builtIn = watchFolderLocation {
            watchMonitor.startWatching(url: defaultWatchDirectoryURL) { [weak self] in
                self?.scanWatchFolder()
            }
        } else {
            watchMonitor.stop()
        }
        scanWatchFolder()
    }

    func scanWatchFolder() {
        guard !isDemoMode, !isServer, watchFolderEnabled else { return }
        lastWatchScan = .now
        opening { store in
            guard store.watchFolderEnabled else { return }
            let location = store.watchFolderLocation
            let builtIn = store.defaultWatchDirectoryURL
            let seen = Set(store.seenWatchedFiles)
            let files = await WatchFolderMonitor.scan(location: location, builtInURL: builtIn, seen: seen)
            guard store.watchFolderEnabled else { return }
            var seenNow = Set(store.seenWatchedFiles)
            for file in files where !seenNow.contains(file.fingerprint) {
                // Skip recording a fingerprint if the file isn't a valid torrent yet (e.g. still being written).
                guard (try? TRSessionBridge.inspectTorrentData(file.data)) != nil else { continue }
                seenNow.insert(file.fingerprint)
                store.seenWatchedFiles.append(file.fingerprint)
                store.prepareAddTorrentData(
                    file.data,
                    sourceURL: file.url,
                    watchFolder: file.externalFolder,
                    asks: true,
                    manual: false
                )
            }
        }
    }

    func saveSessionState() {
        // What waits here would be lost if iOS ends the app.
        let pending = waitingSettings
        waitingSettings = nil
        let version = settingsVersion
        if let bridge, let pending {
            bridge.applySessionSettings(pending.toSnapshot(), version: version)
        } else if let bridge, settingsWork != nil {
            bridge.applySessionSettings(settings.toSnapshot(), version: version)
        } else {
            bridge?.saveSettings()
        }
        bridge?.saveTransfers()
        lastStateSave = .now
    }

    func shutdownEngine() {
        watchMonitor.stop()
        pollTask?.cancel()
        pollTask = nil
        liveActivity.endAll()
        bridge?.stop(withTimeout: 3.0)
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                guard let pause = self?.timeBetweenPolls else { break }
                try? await Task.sleep(for: pause)
            }
        }
    }

    /// Nothing moves while every transfer is paused, and in the background there is nobody to see each second.
    private var timeBetweenPolls: Duration {
        if isDemoMode { return .seconds(1) }
        if server != nil { return .seconds(counts.running == 0 || serverProblem != nil ? 5 : 2) }
        if counts.running == 0 { return .seconds(3) }
        return UIApplication.shared.applicationState == .background ? .seconds(2) : .seconds(1)
    }

    /// Runs commands for many transfers with one refresh at the end.
    func together(_ commands: () -> Void) {
        commandsTogether += 1
        commands()
        commandsTogether -= 1
        refreshSnapshot()
    }

    /// What the store wants to know from the engine besides the transfers themselves.
    private struct EngineQuestion: Sendable {
        var searchingIDs: [Int] = []
        var checkedHashes: [String] = []
        /// The pieces the list shows already, or `nil` when it shows none.
        var knownPieces: [Int: UInt64]?
        /// The availability bars the list shows already, or `nil` when it shows none.
        var knownAvailability: [Int: String]?
        /// Where to look for free space, if it matters now.
        var folders: DownloadFolders?
    }

    /// What the engine says at one moment.
    private struct EngineAnswer: Sendable {
        var torrents: [TorrentItem] = []
        var trackers: [Int: [TorrentTrackerItem]] = [:]
        var checks: [String: Double] = [:]
        var pieces: [Int: ListPieces] = [:]
        var availability: [Int: ListAvailability] = [:]
        var sessionStats = SessionStatsModel()
        var cumulativeStats = SessionStatsModel()
        var portForwardingState = TRPortForwardingState.unmapped
        var log: [LogEntryItem] = []
        var freeSpace: UInt64?
    }

    private nonisolated static func ask(_ bridge: TRSessionBridge, _ question: EngineQuestion) -> EngineAnswer {
        var answer = EngineAnswer()
        answer.torrents = bridge.allTorrents().map { TorrentItem(snapshot: $0) }
        for id in question.searchingIDs { answer.trackers[id] = bridge.trackers(forTorrentId: id).map { TorrentTrackerItem(snapshot: $0) } }
        for hash in question.checkedHashes { answer.checks[hash] = max(0, bridge.progress(ofExistingFilesCheck: hash)) }
        if let known = question.knownPieces {
            for item in answer.torrents where item.hasMetadata && known[item.id] != item.doneBytes {
                let cells = bridge.pieceCompletenessValues(forTorrentId: item.id, cellCount: ListPieces.cellCount)
                answer.pieces[item.id] = ListPieces(bytes: item.doneBytes, cells: cells)
            }
        }
        if let known = question.knownAvailability {
            for item in answer.torrents where item.hasMetadata {
                let key = "\(item.doneBytes)|\(item.peersConnected)"
                if known[item.id] != key {
                    let cells = bridge.pieceAvailabilityValues(forTorrentId: item.id, cellCount: ListAvailability.cellCount)
                    answer.availability[item.id] = ListAvailability(stateKey: key, cells: cells)
                }
            }
        }
        answer.sessionStats = SessionStatsModel(snapshot: bridge.sessionStats())
        answer.cumulativeStats = SessionStatsModel(snapshot: bridge.cumulativeStats())
        answer.portForwardingState = bridge.portForwardingState()
        answer.freeSpace = question.folders?.freeSpace
        answer.log = bridge.drainLogMessages().map { LogEntryItem(snapshot: $0) }
        return answer
    }

    @concurrent
    private static func askInBackground(_ bridge: TRSessionBridge, _ question: EngineQuestion) async -> EngineAnswer {
        ask(bridge, question)
    }

    private func question(at now: Date = .now) -> EngineQuestion {
        EngineQuestion(
            searchingIDs: searchStarts.filter { now.timeIntervalSince($0.value) >= 58 }.map(\.key),
            checkedHashes: existingFiles.steps.compactMap { hash, step in if case .checking = step { hash } else { nil } }
        )
    }

    /// The regular look at the engine. A busy engine can take a while to answer, so the main thread doesn't wait for it.
    private func poll() async {
        if let remote { return await poll(remote) }
        guard !isDemoMode, let bridge else {
            refreshSnapshot()
            return
        }
        var question = question()
        if minimumFreeSpace > 0, counts[.downloading] > 0 || !spaceHold.paused.isEmpty { question.folders = downloadFolders }
        if listBarStyle == .pieces { question.knownPieces = listPieces.mapValues(\.bytes) }
        if listBarStyle == .availability { question.knownAvailability = listAvailability.mapValues(\.stateKey) }
        let asked = changeCount
        let answer = await Self.askInBackground(bridge, question)
        if !answer.log.isEmpty { log(answer.log) }
        // A command has run since, so this answer is older than what is shown.
        guard asked == changeCount else { return }
        take(answer)

        let ids = Set(answer.torrents.map(\.id))
        var pieces = listBarStyle == .pieces ? listPieces.filter { ids.contains($0.key) } : [:]
        pieces.merge(answer.pieces) { $1 }
        if pieces != listPieces { listPieces = pieces }

        var avail = listBarStyle == .availability ? listAvailability.filter { ids.contains($0.key) } : [:]
        avail.merge(answer.availability) { $1 }
        if avail != listAvailability { listAvailability = avail }

        if watchFolderEnabled,
           UIApplication.shared.applicationState != .background,
           !watchMonitor.isWatching,
           Date.now.timeIntervalSince(lastWatchScan) >= 15 {
            scanWatchFolder()
        }
    }

    private func poll(_ remote: ServerEngine) async {
        guard UIApplication.shared.applicationState != .background else { return }
        let asked = changeCount
        do {
            await remote.finish()
            let answer = try await remote.connection.overview()
            guard asked == changeCount, !Task.isCancelled else { return }
            hasReachedServer = true
            serverProblem = nil
            serverVersion = answer.version
            serverRPCVersion = answer.rpcVersion
            serverFreeSpace = answer.freeSpace
            serverSettings = answer.settings
            if settingsWork == nil, settings != answer.settings { settings = answer.settings }
            if answer.torrents != torrents {
                torrents = answer.torrents
                noteLabels()
            }
            if answer.sessionStats != sessionStats { sessionStats = answer.sessionStats }
            if answer.cumulativeStats != cumulativeStats { cumulativeStats = answer.cumulativeStats }
            recordSpeeds(at: .now)
            let offers = offersWaitingForServer
            offersWaitingForServer = []
            for offer in offers { self.offer(offer.pending, asks: offer.asks, manual: offer.manual) }

            let ids = Set(answer.torrents.map(\.id))
            if listBarStyle == .pieces {
                let changed = answer.torrents.filter { $0.hasMetadata && listPieces[$0.id]?.bytes != $0.doneBytes }
                let cells = try await remote.connection.pieces(of: changed.map(\.id), cellCount: ListPieces.cellCount)
                guard !Task.isCancelled else { return }
                var pieces = listPieces
                for item in changed { pieces[item.id] = cells[item.id].map { ListPieces(bytes: item.doneBytes, cells: $0) } }
                pieces = pieces.filter { ids.contains($0.key) }
                if pieces != listPieces { listPieces = pieces }
            } else if !listPieces.isEmpty {
                listPieces = [:]
            }

            if listBarStyle == .availability {
                let changed = answer.torrents.filter { item in
                    item.hasMetadata && listAvailability[item.id]?.stateKey != "\(item.doneBytes)|\(item.peersConnected)"
                }
                let cells = try await remote.connection.availability(of: changed.map(\.id), cellCount: ListAvailability.cellCount)
                guard !Task.isCancelled else { return }
                var avail = listAvailability
                for item in changed {
                    let key = "\(item.doneBytes)|\(item.peersConnected)"
                    avail[item.id] = cells[item.id].map { ListAvailability(stateKey: key, cells: $0) }
                }
                avail = avail.filter { ids.contains($0.key) }
                if avail != listAvailability { listAvailability = avail }
            } else if !listAvailability.isEmpty {
                listAvailability = [:]
            }
        } catch {
            guard !Task.isCancelled, (error as? URLError)?.code != .cancelled else { return }
            serverProblem = error.localizedDescription
        }
    }

    /// Reads the transfers at once, so a command shows its effect.
    func refreshSnapshot() {
        guard commandsTogether == 0 else { return }
        changeCount += 1
        if isDemoMode {
            tickDemoTelemetry()
            syncSystemIntegrations()
            return
        }

        // The next look at the server waits for the commands it was given.
        if server != nil { return startPolling() }
        guard let bridge else { return }

        let answer = Self.ask(bridge, question())
        if !answer.log.isEmpty { log(answer.log) }
        take(answer)
    }

    private func take(_ answer: EngineAnswer) {
        let now = Date()
        var items = noteSearches(in: answer, at: now)
        for item in Self.failedDownloads(in: items, since: torrents) { postFailureNotification(for: item) }
        noteWhatStartsWhenChecked(items)
        unfinishedDownloads.formUnion(items.filter { $0.status == .downloading }.map(\.hashString))
        applyUsageRules(to: &items)
        keepSpaceFree(answer.freeSpace, &items)
        let changed = items != torrents
        let wasIdle = counts.running == 0
        if changed {
            torrents = items
            noteLabels()
        }
        if wasIdle && counts.running > 0 { startPolling() }
        warnAboutSpace()
        if answer.sessionStats != sessionStats { sessionStats = answer.sessionStats }
        if answer.cumulativeStats != cumulativeStats { cumulativeStats = answer.cumulativeStats }
        if answer.portForwardingState != portForwardingState { portForwardingState = answer.portForwardingState }
        recordSpeeds(at: now)

        // iOS can end the app without warning, and what the engine hasn't noted by then is downloaded again.
        // By itself, it notes the progress only every six minutes.
        if counts.running > 0, now.timeIntervalSince(lastProgressSave) >= 30 {
            lastProgressSave = now
            bridge?.saveTransfersInBackground()
        }

        copyFinishedDownloads()
        removeOnceCopied()
        updateBlocklistIfDue()
        updateTrackersIfDue()
        syncSystemIntegrations(changed: changed)
        updateIdleTimer()
        updateAppBadge()
    }

    /// Every command refreshes too, so this keeps the graphs at one point a second.
    private func recordSpeeds(at now: Date) {
        if let last = globalSpeedHistory.last?.timestamp, abs(now.timeIntervalSince(last)) < 0.9 { return }
        func adding(_ sample: SpeedSample, to samples: [SpeedSample]) -> [SpeedSample] {
            samples.suffix(maxHistorySamples - 1) + [sample]
        }
        let isGlobalIdle = totalDownloadSpeed == 0 && totalUploadSpeed == 0
        if !isGlobalIdle || globalSpeedHistory.isEmpty || globalSpeedHistory.contains(where: { $0.downloadBytesPerSec > 0 || $0.uploadBytesPerSec > 0 }) {
            globalSpeedHistory = adding(
                SpeedSample(timestamp: now, downloadBytesPerSec: totalDownloadSpeed, uploadBytesPerSec: totalUploadSpeed), to: globalSpeedHistory
            )
        }
        // Only what moves, or did a moment ago, has a graph.
        var histories: [Int: [SpeedSample]] = [:]
        for item in torrents {
            let earlier = torrentSpeedHistory[item.id] ?? []
            let moves = item.downloadSpeed > 0 || item.uploadSpeed > 0
            guard moves || earlier.contains(where: { $0.downloadBytesPerSec > 0 || $0.uploadBytesPerSec > 0 }) else { continue }
            let sample = SpeedSample(timestamp: now, downloadBytesPerSec: item.downloadSpeed, uploadBytesPerSec: item.uploadSpeed)
            histories[item.id] = adding(sample, to: earlier)
        }
        if histories != torrentSpeedHistory { torrentSpeedHistory = histories }
    }

    private func log(_ new: [LogEntryItem]) {
        // Without a router that forwards ports, the engine reports the same two states every few seconds.
        let entries = new.filter { entry in
            // It says this at every start, also when Remote Access is off and nothing is served.
            if !settings.rpcEnabled, entry.message.hasPrefix("Serving RPC and Web requests from")
                || entry.message.hasSuffix("to host whitelist") { return false }
            guard entry.name.hasPrefix("port-forwarding") else { return true }
            defer { portMessages[entry.message] = entry.timestamp }
            return entry.timestamp.timeIntervalSince(portMessages[entry.message] ?? .distantPast) > 60
        }
        logEntries.append(contentsOf: entries)
        if logEntries.count > maxLogEntries {
            logEntries.removeFirst(logEntries.count - maxLogEntries)
        }
        if let savedLog {
            Task { await savedLog.append(entries) }
        } else {
            unsavedLog += entries
        }
    }

    /// Adds what the app itself did to the engine's log, such as asking iOS for background time.
    func note(_ message: String, about part: String) {
        log([LogEntryItem(level: .info, name: part, message: message)])
    }

    func loadSavedLog(in folder: URL) async {
        let saved = SavedLog(folder: folder)
        let earlier = await saved.last(maxLogEntries)
        logEntries.insert(contentsOf: earlier.suffix(max(0, maxLogEntries - logEntries.count)), at: 0)
        // Nothing can be logged between these two, so no line is lost or saved twice.
        savedLog = saved
        let unsaved = unsavedLog
        unsavedLog = []
        await saved.append(unsaved)
    }

    private func watchConnection() {
        connection.pathUpdateHandler = { [weak self] path in
            let isOnline = path.status != .unsatisfied
            let conditions = UsageRules.conditions(
                expensive: path.isExpensive, constrained: path.isConstrained,
                cellular: path.usesInterfaceType(.cellular), vpn: path.usesVPN
            )
            Task { @MainActor in
                guard let self else { return }
                let isBack = isOnline && !self.isOnline
                self.connectionChanged(isOnline: isOnline, conditions: conditions)
                if isBack && !self.wasInBackground { Servers.shared.store.addSharedLinks() }
            }
        }
        connection.start(queue: .global(qos: .utility))
        // The Focus can have changed while the app wasn't running. Asking throws when none applies.
        Task { focusRule = try? await TransferFocusFilter.current.rule }
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange).map({ _ in () }) {
                self?.refreshSnapshot()
            }
        }
        SharedLinks.whenOneArrives {
            // Side by side on an iPad, the app is open already and would not look again.
            if UIApplication.shared.applicationState != .background { Servers.shared.store.addSharedLinks() }
        }
    }

    func connectionChanged(isOnline: Bool, conditions: Set<UsageRules.Condition>) {
        self.isOnline = isOnline
        guard isOnline, connectionConditions != conditions else { return }
        connectionConditions = conditions
        syncRPCStartBlock()
        // Nothing should be sent outside a VPN until the next regular look.
        if usageRules.requiresVPN {
            note(conditions.contains(.noVPN) ? "No VPN found" : "VPN found", about: "usage")
            refreshSnapshot()
        }
    }

    private func syncRPCStartBlock() {
        bridge?.setBlocksRPCStart(waitsForVPN)
    }

    /// Whether no transfer may start because the VPN is missing or nobody knows yet.
    private var waitsForVPN: Bool {
        usageRules.requiresVPN && connectionConditions?.contains(.noVPN) ?? true
    }

    /// Why transfers wait, for the note above the list.
    var holdReason: UsageRules.Condition? {
        pausingCondition ?? (spaceFloor.isLow ? .lowSpace : nil)
    }

    private func chosenByHand(_ hashes: [String]) {
        usageHold.resumedOrPausedByHand(hashes)
        spaceHold.resumedOrPausedByHand(hashes)
    }

    /// Pauses downloads before the device is full. Seeding needs no space and goes on.
    private func keepSpaceFree(_ free: UInt64?, _ items: inout [TorrentItem]) {
        let wasLow = spaceFloor.isLow
        var floor = spaceFloor
        floor.update(free: testFreeSpace ?? free, keeping: minimumFreeSpace)
        if floor.isLow != wasLow { spaceFloor = floor }
        // As with the other rules, resuming before the connection is known could start downloads on cellular.
        guard floor.isLow || !spaceHold.paused.isEmpty && connectionConditions != nil else { return }

        let downloading = items.filter { [.downloading, .downloadWait].contains($0.status) }
        var hold = spaceHold
        let changes = hold.apply(floor.isLow ? .pause : .proceed, running: Set(downloading.map(\.hashString)), speedLimitIsOn: false)
        spaceHold = hold
        pause(downloading.filter { changes.pause.contains($0.hashString) })
        resume(items.filter { changes.resume.contains($0.hashString) && !usageHold.paused.contains($0.hashString) })
        guard floor.isLow else { return }
        for index in items.indices where hold.paused.contains(items[index].hashString) { items[index].heldBy = .lowSpace }
        if !wasLow, !changes.pause.isEmpty { note(UsageRules.Condition.lowSpace.pausedTitle, about: "usage") }
    }

    private func noteWhatStartsWhenChecked(_ items: [TorrentItem]) {
        let before = Dictionary(torrents.map { ($0.hashString, $0.status) }) { $1 }
        for item in items {
            if item.status.isTransferring {
                startsWhenChecked.insert(item.hashString)
            } else if item.status == .stopped, before[item.hashString]?.isActive == true {
                startsWhenChecked.remove(item.hashString)
            }
        }
    }

    /// The engine would start these after their check, before the app could stop them. They are checked again and stay paused.
    private func holdForVPNAfterCheck(_ items: [TorrentItem]) {
        let starting = items.filter {
            [.checking, .checkWait].contains($0.status) && startsWhenChecked.contains($0.hashString)
                && existingFiles.place(of: $0.hashString) == nil
        }
        guard !starting.isEmpty else { return }
        usageHold.hold(starting.map(\.hashString))
        pause(starting)
        for item in starting { bridge?.verifyTorrent(item.id) }
    }

    /// Starts what a rule had paused, unless another rule has to hold it now.
    private func resume(_ items: [TorrentItem]) {
        // One that is compared with files that were there before starts after that, or when its question is answered.
        let items = items.filter { existingFiles.place(of: $0.hashString) == nil }
        guard !items.isEmpty else { return }
        if waitsForVPN {
            usageHold.hold(items.map(\.hashString))
            return
        }
        startsWhenChecked.formUnion(items.map(\.hashString))
        items.map(\.id).forEach(backgroundCoordinator.userDidStartTransfer)
        bridge?.startTorrents(items.map(\.id) as [NSNumber])
    }

    /// Leaves transfers paused until the VPN is back, and says so.
    /// - Returns: Whether they have to wait.
    private func holdForVPN(_ ids: [Int]) -> Bool {
        guard waitsForVPN, !ids.isEmpty else { return false }
        let held = Set(ids)
        usageHold.hold(torrents.filter { held.contains($0.id) }.map(\.hashString))
        activeAlertMessage = UsageRules.Condition.noVPN.pausedAdvice
        refreshSnapshot()
        return true
    }

    /// Pauses, slows down or continues transfers when the connection or the power mode changes.
    private func applyUsageRules(to items: inout [TorrentItem]) {
        var conditions = connectionConditions ?? []
        if testLowPowerMode ?? ProcessInfo.processInfo.isLowPowerModeEnabled { conditions.insert(.lowPowerMode) }
        if waitsForVPN { conditions.insert(.noVPN) }
        var rules = usageRules
        if let focusRule {
            conditions.insert(.focus)
            rules[.focus] = focusRule.action
        }
        let rule = rules.current(in: conditions)
        // At launch the connection is not known yet, and resuming now could start transfers on cellular.
        let hasConnectionRules = [.cellular, .hotspot, .lowDataMode, .noVPN].contains { usageRules[$0] != .proceed }
        guard connectionConditions != nil || !hasConnectionRules || rule?.action == .pause || rule != nil && usageHold.paused.isEmpty else { return }
        let pausing = rule?.action == .pause ? rule?.because : nil
        if pausing != pausingCondition { pausingCondition = pausing }
        if pausing == .noVPN { holdForVPNAfterCheck(items) }

        let keepsHighPriority = pausing == .focus && focusRule?.keepsHighPriority == true
        let running = items.filter {
            [.downloading, .downloadWait, .seeding, .seedWait].contains($0.status) && !(keepsHighPriority && $0.priority == .high)
        }
        var hold = usageHold
        let changes = hold.apply(
            rule?.action ?? .proceed, running: Set(running.map(\.hashString)),
            speedLimitIsOn: settings.altSpeedEnabled, speedLimitIsScheduled: settings.speedLimitIsScheduled(at: .now),
            allowsExceptions: pausing?.allowsExceptions ?? true
        )
        usageHold = hold
        pause(items.filter { changes.pause.contains($0.hashString) })
        resume(items.filter { changes.resume.contains($0.hashString) && !spaceHold.paused.contains($0.hashString) })
        if let isOn = changes.speedLimit { setSpeedLimitMode(isOn, byHand: false) }
        if let pausingCondition {
            for index in items.indices where hold.paused.contains(items[index].hashString) {
                items[index].heldBy = pausingCondition
            }
        }
        if let rule, changes != UsageHold.Changes(), rule.action == .slowDown || !changes.pause.isEmpty {
            note(rule.action == .pause
                ? String(localized: "Transfers paused: \(rule.because.title)", comment: "The variable is such as On Cellular Data.")
                : String(localized: "Transfers slowed down: \(rule.because.title)", comment: "The variable is such as On Cellular Data."),
                about: "usage")
        }
    }

    /// The options sheet warns before adding. This covers downloads that skipped it or had no size yet.
    private func warnAboutSpace() {
        guard !unmeasuredDownloads.isEmpty, activeAlertMessage == nil,
              let item = torrents.first(where: { $0.hasMetadata && unmeasuredDownloads.contains($0.hashString) }) else { return }
        unmeasuredDownloads.remove(item.hashString)
        guard let free = testFreeSpace ?? downloadFolders.freeSpace, item.leftUntilDone > free else { return }
        activeAlertMessage = String(
            localized: "\"\(item.name)\" needs \(TRFormat.bytes(item.leftUntilDone)), but only \(TRFormat.bytes(free)) is free. Free some space, or choose fewer files. The transfer stops when the space runs out.",
            comment: "The name of a download, the space it still needs, then the free space.")
    }

    /// All at once, because the engine can hold its lock for a while each time.
    private func pause(_ items: [TorrentItem]) {
        guard !items.isEmpty else { return }
        startsWhenChecked.subtract(items.map(\.hashString))
        bridge?.stopTorrents(items.map { NSNumber(value: $0.id) })
    }

    private func noteLabels() {
        let current = Set(torrents.flatMap(\.labels)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if current != labels { labels = current }
        // Its last transfer is gone, and so is the way to turn it off.
        if let label = selectedLabelFilter, !current.contains(label) { selectedLabelFilter = nil }
    }

    /// Marks downloads that have looked for a minute without finding anyone.
    private func noteSearches(in answer: EngineAnswer, at now: Date) -> [TorrentItem] {
        let items = answer.torrents
        var searches: [Int: Date] = [:]
        let quiet = arrivals.quiet(in: items, at: now)
        let marked = items.map { item in
            var item = item
            item.isQuiet = quiet.contains(item.id)
            item.awaitsFileChoice = existingFiles.isAsked(item.hashString)
            if let copy = finishedCopies.finishedCopy(of: item.hashString), copy.transferSize == item.sizeWhenDone {
                item.copiedTo = copy.folder.name
            }
            item.existingFilesProgress = answer.checks[item.hashString]
            guard item.status == .downloading, item.peersConnected == 0, item.webSeedsSendingToUs == 0 else { return item }
            let start = searchStarts[item.id] ?? now
            searches[item.id] = start
            if now.timeIntervalSince(start) >= 60, let trackers = answer.trackers[item.id] {
                item.searchResult = SearchResult(isOnline: isOnline, peersKnown: item.peersKnown, trackers: trackers)
            }
            return item
        }
        searchStarts = searches
        return marked
    }

    private func handleFinishedSeeding(torrentId: Int) {
        refreshSnapshot()
        guard let item = torrents.first(where: { $0.id == torrentId }) else { return }
        postSeedingCompleteNotification(for: item)
        guard shouldRemoveWhenFinishedSeeding(for: item) else { return }
        if finishedCopies.folder(for: item.hashString) == nil {
            removeTorrent(torrentId, deleteLocalData: false)
        } else {
            removedOnceCopied.insert(item.hashString)
        }
    }

    /// Removing a transfer gives up its copy, so one that still waits for it stays in the list until then.
    private func removeOnceCopied() {
        guard !removedOnceCopied.isEmpty else { return }
        for item in torrents where removedOnceCopied.contains(item.hashString) && finishedCopies.folder(for: item.hashString) == nil {
            removedOnceCopied.remove(item.hashString)
            if item.status == .stopped, shouldRemoveWhenFinishedSeeding(for: item) { removeTorrent(item.id, deleteLocalData: false) }
        }
    }

    func shouldRemoveWhenFinishedSeeding(for item: TorrentItem) -> Bool {
        removeWhenFinishedSeedingHashes.contains(item.hashString)
    }

    func setRemoveWhenFinishedSeeding(_ enabled: Bool, for item: TorrentItem) {
        if enabled {
            removeWhenFinishedSeedingHashes.insert(item.hashString)
        } else {
            removeWhenFinishedSeedingHashes.remove(item.hashString)
        }
    }

    private func updateAppBadge() {
        guard server == nil else { return }
        let count = badgeIconWithActiveCount ? downloadingTorrentCount : 0
        guard count != badgeCount else { return }
        badgeCount = count
        Task {
            try? await UNUserNotificationCenter.current().setBadgeCount(count)
        }
    }

    /// - Parameter changed: Whether any transfer is different from the last time.
    private func syncSystemIntegrations(changed: Bool = true) {
        guard server == nil else { return }
        if changed || widgetsAreBehind { publishSnapshot() }
        if !isDemoMode, changed || spotlight.isBehind { spotlight.sync(torrents) }
        syncLiveActivity()
        backgroundCoordinator.ensureContinuedProcessingIfNeeded(
            enabled: backgroundDownloadsEnabled,
            torrents: torrents,
            totalDownloadSpeed: totalDownloadSpeed,
            // Each transfer then has its own Live Activity with its name.
            namesTransfers: !liveActivity.isActivityActive
        )
    }

    func syncLiveActivity() {
        guard server == nil else { return }
        liveActivity.sync(
            enabled: liveActivitiesEnabled,
            torrents: torrents,
            speedLimitsEnabled: settings.altSpeedEnabled,
            isSuspended: isBeingSuspended
        )
    }

    private var isBeingSuspended: Bool {
        backgroundCoordinator.pause != nil && UIApplication.shared.applicationState == .background
    }

    // MARK: - Siri, Spotlight & Widgets

    func connectToSystem() {
        TransferControl.handler = { [weak self] command in
            guard let self else { return }
            refreshSnapshot()
            switch command {
            case .pauseAll: pauseAll()
            case .pause(let hash):
                if let item = torrents.first(where: { $0.hashString == hash }) { stopTorrent(item.id) }
            case .setSpeedLimits(let isOn):
                note(isOn
                    ? String(localized: "Speed Limit was turned on outside the app.")
                    : String(localized: "Speed Limit was turned off outside the app."), about: "controls")
                setSpeedLimitMode(isOn)
            }
            await finishSystemRequest()
        }
    }

    /// Saves and shows what an intent changed before the intent returns, because iOS may end the app right after it.
    func finishSystemRequest() async {
        await settingsWork?.value
        let bridge = self.bridge
        let pending = waitingSettings
        waitingSettings = nil
        let version = settingsVersion
        if let bridge {
            await Task.detached(priority: .userInitiated) {
                bridge.waitForQueuedWork()
                if let pending {
                    bridge.applySessionSettings(pending.toSnapshot(), version: version)
                } else {
                    bridge.saveSettings()
                }
                bridge.saveTransfers()
            }.value
            lastStateSave = .now
        }
        refreshSnapshot()
        publishSnapshot(force: true)
        await liveActivity.waitForUpdates()
    }

    func transfer(hash: String) -> TorrentItem? {
        refreshSnapshot()
        return torrents.first { $0.hashString == hash }
    }

    @discardableResult
    func openTransfer(hash: String) -> Bool {
        guard let item = transfer(hash: hash) else { return false }
        selectedTorrentID = item.id
        openedTransferCount += 1
        return true
    }

    func makeSnapshot() -> TransfersSnapshot {
        // iOS is about to suspend the app, and the widget has to say so while it still can.
        let isSuspended = isBeingSuspended
        let downloads = torrents.filter { $0.status == .downloading || $0.status == .downloadWait }
        let wanted = downloads.reduce(0.0) { $0 + Double($1.sizeWhenDone) }
        let left = downloads.reduce(0.0) { $0 + Double($1.leftUntilDone) }
        func widgetState(of item: TorrentItem) -> TransfersSnapshot.Transfer.State {
            if isSuspended { return .paused }
            return switch item.status {
            case .downloading, .downloadWait: .downloading
            case .seeding, .seedWait: .seeding
            case .checking, .checkWait: .verifying
            case .stopped: .paused
            }
        }
        // Downloads first, then seeding, then paused.
        let ordered = torrents.sorted { a, b in
            func rank(_ item: TorrentItem) -> Int {
                switch item.status {
                case .downloading, .downloadWait: 0
                case .stopped: 2
                default: 1
                }
            }
            return (rank(a), a.queuePosition) < (rank(b), b.queuePosition)
        }
        return TransfersSnapshot(
            transfers: ordered.prefix(3).map {
                .init(
                    id: $0.hashString, name: $0.name, progress: $0.displayProgress,
                    state: widgetState(of: $0)
                )
            },
            downloadingCount: isSuspended ? 0 : downloadingTorrentCount,
            seedingCount: isSuspended ? 0 : seedingTorrentCount,
            totalCount: torrents.count,
            overallProgress: downloads.isEmpty ? 1 : (wanted > 0 ? (wanted - left) / wanted : 0),
            speedLimitsEnabled: settings.altSpeedEnabled,
            updatedAt: .now
        )
    }

    /// Updates the widgets when a transfer or its state changes, and less often for progress alone.
    func publishSnapshot(force: Bool = false) {
        // The demo library must not replace what the widgets say about real transfers.
        guard !isDemoMode else { return }
        let new = makeSnapshot()
        guard let old = publishedSnapshot else {
            publish(new, updatesControls: true)
            return
        }
        let stateChanged = new.transfers.map(\.id) != old.transfers.map(\.id)
            || new.transfers.map(\.name) != old.transfers.map(\.name)
            || new.transfers.map(\.state) != old.transfers.map(\.state)
            || new.downloadingCount != old.downloadingCount
            || new.seedingCount != old.seedingCount
            || new.totalCount != old.totalCount
            || new.speedLimitsEnabled != old.speedLimitsEnabled
        // iOS allows a widget only a few dozen updates a day while the app is in the background.
        let interval: TimeInterval = UIApplication.shared.applicationState == .active ? 30 : 30 * 60
        let age = new.updatedAt.timeIntervalSince(old.updatedAt)
        let isActive = new.downloadingCount + new.seedingCount > 0
        let progressIsDue = (new.transfers != old.transfers && age >= interval) || (isActive && age >= 30 * 60)
        guard force || stateChanged || progressIsDue else {
            widgetsAreBehind = new.transfers != old.transfers
            return
        }
        publish(new, updatesControls: new.speedLimitsEnabled != old.speedLimitsEnabled)
    }

    @ObservationIgnored private static let snapshotSaveQueue = DispatchQueue(label: "org.transmissionbt.transmission.ios.snapshot", qos: .utility)

    private func publish(_ snapshot: TransfersSnapshot, updatesControls: Bool) {
        publishedSnapshot = snapshot
        widgetsAreBehind = false
        Self.snapshotSaveQueue.async {
            snapshot.save()
            WidgetCenter.shared.reloadAllTimelines()
            if updatesControls {
                ControlCenter.shared.reloadAllControls()
            }
        }
    }

    private func updateIdleTimer() {
        guard server == nil else { return }
        let staysAwake = keepScreenAwakeWhileActive && activeTorrentCount > 0
        if UIApplication.shared.isIdleTimerDisabled != staysAwake { UIApplication.shared.isIdleTimerDisabled = staysAwake }
    }

    /// With the VPN rule on, feeds are not checked outside a VPN either, unless someone asks for it.
    func checkFeedsIfDue() async {
        if await mayReadFeeds() { await feeds.checkIfDue() }
    }

    private func mayReadFeeds() async -> Bool {
        guard !isDemoMode else { return false }
        // At launch, and after time in the background, the connection is known a moment later.
        if usageRules.requiresVPN { try? await Task.sleep(for: .seconds(2)) }
        return !waitsForVPN
    }

    /// A rule can show what it matches once the feeds were read.
    func readFeedsForSettings() async {
        if feeds.contents.isEmpty, await mayReadFeeds() { await feeds.check() }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        if isServer {
            if phase == .active {
                startPolling()
                addSharedLinks()
            }
            return
        }
        switch phase {
        case .background:
            wasInBackground = true
            if waitingSettings != nil || Date.now.timeIntervalSince(lastStateSave) >= 2 {
                saveSessionState()
            }
            publishSnapshot(force: publishedSnapshot == nil || widgetsAreBehind)
            backgroundCoordinator.handleSceneDidEnterBackground(
                enabled: backgroundDownloadsEnabled,
                hasActiveTransfers: activeTorrentCount > 0,
                checksFeeds: feeds.isInUse
            )
        case .active:
            backgroundCoordinator.handleSceneDidBecomeActive()
            badgeCount = nil
            // Control Center or a banner also ends with this, but the files can only have changed in another app.
            let mayHaveNewFiles = wasInBackground || !hasBeenActive
            hasBeenActive = true
            if wasInBackground {
                wasInBackground = false
                finishedCopies.retryFailedCopies()
                webInterface.renew()
            }
            // What was shared goes to the server when one is shown.
            if !Servers.shared.store.isServer { addSharedLinks() }
            if watchFolderEnabled { scanWatchFolder() }
            refreshSnapshot()
            Task { await checkFeedsIfDue() }
            if mayHaveNewFiles { Task { await pauseTransfersWithMissingFiles() } }
        case .inactive:
            saveSessionState()
        @unknown default:
            break
        }
    }

    // MARK: - URL & File Opening (Magnet Links + .torrent Files)

    /// Adds what was sent with the share sheet since the app was last open.
    private func addSharedLinks() {
        guard !isDemoMode else { return }
        opening { store in
            for item in await SharedLinks.takeInBackground() {
                switch item {
                case .torrent(let data): store.prepareAddTorrentData(data)
                case .link(let url) where ["http", "https"].contains(url.scheme?.lowercased()):
                    Task {
                        // Without a connection it waits for the next time.
                        if await !store.fetchAndPrepareTorrentURL(url.absoluteString) { try? SharedLinks.save(item) }
                    }
                case .link(let url): store.handleIncomingURL(url)
                }
            }
        }
    }

    private func opening(_ work: @escaping @MainActor (TransmissionStore) async -> Void) {
        let earlier = openingWork
        openingWork = Task { [weak self] in
            await earlier?.value
            if let self { await work(self) }
        }
    }

    func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "magnet" {
            prepareAddMagnet(url.absoluteString)
            return
        }

        if url.scheme?.lowercased() == TransferLink.scheme {
            openTransfer(hash: url.absoluteString.replacingOccurrences(of: "\(TransferLink.scheme):", with: ""))
            return
        }

        if let torrentFile = Self.torrentAddress(in: url) {
            Task { await fetchAndPrepareTorrentURL(torrentFile.absoluteString) }
            return
        }

        if url.isFileURL {
            opening { await $0.openTorrentFile(url) }
            return
        }

        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            Task { await fetchAndPrepareTorrentURL(url.absoluteString) }
        }
    }

    /// The web address in a `transmission-add:` link, which any website can also make. It only ever fetches from the web.
    nonisolated static func torrentAddress(in url: URL) -> URL? {
        let parts = url.absoluteString.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, parts[0].lowercased() == "transmission-add",
              let address = parts[1].removingPercentEncoding, let target = URL(string: address),
              ["http", "https"].contains(target.scheme?.lowercased()), target.host()?.isEmpty == false else { return nil }
        return target
    }

    func openTorrentFile(_ url: URL) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try await PendingTorrentAdd.read(url)
            // iOS copies some opened files into Documents/Inbox and leaves it to the app to delete them.
            let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)
            let isInboxCopy = url.deletingLastPathComponent().resolvingSymlinksInPath().path
                == inbox.resolvingSymlinksInPath().path
            let isTorrent = prepareAddTorrentData(data, sourceURL: isInboxCopy ? nil : url)
            if isInboxCopy && isTorrent { try? FileManager.default.removeItem(at: url) }
        } catch {
            activeAlertMessage = String(localized: "Could not open torrent file: \(error.localizedDescription)")
        }
    }

    /// - Returns: Whether the data is a torrent.
    @discardableResult
    func prepareAddTorrentData(
        _ data: Data,
        sourceURL: URL? = nil,
        watchFolder: CopyFolder? = nil,
        asks: Bool = true,
        manual: Bool = true
    ) -> Bool {
        do {
            offer(try PendingTorrentAdd(torrent: data, sourceFileURL: sourceURL, watchFolder: watchFolder), asks: asks, manual: manual)
            return true
        } catch {
            activeAlertMessage = error.localizedDescription
            return false
        }
    }

    func prepareAddMagnet(_ link: String, asks: Bool = true, manual: Bool = true) {
        do {
            offer(try PendingTorrentAdd(magnet: link), asks: asks, manual: manual)
        } catch {
            activeAlertMessage = error.localizedDescription
        }
    }

    /// Opens the options sheet or adds the transfer at once, as set in Settings.
    /// - Parameter asks: Whether someone is there to answer. A shortcut can run without anyone looking.
    /// - Parameter manual: False when added automatically (such as from a watched folder).
    func offer(_ pending: PendingTorrentAdd, asks: Bool = true, manual: Bool = true) {
        // Its folder and whether to start come from the server's settings.
        if isServer, !hasReachedServer {
            offersWaitingForServer.append((pending, asks, manual))
            return
        }
        let isMagnet = pending.magnetLink != nil
        let autoGroup = suggestedGroup(for: pending)
        let showsOptions = isMagnet
            ? showAddOptionsForMagnets
            : showAddOptionsSheet
                && (!showAddOptionsOnlyForSeveralFiles || pending.files.count > 1)
                && (!showAddOptionsOnlyWhenManual || manual)
        if showsOptions || (asks && useOfName(of: pending, groupID: autoGroup?.id) == .files) {
            present(pending)
        } else {
            unmeasuredDownloads.insert(pending.hashString)
            confirmAdd(
                pending,
                unwantedFileIndexes: [],
                groupID: autoGroup?.id,
                priority: .normal,
                startImmediately: settings.startAddedTorrents,
                copyFolder: defaultCopyFolder,
                stopsSeedingAfterCopy: stopsSeedingAfterCopy,
                trashSourceFile: !isMagnet && trashSourceTorrentAfterAdd,
                asks: asks,
                // A shortcut runs without anyone looking, so a rule still holds what it adds.
                byHand: asks && manual
            )
        }
    }

    /// - Returns: `false` when there was no connection, so trying again later can work.
    @discardableResult
    func fetchAndPrepareTorrentURL(_ address: String, asks: Bool = true) async -> Bool {
        do {
            offer(try await PendingTorrentAdd(address: address), asks: asks)
            return true
        } catch {
            activeAlertMessage = error.localizedDescription
            return !((error as? AddProblem)?.isOffline ?? false)
        }
    }

    func addTorrentFromIntent(_ address: String) async throws {
        offer(try await PendingTorrentAdd(address: address), asks: false)
    }

    /// Reads the clipboard, which can make iOS ask for permission, so call it only from a user action.
    func addFromClipboard() {
        add(
            fromText: UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString ?? "",
            ifNothing: String(localized: "The clipboard has no magnet link or torrent address."))
    }

    /// - Parameter message: What to say when there is nothing to add.
    func add(fromText text: String, ifNothing message: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if lower.hasPrefix("magnet:?") {
            prepareAddMagnet(text)
        } else if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            Task { await fetchAndPrepareTorrentURL(text) }
        } else {
            activeAlertMessage = message
        }
    }

    /// Shows the options sheet now, or after the sheets already waiting when several files arrive at once.
    /// What was opened before the server first answered.
    @ObservationIgnored private var offersWaitingForServer: [(pending: PendingTorrentAdd, asks: Bool, manual: Bool)] = []

    private func present(_ pending: PendingTorrentAdd) {
        if pendingAdd == nil {
            pendingAdd = pending
        } else {
            queuedAdds.append(pending)
        }
    }

    func presentNextQueuedAdd() {
        guard pendingAdd == nil, !queuedAdds.isEmpty else { return }
        pendingAdd = queuedAdds.removeFirst()
    }

    private func finishPending(_ pending: PendingTorrentAdd) {
        if pendingAdd?.id == pending.id {
            pendingAdd = nil
        }
    }

    func suggestedGroup(for pending: PendingTorrentAdd) -> TransferGroup? {
        groups.first { $0.id == pending.suggestedGroupID }
            ?? autoAssignedGroup(
                name: pending.name,
                trackers: pending.trackers,
                comment: pending.comment,
                files: pending.files.map(\.path),
                hasMetadata: pending.magnetLink == nil
            )
    }

    /// Adds what a feed had, as if its link was opened. The match goes away once the transfer is in the list.
    func add(_ match: FeedList.Match) async {
        do {
            var pending = try await PendingTorrentAdd(address: match.address)
            pending.feedMatchID = match.id
            pending.suggestedGroupID = match.groupID
            offer(pending)
        } catch {
            activeAlertMessage = error.localizedDescription
        }
    }

    func autoAssignedGroup(
        name: String,
        trackers: [String],
        comment: String = "",
        files: [String] = [],
        hasMetadata: Bool = true
    ) -> TransferGroup? {
        groups.first { $0.matchesAutoAssign(name: name, trackers: trackers, comment: comment, files: files, hasMetadata: hasMetadata) }
    }

    func downloadDirectory(forGroupID groupID: UUID?) -> String {
        let base = settings.downloadDir.isEmpty && !isServer ? defaultDownloadDirectoryURL.path : settings.downloadDir
        guard let groupID,
              let group = groups.first(where: { $0.id == groupID }),
              group.usesCustomSubfolder else {
            return base
        }
        if isServer {
            guard !base.isEmpty, let path = DownloadFolders.cleaned(group.customSubfolder), !path.isEmpty else { return base }
            return (base as NSString).appendingPathComponent(path)
        }
        // A folder saved by an older version may lead out of Downloads.
        let folders = DownloadFolders(root: URL(filePath: base, directoryHint: .isDirectory))
        guard let path = DownloadFolders.cleaned(group.customSubfolder), !path.isEmpty, folders.url(for: path) != nil
        else { return base }
        return (base as NSString).appendingPathComponent(path)
    }

    /// - Parameter byHand: Whether someone chose to start or pause this one. Then it starts even while a rule pauses the others.
    @discardableResult
    func confirmAdd(
        _ pending: PendingTorrentAdd,
        unwantedFileIndexes: Set<Int>,
        groupID: UUID?,
        priority: TorrentPriorityLevel,
        startImmediately: Bool,
        copyFolder: CopyFolder?,
        stopsSeedingAfterCopy: Bool = false,
        trashSourceFile: Bool,
        usesExistingFiles: Bool = false,
        asks: Bool = true,
        byHand: Bool = false
    ) -> Bool {
        let targetDir = downloadDirectory(forGroupID: groupID)
        let trPriority = TRPriority(rawValue: priority.rawValue) ?? .normal

        if isDemoMode {
            let nextID = (torrents.map(\.id).max() ?? 0) + 1
            let item = TorrentItem(
                id: nextID,
                hashString: pending.hashString.isEmpty ? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() : pending.hashString,
                name: pending.name,
                downloadDir: targetDir,
                currentDir: targetDir,
                status: startImmediately ? .downloading : .stopped,
                priority: priority,
                isPrivate: pending.isPrivate,
                hasMetadata: pending.magnetLink == nil,
                totalSize: pending.totalSize,
                sizeWhenDone: pending.totalSize,
                leftUntilDone: pending.totalSize,
                percentComplete: 0,
                percentDone: 0,
                queuePosition: torrents.count,
                trackerHosts: pending.trackers
            )
            torrents.append(item)
            addedTorrentID = nextID
            if let groupID {
                torrentGroupAssignments[item.hashString] = groupID
            }
            finishPending(pending)
            if let match = pending.feedMatchID { feeds.finish([match]) }
            return true
        }

        if let remote {
            var parameters: ServerConnection.Parameters = [
                "paused": !startImmediately, "bandwidth_priority": trPriority.rawValue,
            ]
            if !targetDir.isEmpty { parameters["download_dir"] = targetDir }
            if let data = pending.data { parameters["metainfo"] = data.base64EncodedString() } else { parameters["filename"] = pending.magnetLink }
            if !unwantedFileIndexes.isEmpty { parameters["files_unwanted"] = unwantedFileIndexes.sorted() }
            finishPending(pending)
            Task { await add(pending, with: parameters, to: remote, groupID: groupID, trashSourceFile: trashSourceFile) }
            return true
        }

        guard let bridge else { return false }
        let shouldStart = startImmediately
        let startsLater = shouldStart && waitsForVPN
        let startImmediately = shouldStart && !startsLater
        // The transfer waits in a folder of its own until the files are known to match.
        let checksFiles = usesExistingFiles && pending.data != nil && useOfName(of: pending, groupID: groupID) == .files
        var duplicateName: NSString?
        var nsError: NSError?
        let addedID: Int

        if let data = pending.data {
            let indexSet = IndexSet(unwantedFileIndexes)
            addedID = bridge.addTorrentData(
                data,
                downloadDir: targetDir,
                paused: !startImmediately || checksFiles,
                priority: trPriority,
                unwantedFileIndexes: indexSet.isEmpty ? nil : indexSet,
                duplicateName: &duplicateName,
                error: &nsError
            )
        } else if let magnet = pending.magnetLink {
            addedID = bridge.addMagnetLink(
                magnet,
                downloadDir: targetDir,
                paused: !startImmediately,
                priority: trPriority,
                duplicateName: &duplicateName,
                error: &nsError
            )
        } else {
            return false
        }

        finishPending(pending)
        // One that is in the list already is no news either.
        if let match = pending.feedMatchID, addedID >= 0 || duplicateName != nil { feeds.finish([match]) }

        if addedID < 0 {
            unmeasuredDownloads.remove(pending.hashString)
            if let dup = duplicateName {
                activeAlertMessage = String(localized: "\"\(dup)\" is already in your transfer list.")
            } else {
                activeAlertMessage = nsError?.localizedDescription ?? String(localized: "Could not add torrent.")
            }
            return false
        }

        if checksFiles, let made = bridge.torrent(withId: addedID)?.downloadDir {
            check(addedID, pending.hashString, in: ExistingFiles.Place(original: targetDir, made: made), starts: shouldStart)
        } else if pending.magnetLink != nil {
            unmeasuredDownloads.insert(pending.hashString)
            if groupID == nil,
               autoAssignedGroup(
                   name: pending.name,
                   trackers: pending.trackers,
                   comment: pending.comment,
                   files: pending.files.map(\.path),
                   hasMetadata: false
               ) == nil {
                ungroupedMagnets.insert(pending.hashString)
            }
            existingFiles.set(usesExistingFiles ? .usesWhenNamed(starts: shouldStart) : asks ? .asksWhenNamed : nil, for: pending.hashString)
        }

        if let groupID, !pending.hashString.isEmpty {
            torrentGroupAssignments[pending.hashString] = groupID
        }
        if !pending.hashString.isEmpty {
            finishedCopies.setFolder(copyFolder, stopsSeeding: stopsSeedingAfterCopy, for: pending.hashString)
            if let copyFolder { rememberCopyFolder(copyFolder) }
        }
        if removeWhenFinishedSeedingDefault, !pending.hashString.isEmpty {
            removeWhenFinishedSeedingHashes.insert(pending.hashString)
        }

        if trashSourceFile { deleteSource(of: pending) }

        addedTorrentID = addedID
        // In a single column, an open transfer would hide the list with the new one.
        selectedTorrentID = selectsAddedTorrents ? addedID : nil
        // One that is compared with existing files first starts afterwards, and waits for the VPN then.
        if startsLater, !checksFiles { usageHold.hold([pending.hashString]) }
        if startImmediately {
            startsWhenChecked.insert(pending.hashString)
            if byHand { usageHold.resumedOrPausedByHand([pending.hashString]) }
            noteStart(of: addedID)
        }
        refreshSnapshot()
        if completionNotificationsEnabled || badgeIconWithActiveCount {
            Task { await requestNotificationPermission() }
        }
        return true
    }

    private func deleteSource(of pending: PendingTorrentAdd) {
        guard let sourceURL = pending.sourceFileURL else { return }
        if let watchFolder = pending.watchFolder {
            try? watchFolder.withAccess { folder in
                let target = folder.appendingPathComponent(sourceURL.lastPathComponent)
                try? FileManager.default.removeItem(at: target)
            }
            return
        }
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        try? FileManager.default.removeItem(at: sourceURL)
        if accessed { sourceURL.stopAccessingSecurityScopedResource() }
    }

    private func add(
        _ pending: PendingTorrentAdd, with parameters: ServerConnection.Parameters, to remote: ServerEngine, groupID: UUID?,
        trashSourceFile: Bool
    ) async {
        do {
            let added = try await remote.ask { try await $0.add(parameters) }
            guard added.isNew else {
                activeAlertMessage = String(localized: "\"\(pending.name)\" is already in your transfer list.")
                return
            }
            if let groupID { torrentGroupAssignments[added.hash] = groupID }
            if trashSourceFile { deleteSource(of: pending) }
            addedTorrentID = added.id
            selectedTorrentID = selectsAddedTorrents ? added.id : nil
            refreshSnapshot()
        } catch {
            activeAlertMessage = error.localizedDescription
            // It is offered again once the message is closed.
            queuedAdds.insert(pending, at: 0)
        }
    }

    /// Remote Access added this one, so it gets what the add screen would have given it.
    private func didAddRemotely(_ id: Int) {
        refreshSnapshot()
        guard let item = torrents.first(where: { $0.id == id }) else { return }
        unmeasuredDownloads.insert(item.hashString)
        finishedCopies.setFolder(defaultCopyFolder, stopsSeeding: stopsSeedingAfterCopy, for: item.hashString)
        if removeWhenFinishedSeedingDefault { removeWhenFinishedSeedingHashes.insert(item.hashString) }
        groupByRules(id, isNew: true)
    }

    /// Puts a transfer in the group whose rules match it, and in that group's folder if it is still where every download goes.
    /// - Parameter isNew: Otherwise it is a magnet link that has its details now.
    private func groupByRules(_ id: Int, isNew: Bool) {
        guard let item = torrents.first(where: { $0.id == id }) else { return }
        guard ungroupedMagnets.remove(item.hashString) != nil || isNew, torrentGroupAssignments[item.hashString] == nil else { return }
        let filePaths = item.hasMetadata ? files(for: id).map(\.name) : []
        guard let group = autoAssignedGroup(
            name: item.name,
            trackers: trackers(for: id).map(\.announceURL),
            comment: item.comment,
            files: filePaths,
            hasMetadata: item.hasMetadata
        ) else {
            if !item.hasMetadata { ungroupedMagnets.insert(item.hashString) }
            return
        }
        torrentGroupAssignments[item.hashString] = group.id

        let folder = downloadDirectory(forGroupID: group.id)
        guard folder != downloadDirectory(forGroupID: nil), item.doneBytes == 0, existingFiles.steps[item.hashString] == nil,
              downloadFolders.path(of: item.downloadDir) == "", downloadFolders.path(of: item.currentDir) == "",
              let path = downloadFolders.path(of: folder) else { return }
        Task {
            do { try await moveTransfer(id, to: path) } catch { note(error.localizedDescription, about: "files") }
        }
    }

    /// Adds a torrent made from data that is already in `directory` and starts seeding it.
    func seedCreatedTorrent(_ data: Data, in directory: URL) throws {
        guard let bridge else { return }
        var duplicateName: NSString?
        var nsError: NSError?
        let addedID = bridge.addTorrentData(
            data,
            downloadDir: directory.path,
            paused: true,
            priority: .normal,
            unwantedFileIndexes: nil,
            duplicateName: &duplicateName,
            error: &nsError
        )
        // A duplicate means this exact data is already being seeded.
        if addedID < 0, duplicateName == nil {
            throw nsError ?? CocoaError(.fileReadUnknown)
        }
        if addedID >= 0, let added = bridge.torrent(withId: addedID) {
            finishedCopies.setFolder(nil, for: added.hashString)
            let place = ExistingFiles.Place(original: directory.path, made: added.downloadDir)
            check(addedID, added.hashString, in: place, starts: true)
        }
        refreshSnapshot()
    }

    // MARK: - Existing Files

    /// What already has the name of a download that is about to be added.
    func useOfName(of pending: PendingTorrentAdd, groupID: UUID?) -> TRNameUse {
        // A transfer that is already in the list isn't added again.
        guard !torrents.contains(where: { $0.hashString == pending.hashString }) else { return .free }
        return bridge?.use(ofName: pending.topName, inFolder: downloadDirectory(forGroupID: groupID)) ?? .free
    }

    /// The folder a download gets when its name is taken.
    func newFolder(for pending: PendingTorrentAdd, groupID: UUID?) -> String? {
        bridge?.newFolder(forName: pending.topName, isFile: pending.isSingleFile, inFolder: downloadDirectory(forGroupID: groupID))
    }

    private func ask(_ kind: ExistingFilesQuestion.Kind, about item: TorrentItem, in place: ExistingFiles.Place) {
        existingFilesQuestions.removeAll { $0.hash == item.hashString }
        existingFilesQuestions.append(
            ExistingFilesQuestion(torrentID: item.id, hash: item.hashString, name: item.name, kind: kind, place: place)
        )
    }

    /// Compares a transfer with files that were there before. It uses them only if they all match.
    private func check(_ id: Int, _ hash: String, in place: ExistingFiles.Place, starts: Bool) {
        existingFiles.set(.checking(starts: starts, place), for: hash)
        existingFilesQuestions.removeAll { $0.hash == hash }
        bridge?.checkExistingFiles(of: id, inFolder: place.original, leaving: place.made)
        refreshSnapshot()
    }

    /// Checks again whatever a quit app left unchecked, and forgets transfers that are gone.
    private func resumeExistingFilesChecks() {
        existingFiles.keepOnly(Set(torrents.map(\.hashString)))
        for item in torrents {
            if case .checking(let starts, let place) = existingFiles.steps[item.hashString] {
                if item.downloadDir == place.original {
                    // It moved in just before the app was ended.
                    existingFiles.adopt(item.hashString)
                    if starts { startTorrent(item.id, byHand: false) }
                } else {
                    check(item.id, item.hashString, in: place, starts: starts)
                }
            }
        }
    }

    private func didKeepApart(_ id: Int, use: TRNameUse) {
        refreshSnapshot()
        guard let item = torrents.first(where: { $0.id == id }) else { return }
        let folder = DownloadFolders.shown(downloadFolders.path(of: item.downloadDir) ?? "")
        let place = ExistingFiles.Place(original: (item.downloadDir as NSString).deletingLastPathComponent, made: item.downloadDir)
        switch existingFiles.steps[item.hashString] {
        case .usesWhenNamed(let starts) where use == .files:
            check(id, item.hashString, in: place, starts: starts)
        case .usesWhenNamed, .asksWhenNamed:
            existingFiles.set(nil, for: item.hashString)
            ask(.keptApart(folder: folder, canUseFiles: use == .files), about: item, in: place)
        case .checking, .asked, nil:
            // Remote Access or a shortcut, with nobody to ask.
            note(String(localized: "The name of a new transfer was already used, so it went to a new folder."), about: "files")
        }
    }

    /// The name of a magnet link wasn't taken, so there is nothing to ask.
    private func didLearnName(of id: Int) {
        guard let hash = torrents.first(where: { $0.id == id })?.hashString else { return }
        switch existingFiles.steps[hash] {
        case .asksWhenNamed, .usesWhenNamed: existingFiles.set(nil, for: hash)
        case .checking, .asked, nil: break
        }
    }

    private func didCheckExistingFiles(of id: Int, percent: Int) {
        guard let item = torrents.first(where: { $0.id == id }),
              case .checking(let starts, let place) = existingFiles.steps[item.hashString] else { return }
        if percent == 100 {
            existingFiles.adopt(item.hashString)
            if starts { startTorrent(id, byHand: false) }
        } else if percent < 0 {
            existingFiles.forget(item.hashString)
            let folder = DownloadFolders.shown(downloadFolders.path(of: item.downloadDir) ?? "")
            ask(.keptApart(folder: folder, canUseFiles: false), about: item, in: place)
            if starts { startTorrent(id, byHand: false) }
        } else {
            // Remote Access may have started it while its files were compared.
            bridge?.stopTorrent(id)
            existingFiles.set(.asked(place), for: item.hashString)
            ask(.mismatch(percent: percent), about: item, in: place)
        }
        refreshSnapshot()
    }

    /// Remote Access started a transfer that waited for an answer. It downloads to its own folder.
    private func forgetQuestionsOfRunningTransfers() {
        for item in torrents where item.status.isActive && existingFiles.isAsked(item.hashString) {
            existingFiles.set(nil, for: item.hashString)
            existingFilesQuestions.removeAll { $0.hash == item.hashString }
        }
    }

    /// Checks the existing files instead of using the new folder.
    func useExistingFiles(_ question: ExistingFilesQuestion) {
        guard let item = torrents.first(where: { $0.hashString == question.hash }) else { return }
        check(item.id, item.hashString, in: question.place, starts: item.status.isActive || startsAfterComparison(item.hashString))
    }

    /// Downloads over files that don't match, which the person chose after being told.
    func overwriteExistingFiles(_ question: ExistingFilesQuestion) {
        guard let item = torrents.first(where: { $0.hashString == question.hash }) else { return }
        let held = waitsForVPN || usageHold.paused.contains(item.hashString) || spaceHold.paused.contains(item.hashString)
        if waitsForVPN {
            usageHold.hold([item.hashString])
        }
        existingFiles.set(.checking(starts: !held, question.place), for: item.hashString)
        if !held { noteStart(of: item.id) }
        bridge?.overwriteExistingFiles(of: item.id, inFolder: question.place.original, leaving: question.place.made, starts: !held)
        refreshSnapshot()
    }

    func downloadToNewFolder(_ question: ExistingFilesQuestion) {
        guard let item = torrents.first(where: { $0.hashString == question.hash }) else { return }
        existingFiles.forget(item.hashString)
        startTorrent(item.id)
    }

    /// Checks a transfer that waits for an answer again, and asks again if the files still don't match.
    /// - Returns: Whether the transfer waits for one.
    private func checkAgain(_ id: Int, starts: Bool) -> Bool {
        guard let hash = torrents.first(where: { $0.id == id })?.hashString, let place = existingFiles.place(of: hash) else { return false }
        check(id, hash, in: place, starts: starts)
        return true
    }

    /// Whether a transfer that is compared with existing files, or waits for an answer about them, is meant to start.
    private func startsAfterComparison(_ hash: String) -> Bool {
        if case .checking(let starts, _) = existingFiles.steps[hash] { return starts }
        return usageHold.paused.contains(hash) || spaceHold.paused.contains(hash)
    }

    // MARK: - Torrent Controls

    private func noteStart(of id: Int) {
        guard server == nil else { return }
        backgroundCoordinator.userDidStartTransfer(id)
        if let item = torrents.first(where: { $0.id == id }) {
            startsWhenChecked.insert(item.hashString)
            liveActivity.userDidStartTransfer(item.hashString)
        }
    }

    /// - Parameter byHand: Whether someone asked for it. Then it runs even while a rule pauses the others.
    func startTorrent(_ id: Int, byHand: Bool = true) {
        if isDemoMode {
            mutateDemoTorrent(id) { $0.withStatus(.downloading) }
            return
        }
        if checkAgain(id, starts: true) || holdForVPN([id]) { return }
        if byHand {
            exemptFromUsageRules(id)
        } else if let hash = torrents.first(where: { $0.id == id })?.hashString,
                  usageHold.paused.contains(hash) || spaceHold.paused.contains(hash) {
            // It starts when the rule that paused it no longer applies.
            return
        }
        noteStart(of: id)
        engine?.startTorrent(id)
        refreshSnapshot()
    }

    func startTorrentNow(_ id: Int) {
        if isDemoMode {
            mutateDemoTorrent(id) { $0.withStatus(.downloading) }
            return
        }
        if checkAgain(id, starts: true) || holdForVPN([id]) { return }
        exemptFromUsageRules(id)
        noteStart(of: id)
        engine?.startTorrentNow(id)
        refreshSnapshot()
    }

    private func exemptFromUsageRules(_ id: Int) {
        if let hash = torrents.first(where: { $0.id == id })?.hashString { chosenByHand([hash]) }
    }

    func stopTorrent(_ id: Int) {
        if isDemoMode {
            mutateDemoTorrent(id) { $0.withStatus(.stopped) }
            return
        }
        exemptFromUsageRules(id)
        if let hash = torrents.first(where: { $0.id == id })?.hashString {
            unfinishedDownloads.remove(hash)
            startsWhenChecked.remove(hash)
        }
        engine?.stopTorrent(id)
        refreshSnapshot()
    }

    func togglePlayPause(_ item: TorrentItem) {
        if item.status.isActive {
            stopTorrent(item.id)
        } else {
            startTorrent(item.id)
        }
    }

    func startAll() {
        // The engine starts one whose files are being checked when that is done, but only if it is asked to.
        startTorrents(torrents.filter { [.stopped, .checking, .checkWait].contains($0.status) }.map(\.id))
    }

    /// Someone asked to start all of these. The engine saves the result once instead of once for each.
    func startTorrents(_ ids: [Int]) {
        together {
            guard !isDemoMode else {
                ids.forEach { startTorrent($0) }
                return
            }
            let starting = ids.filter { !checkAgain($0, starts: true) }
            if holdForVPN(starting) { return }
            let started = Set(starting)
            chosenByHand(torrents.filter { started.contains($0.id) }.map(\.hashString))
            starting.forEach(noteStart)
            engine?.startTorrents(starting as [NSNumber])
        }
    }

    func pauseAll() {
        chosenByHand(torrents.map(\.hashString))
        let activeItems = torrents.filter(\.status.isActive)
        let active = activeItems.map(\.id)
        guard !active.isEmpty else { return }
        if let remote {
            remote.stopTorrents(active)
            return refreshSnapshot()
        }
        if isDemoMode {
            together { active.forEach(stopTorrent) }
            return
        }
        for item in activeItems {
            unfinishedDownloads.remove(item.hashString)
            startsWhenChecked.remove(item.hashString)
        }
        bridge?.stopTorrents(active as [NSNumber])
        refreshSnapshot()
    }

    func resumeWaiting() {
        together {
            for item in torrents where item.status == .downloadWait || item.status == .seedWait { startTorrentNow(item.id) }
        }
    }

    /// Complete, and not seeding anymore.
    var completedTransfers: [TorrentItem] {
        torrents.filter { $0.isComplete && ($0.status == .stopped || $0.isFinished) }
    }

    func verifyTorrent(_ id: Int) {
        if isDemoMode {
            mutateDemoTorrent(id) { $0.withStatus(.checking) }
            return
        }
        if let hash = torrents.first(where: { $0.id == id })?.hashString, checkAgain(id, starts: startsAfterComparison(hash)) { return }
        engine?.verifyTorrent(id)
        refreshSnapshot()
    }

    func reannounceTorrent(_ id: Int) {
        engine?.reannounceTorrent(id)
    }

    func removeTorrent(_ id: Int, deleteLocalData: Bool) {
        if let item = torrents.first(where: { $0.id == id }) {
            torrentGroupAssignments.removeValue(forKey: item.hashString)
            removeWhenFinishedSeedingHashes.remove(item.hashString)
            finishedCopies.forget(item.hashString)
            usageHold.forget(item.hashString)
            spaceHold.forget(item.hashString)
            startsWhenChecked.remove(item.hashString)
            unfinishedDownloads.remove(item.hashString)
            unmeasuredDownloads.remove(item.hashString)
            ungroupedMagnets.remove(item.hashString)
            removedOnceCopied.remove(item.hashString)
            existingFiles.forget(item.hashString)
            existingFilesQuestions.removeAll { $0.hash == item.hashString }
        }
        if selectedTorrentID == id {
            selectedTorrentID = nil
        }
        torrents.removeAll { $0.id == id }
        changeCount += 1
        if isDemoMode {
            return
        }
        engine?.removeTorrent(id, deleteLocalData: deleteLocalData)
        refreshAfterRemoval?.cancel()
        refreshAfterRemoval = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
            self?.refreshSnapshot()
        }
    }

    func renameTorrent(_ id: Int, oldPath: String, newName: String) async -> String? {
        if let remote {
            do {
                try await remote.ask { try await $0.command("torrent_rename_path", [id], ["path": oldPath, "name": newName]) }
                refreshSnapshot()
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        guard let bridge else { return nil }
        let problem = await bridge.rename(id, oldPath: oldPath, newName: newName)
        refreshSnapshot()
        return problem
    }

    var downloadFolders: DownloadFolders {
        DownloadFolders(root: URL(filePath: downloadDirectory(forGroupID: nil), directoryHint: .isDirectory))
    }

    func storageReport() async -> StorageReport {
        if isDemoMode { return demoStorageReport }
        return await storageScan()?.report() ?? StorageReport()
    }

    /// Returns the names of those that could not be deleted. Asks again what is used, because that may have changed.
    func deleteLeftovers(_ leftovers: [StorageReport.Leftover]) async -> [String] {
        guard !isDemoMode, let scan = await storageScan() else { return [] }
        return await scan.delete(leftovers)
    }

    /// `nil` while the engine isn't running, because nobody can tell then what transfers use.
    private func storageScan() async -> StorageScan? {
        guard let bridge, bridge.isRunning else { return nil }
        let root = defaultDownloadDirectoryURL
        var scan = StorageScan(root: root)
        for path in await noteCopyFoldersInDownloads() { scan.leaveAlone(path) }
        for group in groups where group.usesCustomSubfolder {
            if let path = DownloadFolders(root: root).path(of: downloadDirectory(forGroupID: group.id)) { scan.keepFolder(path) }
        }
        if let incompletePath = incompleteSubfolder {
            scan.keepFolder(incompletePath)
        }
        if let externalWatch = watchFolderLocation.externalFolder {
            for path in await Self.paths(of: [externalWatch], in: root) {
                scan.leaveAlone(path)
            }
        }
        let places = existingFiles
        scan = await Self.addTransfers(to: scan, from: bridge, places: places)
        return await keepingMissingCopyFolders(in: scan)
    }

    /// Any folder that nothing uses may be a copy folder that was renamed while only its path was known, so all that
    /// are there now stay. This happens once, and folders that come later are listed as usual.
    private func keepingMissingCopyFolders(in scan: StorageScan) async -> StorageScan {
        guard defaults.stringArray(forKey: Keys.missingCopyFolders)?.isEmpty == false else { return scan }
        let candidates = await scan.report().leftovers
            .filter { $0.isFolder && !$0.path.hasPrefix("\(StorageScan.incompleteFolder)/") }
            .map(\.path)
        // A cancelled report may lack some of them.
        guard !Task.isCancelled else { return scan }
        let known = Set(defaults.stringArray(forKey: Keys.copyFoldersInDownloads) ?? [])
        defaults.set(Array(known.union(candidates)), forKey: Keys.copyFoldersInDownloads)
        defaults.set([String](), forKey: Keys.missingCopyFolders)
        var scan = scan
        for path in await noteCopyFoldersInDownloads() { scan.leaveAlone(path) }
        return scan
    }

    private var savedCopyFolders: Set<CopyFolder> {
        get {
            let saved = defaults.data(forKey: Keys.copyFolderBookmarks)
            return saved.flatMap { try? JSONDecoder().decode(Set<CopyFolder>.self, from: $0) } ?? []
        }
        set {
            guard newValue != savedCopyFolders, let encoded = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(encoded, forKey: Keys.copyFolderBookmarks)
        }
    }

    private func rememberCopyFolder(_ folder: CopyFolder) {
        savedCopyFolders.insert(folder)
    }

    /// The folders in Downloads that finished files were ever copied to. The copy may be all that is left of a transfer
    /// that was removed. New folders there can't be chosen anymore, but earlier versions allowed it.
    @discardableResult
    private func noteCopyFoldersInDownloads() async -> Set<String> {
        let root = defaultDownloadDirectoryURL
        let chosen = savedCopyFolders.union(finishedCopies.allFolders + [defaultCopyFolder].compactMap(\.self))
        var refreshed = Set<CopyFolder>()
        var earlierNames = Set<String>()
        for folder in chosen {
            let renewed = await folder.renewedIfStale()
            if let renewed, renewed.name != folder.name { earlierNames.insert(folder.name) }
            refreshed.insert(renewed ?? folder)
        }
        let found = Set(await Self.paths(of: refreshed, in: root))
        // Version 4.2.0 (10) and earlier kept only the path, which a rename makes useless.
        let pathsOnly = Set(defaults.stringArray(forKey: Keys.copyFoldersInDownloads) ?? []).subtracting(found)
        let atPaths = await Self.copyFolders(at: pathsOnly, in: root)
        // Read again, because a folder may have been chosen in the meantime.
        savedCopyFolders = savedCopyFolders.subtracting(chosen).union(refreshed).union(atPaths.values)
        if defaults.object(forKey: Keys.missingCopyFolders) == nil {
            let missing = pathsOnly.filter { atPaths[$0] == nil && !earlierNames.contains(($0 as NSString).lastPathComponent) }
            defaults.set(Array(missing), forKey: Keys.missingCopyFolders)
        }
        let known = Set(defaults.stringArray(forKey: Keys.copyFoldersInDownloads) ?? [])
        let all = known.union(found)
        if all != known { defaults.set(Array(all), forKey: Keys.copyFoldersInDownloads) }
        return all
    }

    /// Leaves out the paths where no folder is.
    @concurrent
    private static func copyFolders(at paths: Set<String>, in root: URL) async -> [String: CopyFolder] {
        var folders: [String: CopyFolder] = [:]
        for path in paths {
            guard let url = DownloadFolders(root: root).url(for: path),
                  (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            folders[path] = try? CopyFolder(url: url)
        }
        return folders
    }

    @concurrent
    private static func paths(of folders: Set<CopyFolder>, in root: URL) async -> [String] {
        folders.compactMap { folder in
            (try? folder.withAccess { DownloadFolders(root: root).path(of: $0.path) }) ?? nil
        }
    }

    @concurrent
    private static func addTransfers(to scan: StorageScan, from bridge: TRSessionBridge, places: ExistingFiles) async -> StorageScan {
        var scan = scan
        for item in bridge.allTorrents().map({ TorrentItem(snapshot: $0) }) {
            let files = bridge.files(forTorrentId: item.id, limit: .max).compactMap { $0.name.split(separator: "/").first.map(String.init) }
            let place = places.place(of: item.hashString)
            scan.add(
                names: Set(files + [item.name]),
                in: [item.downloadDir, item.currentDir, place?.original, place?.made].compactMap(\.self),
                isComplete: item.isComplete
            )
        }
        return scan
    }

    /// The folders someone can choose, without the ones that are a transfer's own content.
    func choosableFolders() -> [DownloadFolders.Folder] {
        let folders = downloadFolders
        let content = torrents.flatMap { item in
            [item.downloadDir, item.currentDir].compactMap { folders.path(of: ($0 as NSString).appendingPathComponent(item.name)) }
        }
        return folders.all(excluding: Set(content))
    }

    /// Moves a transfer and its files to a folder inside Downloads. It never replaces anything, and a failed move
    /// leaves the files where they were.
    func moveTransfer(_ id: Int, to folder: String) async throws {
        guard let item = torrents.first(where: { $0.id == id }) else { throw MoveError.transferRemoved }
        guard let destination = downloadFolders.url(for: folder) else { throw MoveError.folderNotAllowed }
        if isDemoMode {
            mutateDemoTorrent(id) { item in
                var item = item
                item.downloadDir = destination.path
                item.currentDir = destination.path
                return item
            }
            return
        }
        guard item.status != .checking, item.status != .checkWait else { throw MoveError.checking }
        let move = TransferMove(
            files: files(for: id).map(\.name),
            source: URL(filePath: item.currentDir, directoryHint: .isDirectory),
            destination: destination
        )
        // The files can be there already while the transfer is still set to finish somewhere else.
        let isInPlace = downloadFolders.path(of: item.currentDir) == downloadFolders.path(of: destination.path)
        if isInPlace {
            guard downloadFolders.path(of: item.downloadDir) != downloadFolders.path(of: destination.path) else { return }
        }
        guard let bridge else { throw MoveError.failed }
        if !isInPlace {
            if let name = move.takenName() {
                throw MoveError.nameTaken(name: name, folder: DownloadFolders.Folder(path: folder).name)
            }
            if bridge.use(ofName: item.name, inFolder: destination.path) == .transfer {
                throw MoveError.nameTaken(name: item.name, folder: DownloadFolders.Folder(path: folder).name)
            }
            guard item.doneBytes == 0 || move.hasFiles() else { throw MoveError.filesMissing }
        }

        let missingFolders = move.missingFolders()
        let backgroundTime = BackgroundTime(name: "MoveFiles")
        defer { backgroundTime.end() }
        let (moved, message) = await withCheckedContinuation { continuation in
            bridge.moveTorrent(id, toDirectory: destination.path) { continuation.resume(returning: ($0, $1)) }
        }
        let left = moved || isInPlace ? [] : move.undo(madeFolders: missingFolders)
        refreshSnapshot()
        guard moved else {
            guard torrents.contains(where: { $0.id == id }) || !left.isEmpty else { throw MoveError.transferRemoved }
            guard left.isEmpty else { throw MoveError.partlyMoved(files: left, folder: folder) }
            throw message?.contains("(\(ENOSPC))") == true ? MoveError.notEnoughSpace : MoveError.failed
        }
    }

    /// Moves transfers and their files to any folder of the server.
    func moveOnServer(_ ids: [Int], to folder: String) async throws {
        try await remote?.ask { try await $0.command("torrent_set_location", ids, ["location": folder, "move": true]) }
        refreshSnapshot()
    }

    /// The folders the server uses now, to choose from.
    var foldersOnServer: [String] {
        let used = torrents.map(\.downloadDir) + groups.map { downloadDirectory(forGroupID: $0.id) } + [settings.downloadDir]
        return Set(used).filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// A folder as people know it: inside Downloads on this device, and the full path on a server.
    func shownFolder(_ path: String) -> String {
        if server != nil { return path }
        return downloadFolders.path(of: path).map(DownloadFolders.shown) ?? (path as NSString).lastPathComponent
    }

    func setQueuePosition(_ position: Int, for id: Int) {
        engine?.setQueuePosition(UInt(max(0, position)), forTorrent: id)
        refreshSnapshot()
    }

    func reorderQueue(orderedIDs: [Int]) {
        let current = torrents.sorted { $0.queuePosition < $1.queuePosition }.map(\.id)
        for (id, position) in QueueOrder.moves(from: current, to: orderedIDs) {
            engine?.setQueuePosition(UInt(position), forTorrent: id)
        }
        refreshSnapshot()
    }

    func setPriority(_ priority: TorrentPriorityLevel, for id: Int) {
        engine?.setPriority(TRPriority(rawValue: priority.rawValue) ?? .normal, forTorrent: id)
        refreshSnapshot()
    }

    func setSequentialDownload(_ enabled: Bool, for id: Int) {
        engine?.setSequentialDownload(enabled, forTorrent: id)
        refreshSnapshot()
    }

    /// Adds what was typed, where commas separate labels.
    func addLabels(_ text: String, to item: TorrentItem) {
        let new = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        setLabels(item.labels + new.filter { !item.labels.contains($0) }, for: item)
    }

    func setLabels(_ labels: [String], for item: TorrentItem) {
        guard labels != item.labels else { return }
        engine?.setLabels(labels, forTorrent: item.id)
        refreshSnapshot()
    }

    func setGroup(_ groupID: UUID?, for item: TorrentItem) {
        if let groupID {
            torrentGroupAssignments[item.hashString] = groupID
        } else {
            torrentGroupAssignments.removeValue(forKey: item.hashString)
        }
    }

    func group(for item: TorrentItem) -> TransferGroup? {
        guard let id = torrentGroupAssignments[item.hashString] else { return nil }
        return groups.first { $0.id == id }
    }

    // MARK: - Files App

    /// The wanted files, or `nil` when any of them is missing.
    private func wantedFiles(of item: TorrentItem) -> [(url: URL, path: String)]? {
        let wanted = files(for: item.id).filter(\.wanted)
        let found = wanted.compactMap { file in
            fileURL(for: item.id, fileIndex: file.id).map { (url: $0, path: file.name) }
        }
        return found.isEmpty || found.count < wanted.count ? nil : found
    }

    func saveToFiles(_ item: TorrentItem) {
        let all = files(for: item.id)
        let wantedItems = all.filter(\.wanted)
        let found = wantedItems.compactMap { file in
            fileURL(for: item.id, fileIndex: file.id).map { (url: $0, path: file.name) }
        }
        guard !found.isEmpty, found.count == wantedItems.count else {
            activeAlertMessage = Self.missingFilesMessage(for: item)
            return
        }
        // A folder with skipped files can also hold unfinished pieces of them, so only the wanted files go.
        if found.count == all.count, let firstComponent = all.first?.name.split(separator: "/").first {
            let root = URL(filePath: item.currentDir).appending(path: firstComponent)
            filesToExport = FilesToExport(urls: [root])
        } else {
            filesToExport = FilesToExport(urls: found.map(\.url))
        }
    }

    /// The address that opens a transfer's folder in the Files app.
    /// - Parameter inside: Opens the transfer's own folder instead of the one it is in.
    func filesAppURL(for item: TorrentItem, inside: Bool = true) -> URL? {
        var folder = URL(filePath: item.currentDir, directoryHint: .isDirectory)
        if item.isFolder && inside { folder.append(path: item.name) }
        return filesAppURL(forFolder: folder)
    }

    /// The address that opens the folder a file is in, or the transfer's folder when the file has not arrived.
    func filesAppURL(forFile index: Int?, inTorrent id: Int) -> URL? {
        if let index, let file = fileURL(for: id, fileIndex: index) {
            return filesAppURL(forFolder: file.deletingLastPathComponent())
        }
        return torrents.first { $0.id == id }.flatMap { filesAppURL(for: $0) }
    }

    /// The engine creates a folder with its first data. Until then the Files app would open none of them,
    /// so this opens the nearest folder that exists.
    private func filesAppURL(forFolder folder: URL) -> URL? {
        var folder = folder
        while !isDemoMode, folder.pathComponents.count > 1, !FileManager.default.fileExists(atPath: folder.path) {
            folder.deleteLastPathComponent()
        }
        var components = URLComponents(url: folder, resolvingAgainstBaseURL: false)
        components?.scheme = "shareddocuments"
        return components?.url
    }

    /// Runs on every refresh, so a copy that waited for a suspended or closed app is still made.
    private func copyFinishedDownloads() {
        // One that still counts as downloading is about to be verified.
        for item in torrents where item.isComplete && item.currentDir == item.downloadDir
            && [.stopped, .seedWait, .seeding].contains(item.status) && finishedCopies.isWaiting(item.hashString) {
            finishedCopies.copy(
                wantedFiles(of: item), of: item.name, hash: item.hashString, size: item.sizeWhenDone
            ) { [weak self] in
                guard let self, let item = torrents.first(where: { $0.hashString == item.hashString }) else { return }
                stopTorrent(item.id)
            }
        }
    }

    /// The folder that has complete copies of all these transfers, as a phrase, or `nil` when any copy is missing.
    /// A folder of another app can take long to answer, and then its copy doesn't count.
    func placeOfCopies(of items: [TorrentItem]) async -> String? {
        let copies = items.compactMap { item -> (FinishedCopies.Copy, [(path: String, length: UInt64)], URL)? in
            guard item.isComplete, let copy = finishedCopies.finishedCopy(of: item.hashString) else { return nil }
            // A file that finished before it was unchecked has no copy, and deleting would lose it.
            let files = files(for: item.id).filter { $0.wanted || ($0.isFinished && $0.length > 0) }
            return (copy, files.map { ($0.name, $0.length) }, URL(filePath: item.currentDir, directoryHint: .isDirectory))
        }
        guard !copies.isEmpty, copies.count == items.count else { return nil }

        let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
        Task {
            for (copy, files, originals) in copies where await !copy.holds(files, apartFrom: originals) {
                answer.yield(false)
                return
            }
            answer.yield(true)
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            answer.yield(false)
        }
        var iterator = answers.makeAsyncIterator()
        guard await iterator.next() == true else { return nil }
        let names = Set(copies.map(\.0.folder.name))
        return names.count == 1 ? "\"\(names.first!)\"" : String(localized: "other folders", comment: "Takes the place of a folder's name in \"They were copied to %1$@, and those copies stay.\"")
    }

    /// Finished files can be renamed, moved or deleted in the Files app, which leaves nothing to seed.
    private func pauseTransfersWithMissingFiles() async {
        // The sample transfers have no files.
        guard !isDemoMode, let bridge else { return }
        let seeding = { (item: TorrentItem) in item.isComplete && (item.status == .seeding || item.status == .seedWait) }
        for id in await Self.transfersWithMissingFiles(among: torrents.filter(seeding).map(\.id), bridge) {
            guard let item = torrents.first(where: { $0.id == id }), seeding(item) else { continue }
            stopTorrent(id)
            activeAlertMessage = Self.missingFilesMessage(for: item)
        }
    }

    @concurrent
    private static func transfersWithMissingFiles(among ids: [Int], _ bridge: TRSessionBridge) async -> [Int] {
        ids.filter { id in
            bridge.files(forTorrentId: id, limit: .max).contains { file in
                guard file.wanted, let path = bridge.filePath(forTorrentId: id, fileIndex: file.index) else { return file.wanted }
                return !FileManager.default.fileExists(atPath: path)
            }
        }
    }

    private static func missingFilesMessage(for item: TorrentItem) -> String {
        String(localized: """
            Files of "\(item.name)" were renamed, moved or deleted outside Transmission. \
            Put them back in the Files app, or use Verify Local Data and then resume to download them again.
            """)
    }

    // MARK: - Inspector Queries & Mutations

    func files(for torrentID: Int) -> [TorrentFileItem] {
        if isDemoMode { return demoFiles(for: torrentID) }
        return bridge?.files(forTorrentId: torrentID, limit: .max).map { TorrentFileItem(snapshot: $0) } ?? []
    }

    func trackers(for torrentID: Int) -> [TorrentTrackerItem] {
        if isDemoMode { return demoTrackers(for: torrentID) }
        return bridge?.trackers(forTorrentId: torrentID).map { TorrentTrackerItem(snapshot: $0) } ?? []
    }

    /// What one section of an open transfer shows. The engine can take a while to answer, so the main thread doesn't wait.
    /// - Returns: `nil` when a server didn't answer, and what is shown can stay.
    func details(_ request: TransferDetails.Request) async -> TransferDetails? {
        if let remote { return try? await remote.connection.details(request) }
        if !isDemoMode, let bridge { return await TransferDetails.read(request, from: bridge) }
        let id = request.transferID
        return switch request.tab {
        case .overview:
            TransferDetails(
                firstFiles: Array(demoFiles(for: id).prefix(TransferDetails.shownFiles)),
                completeness: demoPieceCompleteness(for: id, count: request.cellCount),
                availability: request.pieces == .availability ? demoPieceAvailability(for: id, count: request.cellCount) : []
            )
        case .files: TransferDetails(files: .init(demoFiles(for: id)))
        case .peers: TransferDetails(peers: demoPeers(for: id), webSeeds: [])
        case .trackers: TransferDetails(trackers: demoTrackers(for: id))
        case .options: TransferDetails()
        }
    }

    func fileURL(for torrentID: Int, fileIndex: Int) -> URL? {
        guard let path = bridge?.filePath(forTorrentId: torrentID, fileIndex: UInt(fileIndex)) else { return nil }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: path) ? url : nil
    }

    /// The primary existing file URL for list-level Quick Look, or `nil` if nothing is ready on disk.
    func quickLookURL(for item: TorrentItem) -> URL? {
        guard !isServer, item.hasMetadata else { return nil }
        let itemFiles = files(for: item.id)
        if let finished = itemFiles.first(where: { $0.isFinished }), let url = fileURL(for: item.id, fileIndex: finished.id) {
            return url
        }
        for file in itemFiles where file.wanted {
            if let url = fileURL(for: item.id, fileIndex: file.id) { return url }
        }
        return nil
    }

    /// A film or song to play while it downloads. What it needs is downloaded first, and a paused transfer starts.
    func fileToPlay(_ file: TorrentFileItem, of item: TorrentItem) -> ArrivingFile? {
        guard bridge != nil else { return nil }
        if !file.isFinished {
            prioritizePreview(ofFile: file.id, for: item.id)
            if !item.status.isActive { startTorrent(item.id) }
        }
        return ArrivingFile(name: file.displayName, size: file.length) { [weak self] in
            self?.fileURL(for: item.id, fileIndex: file.id)
        } ready: { [weak self] offset, limit, asksFirst in
            guard let bridge = self?.bridge else { return -1 }
            return await withCheckedContinuation { continuation in
                bridge.readyBytes(forTorrentId: item.id, fileIndex: UInt(file.id), offset: offset, limit: limit, asksFirst: asksFirst) {
                    continuation.resume(returning: $0)
                }
            }
        }
    }

    func torrentFileURL(for torrentID: Int) -> URL? {
        guard let path = bridge?.torrentFilePath(forTorrentId: torrentID) else { return nil }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: path) ? url : nil
    }

    func magnetLink(for torrentID: Int) async -> String {
        if isDemoMode, let item = torrents.first(where: { $0.id == torrentID }) {
            return "magnet:?xt=urn:btih:\(item.hashString)&dn=\(item.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? item.name)"
        }
        if let remote { return await answer { try await remote.connection.magnetLink(of: torrentID) } ?? "" }
        return bridge?.magnetLink(forTorrentId: torrentID) ?? ""
    }

    func copyMagnetLink(of torrentID: Int) async {
        let link = await magnetLink(for: torrentID)
        if !link.isEmpty { UIPasteboard.general.string = link }
    }

    func showCode(of item: TorrentItem) async {
        let link = await magnetLink(for: item.id)
        if !link.isEmpty { shownCode = QRCode(name: item.name, magnet: link) }
    }

    /// - Returns: `nil` when a server didn't answer, after saying so.
    func trackerListString(for torrentID: Int) async -> String? {
        if let remote { return await answer { try await remote.connection.trackerList(of: torrentID) } }
        return bridge?.trackerListString(forTorrentId: torrentID) ?? ""
    }

    private func answer<Answer>(_ question: () async throws -> Answer) async -> Answer? {
        do {
            return try await question()
        } catch {
            activeAlertMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func setTrackerList(_ text: String, for torrentID: Int) async -> Bool {
        defer { refreshSnapshot() }
        guard let remote else { return bridge?.setTrackerList(text, forTorrent: torrentID) ?? false }
        do {
            try await remote.ask { try await $0.command("torrent_set", [torrentID], ["tracker_list": text]) }
            return true
        } catch ServerConnection.Problem.refused {
            return false
        } catch {
            activeAlertMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func addTracker(_ url: String, for torrentID: Int) async -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let list = await trackerListString(for: torrentID) else { return false }
        let existing = list.trimmingCharacters(in: .whitespacesAndNewlines)
        let updated = existing.isEmpty ? trimmed : "\(existing)\n\n\(trimmed)"
        return await setTrackerList(updated, for: torrentID)
    }

    func requestMove(_ ids: [Int]) {
        guard !ids.isEmpty else { return }
        moveRequest = MoveRequest(ids: ids)
    }

    func moveScreenClosed() {
        guard let id = copyAfterMoving else { return }
        copyAfterMoving = nil
        if let item = torrents.first(where: { $0.id == id }) { saveToFiles(item) }
    }

    func setFilesWanted(_ indexes: [Int], wanted: Bool, for torrentID: Int) {
        engine?.setFileIndexes(IndexSet(indexes), wanted: wanted, forTorrent: torrentID)
        refreshSnapshot()
    }

    func setFilesPriority(_ indexes: [Int], priority: TorrentPriorityLevel, for torrentID: Int) {
        engine?.setFileIndexes(IndexSet(indexes), priority: TRPriority(rawValue: priority.rawValue) ?? .normal, forTorrent: torrentID)
        refreshSnapshot()
    }

    /// Gets a film or song ready to open as early as possible: this file first, and in order. The engine also asks peers early
    /// for its first and last pieces, where players look for what is in it.
    func prioritizePreview(ofFile index: Int, for torrentID: Int) {
        let file = IndexSet(integer: index)
        engine?.setFileIndexes(file, wanted: true, forTorrent: torrentID)
        engine?.setFileIndexes(file, priority: .high, forTorrent: torrentID)
        engine?.setSequentialDownload(true, forTorrent: torrentID)
        refreshSnapshot()
    }

    func setDownloadLimit(kbps: Int, enabled: Bool, for torrentID: Int) {
        engine?.setDownloadLimitKBps(UInt(max(0, kbps)), enabled: enabled, forTorrent: torrentID)
        refreshSnapshot()
    }

    func setUploadLimit(kbps: Int, enabled: Bool, for torrentID: Int) {
        engine?.setUploadLimitKBps(UInt(max(0, kbps)), enabled: enabled, forTorrent: torrentID)
        refreshSnapshot()
    }

    func setUsesSessionLimits(_ uses: Bool, for torrentID: Int) {
        engine?.setUsesSessionLimits(uses, forTorrent: torrentID)
        refreshSnapshot()
    }

    func setRatioLimit(mode: Int, limit: Double, for torrentID: Int) {
        engine?.setRatioMode(TRRatioMode(rawValue: mode) ?? .global, limit: limit, forTorrent: torrentID)
        refreshSnapshot()
    }

    func setIdleLimit(mode: Int, minutes: Int, for torrentID: Int) {
        engine?.setIdleMode(TRIdleMode(rawValue: mode) ?? .global, minutes: UInt(max(0, minutes)), forTorrent: torrentID)
        refreshSnapshot()
    }

    func setPeerLimit(_ limit: Int, for torrentID: Int) {
        engine?.setPeerLimit(UInt(max(1, limit)), forTorrent: torrentID)
        refreshSnapshot()
    }

    // MARK: - Session Settings, Turtle, Port Check & Blocklist

    func applySettings(_ updated: SessionSettingsModel) {
        if settings.altSpeedEnabled && !updated.altSpeedEnabled { usageHold.speedLimitTurnedOffByHand() }
        if isServer {
            // Only what was changed here, because others can change the server's settings at the same time.
            serverEdits.merge(updated.serverChanges(from: settings)) { $1 }
            changeCount += 1
        }
        settings = updated
        settingsVersion += 1
        if engine != nil {
            // The engine can take a moment, and a held stepper changes a setting many times, so it gets the last value.
            waitingSettings = updated
            if settingsWork == nil { settingsWork = Task { await giveSettingsToEngine() } }
        } else {
            announceWebInterface()
        }
        syncSystemIntegrations()
    }

    @ObservationIgnored private var serverEdits: ServerConnection.Parameters = [:]

    private func giveSettings(to remote: ServerEngine) async {
        while waitingSettings != nil {
            waitingSettings = nil
            let version = settingsVersion
            let edits = serverEdits
            serverEdits = [:]
            do {
                serverSettings = try await remote.ask { try await $0.change(edits) }
            } catch {
                activeAlertMessage = error.localizedDescription
            }
            if version == settingsVersion, settings != serverSettings { settings = serverSettings }
        }
        settingsWork = nil
        refreshSnapshot()
    }

    private func giveSettingsToEngine() async {
        if let remote { return await giveSettings(to: remote) }
        while let bridge, let waiting = waitingSettings {
            waitingSettings = nil
            let version = settingsVersion
            let current = await Self.give(waiting, version: version, to: bridge)
            // The engine corrects some values. Anything changed since is newer than this answer.
            if version == settingsVersion, settings != current { settings = current }
        }
        settingsWork = nil
        announceWebInterface()
    }

    @concurrent
    private static func give(_ settings: SessionSettingsModel, version: Int, to bridge: TRSessionBridge) async -> SessionSettingsModel {
        bridge.applySessionSettings(settings.toSnapshot(), version: version)
        return SessionSettingsModel(snapshot: bridge.sessionSettings())
    }

    /// What the engine uses, for tests.
    var engineSettings: SessionSettingsModel? { bridge.map { SessionSettingsModel(snapshot: $0.sessionSettings()) } }

    /// Returns once the engine uses every setting made so far.
    func waitForSettings() async {
        await settingsWork?.value
    }

    private func announceWebInterface() {
        guard !isDemoMode, server == nil else { return }
        let isAnnounced = webInterface.announce(port: settings.rpcEnabled && announcesWebInterface ? settings.rpcPort : nil)
        if !isAnnounced { note(String(localized: "The web interface could not be announced with Bonjour."), about: "Remote Access") }
    }

    func toggleTurtleMode() {
        setSpeedLimitMode(!settings.altSpeedEnabled)
    }

    func setSpeedLimitMode(_ isOn: Bool, byHand: Bool = true) {
        guard settings.altSpeedEnabled != isOn else { return }
        if byHand && !isOn { usageHold.speedLimitTurnedOffByHand() }
        settings.altSpeedEnabled = isOn
        settingsVersion += 1
        if settingsWork != nil {
            waitingSettings = settings
        }
        engine?.setAltSpeedEnabled(isOn)
        bridge?.saveSettings()
        if server != nil {
            serverSettings.altSpeedEnabled = isOn
            refreshSnapshot()
        }
        syncSystemIntegrations()
    }

    func randomizePeerPort() {
        if let bridge {
            let port = bridge.randomizePeerPort()
            settings.peerPort = Int(port)
            settingsVersion += 1
            if settingsWork != nil {
                waitingSettings = settings
            }
            bridge.saveSettings()
        } else {
            editableSettings.peerPort = Int.random(in: 49152...65535)
        }
        portCheckStatus = .unknown
    }

    func checkPeerPortOpen() async {
        guard !isDemoMode else { return }
        portCheckToken += 1
        let token = portCheckToken
        let port = settings.peerPort
        portCheckStatus = .checking
        if let remote {
            do {
                let isOpen = try await remote.connection.call("port_test").flag("port_is_open")
                guard token == portCheckToken, !Task.isCancelled else { return }
                portCheckStatus = isOpen ? .open : .closed
            } catch {
                guard token == portCheckToken, !Task.isCancelled, (error as? URLError)?.code != .cancelled else { return }
                portCheckStatus = .error(error.localizedDescription)
            }
            return
        }
        guard let url = URL(string: "https://portcheck.transmissionbt.com/\(port)") else {
            portCheckStatus = .error(String(localized: "Invalid port"))
            return
        }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            let (data, _) = try await URLSession.shared.data(for: request)
            guard token == portCheckToken, !Task.isCancelled else { return }
            let body = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if body == "1" {
                portCheckStatus = .open
            } else if body == "0" {
                portCheckStatus = .closed
            } else {
                portCheckStatus = .error(String(localized: "Unexpected response"))
            }
        } catch {
            guard token == portCheckToken, !Task.isCancelled, (error as? URLError)?.code != .cancelled else { return }
            portCheckStatus = .error(error.localizedDescription)
        }
    }

    private func updateBlocklistIfDue(at now: Date = .now) {
        guard updatesBlocklistWeekly, settings.blocklistEnabled, !settings.blocklistURL.isEmpty, isOnline, !isUpdatingBlocklist,
              now >= nextBlocklistUpdate,
              now.timeIntervalSince(blocklistUpdatedAt ?? .distantPast) >= 7 * 24 * 3600 else { return }
        // A server that is down is asked again in an hour, not every second.
        nextBlocklistUpdate = now.addingTimeInterval(3600)
        Task { await updateBlocklist() }
    }

    func updateBlocklist() async {
        let urlString = settings.blocklistURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlString), !urlString.isEmpty else {
            blocklistUpdateStatus = String(localized: "Enter a valid blocklist URL first.")
            return
        }
        isUpdatingBlocklist = true
        blocklistUpdateStatus = String(localized: "Downloading blocklist…")
        defer { isUpdatingBlocklist = false }

        do {
            if let remote {
                await waitForSettings()
                let size = try await remote.connection.call("blocklist_update").int("blocklist_size")
                settings.blocklistRuleCount = size
                blocklistUpdatedAt = .now
                blocklistUpdateStatus = nil
                return
            }
            let (rawData, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                blocklistUpdateStatus = String(localized: "HTTP error \(String(http.statusCode))")
                return
            }

            let tmpURL = try await Self.unpackBlocklist(rawData)
            defer { try? FileManager.default.removeItem(at: tmpURL) }

            if let bridge {
                let count = await Self.importBlocklist(tmpURL, into: bridge)
                if count >= 0 {
                    settings.blocklistRuleCount = count
                    blocklistUpdatedAt = .now
                    blocklistUpdateStatus = nil
                } else {
                    blocklistUpdateStatus = String(localized: "Could not parse blocklist format.")
                }
            }
        } catch {
            blocklistUpdateStatus = String(localized: "Failed: \(error.localizedDescription)")
        }
    }

    func resetStats() {
        bridge?.resetStats()
        refreshSnapshot()
    }

    func clearLogs() {
        logEntries.removeAll()
        unsavedLog.removeAll()
        if let savedLog { Task { await savedLog.clear() } }
    }

    /// The IPv4 address on Wi-Fi, a cable or this device's own hotspot. The web interface answers on no other.
    func localLANAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let addr = current.pointee.ifa_addr
            if (flags & (IFF_UP | IFF_RUNNING | IFF_LOOPBACK)) == (IFF_UP | IFF_RUNNING),
               let addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                guard name.hasPrefix("en") || name.hasPrefix("bridge") else {
                    ptr = current.pointee.ifa_next
                    continue
                }
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let nullIndex = hostname.firstIndex(of: 0) ?? hostname.count
                    let utf8Bytes = hostname[..<nullIndex].map { UInt8(bitPattern: $0) }
                    let ip = String(decoding: utf8Bytes, as: UTF8.self)
                    if name == "en0" {
                        return ip
                    }
                    address = ip
                }
            }
            ptr = current.pointee.ifa_next
        }
        return address
    }

    // MARK: - Notifications

    func requestNotificationPermission() async {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    private func postCompletionNotification(for item: TorrentItem) {
        guard completionNotificationsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Download Complete")
        content.body = "\(item.name) (\(TRFormat.bytes(item.sizeWhenDone)))"
        content.sound = downloadCompleteSound.notificationSound
        content.userInfo = ["hash": item.hashString]
        content.threadIdentifier = "downloads"

        let request = UNNotificationRequest(identifier: "tr-done-\(item.hashString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func postSeedingCompleteNotification(for item: TorrentItem) {
        guard seedingNotificationsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Seeding Complete")
        content.body = "\(item.name) (\(String(localized: "Ratio \(TRFormat.ratio(item.uploadRatio))")))"
        content.sound = seedingCompleteSound.notificationSound
        content.userInfo = ["hash": item.hashString]
        content.threadIdentifier = "seeding"

        let request = UNNotificationRequest(identifier: "tr-seeded-\(item.hashString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Downloads that ran a moment ago and that an error on this device, such as a full disk, has stopped.
    static func failedDownloads(in torrents: [TorrentItem], since earlier: [TorrentItem]) -> [TorrentItem] {
        let ran = Set(earlier.filter { !$0.hasFileError && ($0.status == .downloading || $0.status == .downloadWait) }.map(\.hashString))
        return torrents.filter { $0.hasFileError && !$0.isComplete && ran.contains($0.hashString) }
    }

    private func postFailureNotification(for item: TorrentItem) {
        // In the app, the transfer itself says it.
        guard completionNotificationsEnabled, UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Download Stopped")
        content.body = "\(item.name): \(item.statusLine)"
        content.sound = .default
        content.userInfo = ["hash": item.hashString]
        content.threadIdentifier = "downloads"
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "tr-failed-\(item.hashString)", content: content, trigger: nil)
        )
    }

    // MARK: - Gzip helper for Blocklists

    /// A list that needs no account.
    static let knownBlocklist = "https://github.com/Naunter/BT_BlockLists/raw/master/bt_blocklists.gz"
    private static let knownTrackers = URL(string: "https://raw.githubusercontent.com/ngosang/trackerslist/master/trackers_best.txt")!

    /// Adds public trackers that others keep a list of to the default ones.
    func addKnownTrackers() async throws {
        let (data, response) = try await URLSession.shared.data(from: Self.knownTrackers)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 100_000 else { throw URLError(.badServerResponse) }
        let list = String(decoding: data, as: UTF8.self)
        let before = defaults.stringArray(forKey: Keys.popularTrackers) ?? []
        let current = settings.defaultTrackers
        editableSettings.defaultTrackers = Self.trackers(current, adding: list, replacing: before)
        defaults.set(Self.addedTrackers(to: current, from: list, before: before), forKey: Keys.popularTrackers)
        defaults.set(Date.now, forKey: Keys.trackersUpdatedAt)
    }

    private func updateTrackersIfDue(at now: Date = .now) {
        guard updatesTrackersWeekly, isOnline, now >= nextTrackersUpdate,
              now.timeIntervalSince(defaults.object(forKey: Keys.trackersUpdatedAt) as? Date ?? .distantPast) >= 7 * 24 * 3600 else { return }
        nextTrackersUpdate = now.addingTimeInterval(3600)
        Task {
            do { try await addKnownTrackers() } catch { note(error.localizedDescription, about: "trackers") }
        }
    }

    private nonisolated static func trackerLines(in list: String) -> [String] {
        list.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter {
            ["udp", "http", "https"].contains(URL(string: $0)?.scheme?.lowercased())
        }
    }

    /// An empty line makes each new tracker a tier of its own, so the engine asks all of them.
    /// - Parameter previous: Trackers that an earlier list added. Those the new list no longer has are taken out.
    /// The listed trackers that nobody typed. Only these are ever taken out again.
    /// - Parameter current: The trackers before the list was added.
    nonisolated static func addedTrackers(to current: String, from list: String, before: [String]) -> [String] {
        let typed = Set(current.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }).subtracting(before)
        return trackerLines(in: list).filter { !typed.contains($0) }
    }

    nonisolated static func trackers(_ current: String, adding list: String, replacing previous: [String] = []) -> String {
        let listed = trackerLines(in: list)
        let dropped = Set(previous).subtracting(listed)
        var lines: [String] = []
        // An empty line separates tiers, so one is enough where a tier went away.
        for line in current.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) })
        where !dropped.contains(line) && !(line.isEmpty && lines.last?.isEmpty != false) {
            lines.append(line)
        }
        let current = lines.joined(separator: "\n")
        let known = Set(current.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) })
        var added: [String] = []
        for line in listed where !known.contains(line) && !added.contains(line) { added.append(line) }
        let kept = current.trimmingCharacters(in: .whitespacesAndNewlines)
        return ((kept.isEmpty ? [] : [kept]) + added).joined(separator: "\n\n")
    }

    @concurrent
    private static func importBlocklist(_ url: URL, into bridge: TRSessionBridge) async -> Int {
        bridge.importBlocklist(fromFile: url.path)
    }

    /// Lists can be large, so this is not done on the main thread.
    @concurrent
    private static func unpackBlocklist(_ data: Data) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tr-blocklist-\(UUID().uuidString).txt")
        try (decompressGzipIfNeeded(data) ?? data).write(to: url)
        return url
    }

    private nonisolated static func decompressGzipIfNeeded(_ data: Data) -> Data? {
        guard data.count > 10, data[0] == 0x1F, data[1] == 0x8B else {
            return nil
        }
        // Strip standard RFC 1952 gzip header to expose raw deflate stream for Apple Compression
        var offset = 10
        let flags = data[3]
        if (flags & 0x04) != 0 { // FEXTRA
            guard offset + 2 <= data.count else { return nil }
            let xlen = Int(data[offset]) | (Int(data[offset + 1]) << 8)
            offset += 2 + xlen
        }
        if (flags & 0x08) != 0 { // FNAME
            while offset < data.count && data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if (flags & 0x10) != 0 { // FCOMMENT
            while offset < data.count && data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if (flags & 0x02) != 0 { // FHCRC
            offset += 2
        }
        guard offset < data.count - 8 else { return nil }
        let deflated = data.subdata(in: offset..<(data.count - 8))
        return try? (deflated as NSData).decompressed(using: .zlib) as Data
    }

    // MARK: - Isolated UI-Testing Demo Fixtures (only active when launched with --ui-testing-demo)

    private func populateDemoFixtures() {
        groups = [
            TransferGroup(name: "Linux ISOs", colorPreset: .blue, usesCustomSubfolder: true, customSubfolder: "Linux"),
            TransferGroup(name: "Open Media", colorPreset: .green, usesCustomSubfolder: true, customSubfolder: "Media"),
            TransferGroup(name: "Archives", colorPreset: .orange)
        ]
        let linuxGroupID = groups.first?.id
        let mediaGroupID = groups.dropFirst().first?.id

        torrents = [
            TorrentItem(
                id: 1,
                hashString: "a8e19d44f60c321b5c9f11a084e19b31c4f0d921",
                name: "Ubuntu 26.04.1 LTS Desktop (ARM64)",
                comment: "Official Ubuntu 26.04 LTS ARM64 ISO image",
                creator: "mktorrent 1.1",
                downloadDir: defaultDownloadDirectoryURL.path,
                currentDir: defaultDownloadDirectoryURL.path,
                status: .downloading,
                priority: .high,
                isFolder: false,
                totalSize: 5_242_880_000,
                sizeWhenDone: 5_242_880_000,
                leftUntilDone: 1_625_292_800,
                desiredAvailable: 1_625_292_800,
                haveValid: 3_617_587_200,
                downloadedEver: 3_622_000_000,
                uploadedEver: 980_450_000,
                pieceSize: 524_288,
                pieceCount: 10_000,
                fileCount: 3,
                trackerCount: 2,
                percentComplete: 0.69,
                percentDone: 0.69,
                uploadRatio: 0.27,
                downloadSpeed: 14_820_000,
                uploadSpeed: 1_240_000,
                eta: 109,
                queuePosition: 0,
                peersConnected: 42,
                peersSendingToUs: 19,
                peersGettingFromUs: 6,
                peersFromIncoming: 4,
                peersFromTracker: 18,
                peersFromDHT: 11,
                peersFromPEX: 9,
                addedDate: .now.addingTimeInterval(-1800),
                secondsDownloading: 840,
                trackerHosts: ["torrent.ubuntu.com:443", "ipv6.torrent.ubuntu.com:443"]
            ),
            TorrentItem(
                id: 2,
                hashString: "b4c28f01e29d44a72f1900c8a47b6e12c38f9910",
                name: "Blender Open Movie: Wing It! (4K ProRes)",
                comment: "Blender Studio Open Movie, Creative Commons Attribution 4.0",
                creator: "Transmission 4.2.0",
                downloadDir: defaultDownloadDirectoryURL.path,
                currentDir: defaultDownloadDirectoryURL.path,
                status: .seeding,
                priority: .normal,
                isFolder: true,
                labels: ["Video", "4K"],
                totalSize: 2_890_000_000,
                sizeWhenDone: 2_890_000_000,
                leftUntilDone: 0,
                haveValid: 2_890_000_000,
                downloadedEver: 2_890_000_000,
                uploadedEver: 4_768_500_000,
                pieceSize: 1_048_576,
                pieceCount: 2756,
                fileCount: 5,
                trackerCount: 2,
                percentComplete: 1.0,
                percentDone: 1.0,
                seedRatioPercentDone: 0.82,
                uploadRatio: 1.65,
                downloadSpeed: 0,
                uploadSpeed: 3_420_000,
                eta: -1,
                queuePosition: 1,
                peersConnected: 18,
                peersSendingToUs: 0,
                peersGettingFromUs: 11,
                peersFromIncoming: 7,
                peersFromTracker: 6,
                peersFromPEX: 5,
                addedDate: .now.addingTimeInterval(-86400),
                doneDate: .now.addingTimeInterval(-82000),
                secondsDownloading: 1200,
                secondsSeeding: 14200,
                trackerHosts: ["tracker.opentrackr.org:1337"]
            ),
            TorrentItem(
                id: 3,
                hashString: "c91d44028e3a77b5e1092a34f67890ab12345678",
                name: "Fedora Workstation 44 Live (aarch64)",
                comment: "Fedora Project Official Release",
                creator: "Transmission 4.2.0",
                downloadDir: defaultDownloadDirectoryURL.path,
                currentDir: defaultDownloadDirectoryURL.path,
                status: .checking,
                priority: .normal,
                isFolder: false,
                totalSize: 2_310_000_000,
                sizeWhenDone: 2_310_000_000,
                leftUntilDone: 924_000_000,
                haveValid: 1_386_000_000,
                pieceSize: 262_144,
                pieceCount: 8812,
                fileCount: 1,
                trackerCount: 1,
                percentComplete: 0.60,
                percentDone: 0.60,
                recheckProgress: 0.44,
                uploadRatio: 0.12,
                queuePosition: 2,
                addedDate: .now.addingTimeInterval(-4200),
                trackerHosts: ["torrent.fedoraproject.org:6969"]
            ),
            TorrentItem(
                id: 4,
                hashString: "d1029384756abcdeffedcba0123456789abcdef0",
                name: "Wikimedia Kiwix English Wikipedia (No Images)",
                comment: "Offline encyclopedia ZIM archive",
                creator: "Kiwix",
                downloadDir: defaultDownloadDirectoryURL.path,
                currentDir: defaultDownloadDirectoryURL.path,
                status: .stopped,
                priority: .low,
                isFolder: false,
                totalSize: 54_200_000_000,
                sizeWhenDone: 54_200_000_000,
                leftUntilDone: 35_230_000_000,
                haveValid: 18_970_000_000,
                downloadedEver: 18_970_000_000,
                uploadedEver: 5_100_000_000,
                pieceSize: 4_194_304,
                pieceCount: 12922,
                fileCount: 2,
                trackerCount: 1,
                percentComplete: 0.35,
                percentDone: 0.35,
                uploadRatio: 0.27,
                queuePosition: 3,
                addedDate: .now.addingTimeInterval(-259200),
                trackerHosts: ["download.kiwix.org:443"]
            )
        ]

        if let linuxGroupID {
            torrentGroupAssignments[torrents[0].hashString] = linuxGroupID
            torrentGroupAssignments[torrents[2].hashString] = linuxGroupID
        }
        if let mediaGroupID {
            torrentGroupAssignments[torrents[1].hashString] = mediaGroupID
        }

        sessionStats = SessionStatsModel(ratio: 1.48, uploadedBytes: 5_748_950_000, downloadedBytes: 3_880_000_000, filesAdded: 4, sessionCount: 1, secondsActive: 5420)
        cumulativeStats = SessionStatsModel(ratio: 1.92, uploadedBytes: 148_200_000_000, downloadedBytes: 77_180_000_000, filesAdded: 37, sessionCount: 19, secondsActive: 184_200)
        portForwardingState = .mapped
        portCheckStatus = .open

        let now = Date()
        globalSpeedHistory = (0..<30).map { idx in
            let wave = sin(Double(idx) * 0.35)
            return SpeedSample(
                timestamp: now.addingTimeInterval(Double(idx - 30)),
                downloadBytesPerSec: UInt64(12_000_000 + wave * 3_500_000),
                uploadBytesPerSec: UInt64(4_100_000 + cos(Double(idx) * 0.25) * 900_000)
            )
        }
        torrentSpeedHistory[1] = globalSpeedHistory
        for item in torrents {
            listPieces[item.id] = ListPieces(bytes: 0, cells: demoPieceCompleteness(for: item.id, count: ListPieces.cellCount))
            listAvailability[item.id] = ListAvailability(stateKey: "demo", cells: demoPieceAvailability(for: item.id, count: ListAvailability.cellCount))
        }

        logEntries = [
            LogEntryItem(level: .info, timestamp: now.addingTimeInterval(-120), name: "Transmission", message: "Transmission 4.2.0-dev started on iOS 27"),
            LogEntryItem(level: .info, timestamp: now.addingTimeInterval(-95), name: "Port Forwarding", message: "Mapped peer port 51413 via UPnP"),
            LogEntryItem(level: .info, timestamp: now.addingTimeInterval(-42), name: "Ubuntu 26.04.1 LTS Desktop (ARM64)", message: "Connected to 42 peers (19 sending, 6 receiving)"),
            LogEntryItem(level: .info, timestamp: now.addingTimeInterval(-18), name: "Blender Open Movie: Wing It!", message: "Tracker announce succeeded (142 seeders, 23 leechers)")
        ]
        noteLabels()
    }

    private func tickDemoTelemetry() {
        let now = Date()
        let jitterDown = UInt64(Int64(14_500_000) + Int64.random(in: -900_000...1_200_000))
        let jitterUp = UInt64(Int64(4_400_000) + Int64.random(in: -400_000...600_000))
        globalSpeedHistory.append(SpeedSample(timestamp: now, downloadBytesPerSec: jitterDown, uploadBytesPerSec: jitterUp))
        if globalSpeedHistory.count > maxHistorySamples {
            globalSpeedHistory.removeFirst()
        }
        torrentSpeedHistory[1] = globalSpeedHistory
    }

    private func mutateDemoTorrent(_ id: Int, transform: (TorrentItem) -> TorrentItem) {
        if let idx = torrents.firstIndex(where: { $0.id == id }) {
            torrents[idx] = transform(torrents[idx])
        }
    }

    private var demoStorageReport: StorageReport {
        StorageReport(finished: 2_890_000_000, unfinished: 23_980_000_000, leftovers: [
            .init(path: "Debian 13 DVD", size: 3_990_000_000, isFolder: true),
            .init(path: "Media/Big Buck Bunny.mp4", size: 355_000_000, isFolder: false),
        ])
    }

    private func demoFiles(for id: Int) -> [TorrentFileItem] {
        switch id {
        case 2:
            return [
                TorrentFileItem(id: 0, name: "Wing It! 4K/WingIt_4K_ProRes.mov", length: 2_650_000_000, have: 2_650_000_000, progress: 1.0, priority: .high, wanted: true),
                TorrentFileItem(id: 1, name: "Wing It! 4K/Subtitles/English.srt", length: 42_000, have: 42_000, progress: 1.0, priority: .normal, wanted: true),
                TorrentFileItem(id: 2, name: "Wing It! 4K/Subtitles/French.srt", length: 44_000, have: 44_000, progress: 1.0, priority: .normal, wanted: true),
                TorrentFileItem(id: 3, name: "Wing It! 4K/Artwork/Poster_4K.png", length: 18_400_000, have: 18_400_000, progress: 1.0, priority: .normal, wanted: true),
                TorrentFileItem(id: 4, name: "Wing It! 4K/README_LICENSE.txt", length: 8_200, have: 8_200, progress: 1.0, priority: .low, wanted: true)
            ]
        default:
            return [
                TorrentFileItem(id: 0, name: "ubuntu-26.04.1-desktop-arm64.iso", length: 5_242_000_000, have: 3_617_000_000, progress: 0.69, priority: .high, wanted: true),
                TorrentFileItem(id: 1, name: "SHA256SUMS", length: 1_024, have: 1_024, progress: 1.0, priority: .normal, wanted: true),
                TorrentFileItem(id: 2, name: "SHA256SUMS.gpg", length: 833, have: 833, progress: 1.0, priority: .normal, wanted: true)
            ]
        }
    }

    private func demoTrackers(for _: Int) -> [TorrentTrackerItem] {
        [
            TorrentTrackerItem(id: 1, tier: 0, announceURL: "https://torrent.ubuntu.com/announce", hostAndPort: "torrent.ubuntu.com:443", siteName: "ubuntu", lastAnnounceResult: "Success", announceState: 1, hasAnnounced: true, lastAnnounceSucceeded: true, seederCount: 1842, leecherCount: 214, downloadCount: 84_210, lastAnnouncePeerCount: 50),
            TorrentTrackerItem(id: 2, tier: 1, announceURL: "https://ipv6.torrent.ubuntu.com/announce", hostAndPort: "ipv6.torrent.ubuntu.com:443", siteName: "ubuntu", lastAnnounceResult: "Success", announceState: 1, hasAnnounced: true, isBackup: true, lastAnnounceSucceeded: true, seederCount: 612, leecherCount: 74, downloadCount: 19_410, lastAnnouncePeerCount: 30)
        ]
    }

    private func demoPeers(for _: Int) -> [TorrentPeerItem] {
        [
            TorrentPeerItem(address: "185.125.190.42", port: 51413, clientName: "Transmission 4.1.0", flagString: "D E H", progress: 1.0, rateToClient: 5_420_000, rateToPeer: 0, isEncrypted: true, isUTP: true, isSeed: true),
            TorrentPeerItem(address: "91.189.91.83", port: 51413, clientName: "Transmission 4.2.0", flagString: "D U E X", progress: 0.84, rateToClient: 3_810_000, rateToPeer: 620_000, isEncrypted: true, isUTP: true),
            TorrentPeerItem(address: "2001:67c:1562::18", port: 6881, clientName: "qBittorrent 5.1.0", flagString: "D E", progress: 1.0, rateToClient: 3_120_000, rateToPeer: 0, isEncrypted: true, isUTP: false, isSeed: true),
            TorrentPeerItem(address: "172.64.155.19", port: 51413, clientName: "Deluge 2.2.0", flagString: "U E I", progress: 0.42, rateToClient: 410_000, rateToPeer: 620_000, isEncrypted: true, isUTP: true, isIncoming: true)
        ]
    }

    private func demoPieceCompleteness(for id: Int, count: Int) -> [Float] {
        guard id != 2 else { return Array(repeating: 1, count: count) }
        let pct: Float = id == 1 ? 0.69 : 0.35
        return (0..<count).map { idx in
            let norm = Float(idx) / Float(max(1, count))
            if norm < pct - 0.1 { return 1.0 }
            if norm < pct + 0.12 { return (idx % 3 == 0) ? 1.0 : ((idx % 2 == 0) ? 0.55 : 0.0) }
            return 0.0
        }
    }

    private func demoPieceAvailability(for id: Int, count: Int) -> [Int8] {
        let completeness = demoPieceCompleteness(for: id, count: count)
        return completeness.enumerated().map { idx, val in
            if val >= 1.0 { return -1 }
            return Int8(2 + (idx * 7) % 10)
        }
    }
}

private extension TorrentItem {
    func withStatus(_ newStatus: TorrentStatusKind) -> TorrentItem {
        TorrentItem(
            id: id, hashString: hashString, name: name, comment: comment, creator: creator,
            source: source, downloadDir: downloadDir, currentDir: currentDir, errorString: errorString,
            status: newStatus, errorType: errorType, priority: priority, isPrivate: isPrivate,
            isFolder: isFolder, hasMetadata: hasMetadata, isFinished: isFinished, isStalled: isStalled,
            isSequentialDownload: isSequentialDownload, canManualAnnounce: canManualAnnounce,
            totalSize: totalSize, sizeWhenDone: sizeWhenDone, leftUntilDone: leftUntilDone,
            desiredAvailable: desiredAvailable, haveValid: haveValid, haveUnchecked: haveUnchecked,
            downloadedEver: downloadedEver, uploadedEver: uploadedEver, corruptEver: corruptEver,
            pieceSize: pieceSize, pieceCount: pieceCount, fileCount: fileCount, trackerCount: trackerCount,
            webSeedCount: webSeedCount, percentComplete: percentComplete, percentDone: percentDone,
            metadataPercentComplete: metadataPercentComplete, recheckProgress: recheckProgress,
            seedRatioPercentDone: seedRatioPercentDone, uploadRatio: uploadRatio,
            downloadSpeed: newStatus == .downloading ? max(downloadSpeed, 2_400_000) : 0,
            uploadSpeed: newStatus == .seeding ? max(uploadSpeed, 850_000) : 0,
            eta: eta, etaIdle: etaIdle, queuePosition: queuePosition, peersConnected: peersConnected,
            peersSendingToUs: peersSendingToUs, peersGettingFromUs: peersGettingFromUs,
            webSeedsSendingToUs: webSeedsSendingToUs, addedDate: addedDate, doneDate: doneDate,
            activityDate: activityDate, dateCreated: dateCreated,
            secondsDownloading: secondsDownloading, secondsSeeding: secondsSeeding,
            usesDownloadLimit: usesDownloadLimit, downloadLimitKBps: downloadLimitKBps,
            usesUploadLimit: usesUploadLimit, uploadLimitKBps: uploadLimitKBps,
            usesSessionLimits: usesSessionLimits, ratioMode: ratioMode, ratioLimit: ratioLimit,
            idleMode: idleMode, idleLimitMinutes: idleLimitMinutes, peerLimit: peerLimit,
            trackerHosts: trackerHosts
        )
    }
}
