import Foundation
import SwiftUI

// MARK: - Transfer Status & Enums

enum TorrentStatusKind: Int, Hashable, Sendable {
    case stopped = 0
    case checkWait = 1
    case checking = 2
    case downloadWait = 3
    case downloading = 4
    case seedWait = 5
    case seeding = 6

    var label: String {
        switch self {
        case .stopped: String(localized: "Paused")
        case .checkWait: String(localized: "Queued to Verify")
        case .checking: String(localized: "Verifying")
        case .downloadWait: String(localized: "Queued to Download")
        case .downloading: String(localized: "Downloading")
        case .seedWait: String(localized: "Queued to Seed")
        case .seeding: String(localized: "Seeding")
        }
    }

    var isActive: Bool {
        self != .stopped
    }

    /// Whether it downloads, seeds or waits to.
    var isTransferring: Bool {
        [.downloading, .downloadWait, .seeding, .seedWait].contains(self)
    }
}

enum TorrentPriorityLevel: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case low = -1
    case normal = 0
    case high = 1

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .low: String(localized: "Low")
        case .normal: String(localized: "Normal")
        case .high: String(localized: "High")
        }
    }

    var symbolName: String {
        switch self {
        case .low: "arrow.down"
        case .normal: "minus"
        case .high: "arrow.up"
        }
    }
}

enum TransferFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case active = "Active"
    case downloading = "Downloading"
    case seeding = "Seeding"
    case paused = "Paused"
    case completed = "Completed"
    case errors = "Errors"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .active: String(localized: "Active")
        case .downloading: String(localized: "Downloading")
        case .seeding: String(localized: "Seeding")
        case .paused: String(localized: "Paused")
        case .completed: String(localized: "Completed")
        case .errors: String(localized: "Errors")
        }
    }

    func includes(_ item: TorrentItem) -> Bool {
        switch self {
        case .all: true
        case .active: item.isTransmitting || item.status == .checking
        case .downloading: item.status == .downloading || item.status == .downloadWait
        case .seeding: item.status == .seeding || item.status == .seedWait
        case .paused: item.status == .stopped
        case .completed: item.isComplete
        case .errors: item.hasError
        }
    }

    /// Shown when nothing matches.
    var emptyTitle: String {
        switch self {
        case .all: String(localized: "No Transfers")
        case .active: String(localized: "No Active Transfers")
        case .downloading: String(localized: "No Downloading Transfers")
        case .seeding: String(localized: "No Seeding Transfers")
        case .paused: String(localized: "No Paused Transfers")
        case .completed: String(localized: "No Completed Transfers")
        case .errors: String(localized: "No Errors")
        }
    }

    var symbolName: String {
        switch self {
        case .all: "tray.full"
        case .active: "bolt.fill"
        case .downloading: "arrow.down.circle.fill"
        case .seeding: "arrow.up.circle.fill"
        case .paused: "pause.circle.fill"
        case .completed: "checkmark.circle.fill"
        case .errors: "exclamationmark.triangle.fill"
        }
    }
}

enum TransferSort: String, CaseIterable, Identifiable, Sendable {
    case queueOrder = "Queue Order"
    case name = "Name"
    case state = "State"
    case progress = "Progress"
    case eta = "ETA"
    case activity = "Activity"
    case dateAdded = "Date Added"
    case size = "Size"
    case tracker = "Tracker"
    case ratio = "Ratio"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .queueOrder: String(localized: "Queue Order")
        case .name: String(localized: "Name")
        case .state: String(localized: "State")
        case .progress: String(localized: "Progress")
        case .eta: String(localized: "ETA")
        case .activity: String(localized: "Activity")
        case .dateAdded: String(localized: "Date Added")
        case .size: String(localized: "Size")
        case .tracker: String(localized: "Tracker")
        case .ratio: String(localized: "Ratio")
        }
    }
}

enum GroupFilter: Hashable, Sendable {
    case all
    case none
    case group(UUID)
}

enum ListBarStyle: String, CaseIterable, Identifiable, Sendable {
    case standard = "Standard"
    case pieces = "Pieces Bar"
    case availability = "Availability"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: String(localized: "Standard Progress Bar")
        case .pieces: String(localized: "Pieces Bar")
        case .availability: String(localized: "Availability")
        }
    }
}

enum StatusBarMetric: String, CaseIterable, Identifiable, Sendable {
    case totalRatio = "RatioTotal"
    case sessionRatio = "RatioSession"
    case totalTransfer = "TransferTotal"
    case sessionTransfer = "TransferSession"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .totalRatio: String(localized: "Total Ratio")
        case .sessionRatio: String(localized: "Session Ratio")
        case .totalTransfer: String(localized: "Total Transfer")
        case .sessionTransfer: String(localized: "Session Transfer")
        }
    }
}

enum RemovalPromptMode: String, CaseIterable, Identifiable, Sendable {
    case always = "Always"
    case activeOnly = "Active Transfers"
    case downloadingOnly = "Downloading Transfers"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .always: String(localized: "Always")
        case .activeOnly: String(localized: "Active Transfers")
        case .downloadingOnly: String(localized: "Only Downloading")
        }
    }
}

enum PeerSortOption: String, CaseIterable, Identifiable, Sendable {
    case downloadSpeed = "Download Speed"
    case uploadSpeed = "Upload Speed"
    case progress = "Progress"
    case address = "IP Address"
    case client = "Client"
    case flags = "Flags"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .downloadSpeed: String(localized: "Download Speed")
        case .uploadSpeed: String(localized: "Upload Speed")
        case .progress: String(localized: "Progress")
        case .address: String(localized: "IP Address")
        case .client: String(localized: "Client")
        case .flags: String(localized: "Flags")
        }
    }
}

struct PeerFlagDescription: Identifiable, Sendable {
    let code: String
    let meaning: String
    var id: String { code }

    static let all: [PeerFlagDescription] = [
        .init(code: "O", meaning: String(localized: "Optimistic unchoke")),
        .init(code: "D", meaning: String(localized: "Downloading from this peer")),
        .init(code: "d", meaning: String(localized: "We would download, but peer won't send")),
        .init(code: "U", meaning: String(localized: "Uploading to this peer")),
        .init(code: "u", meaning: String(localized: "Peer wants to download, but we aren't sending")),
        .init(code: "K", meaning: String(localized: "Peer has unchoked us, but we are not interested")),
        .init(code: "?", meaning: String(localized: "We unchoked this peer, but they are not interested")),
        .init(code: "E", meaning: String(localized: "Encrypted connection")),
        .init(code: "H", meaning: String(localized: "Peer discovered via DHT")),
        .init(code: "h", meaning: String(localized: "Peer supports NAT holepunching")),
        .init(code: "X", meaning: String(localized: "Peer discovered via Peer Exchange (PEX)")),
        .init(code: "I", meaning: String(localized: "Incoming connection")),
        .init(code: "T", meaning: String(localized: "Peer is connected over µTP")),
    ]
}

enum TransferRowStyle: String, CaseIterable, Identifiable, Sendable {
    case detailed = "Detailed"
    case compact = "Compact"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .detailed: String(localized: "Detailed")
        case .compact: String(localized: "Compact")
        }
    }
}

// MARK: - Transfer Groups (Mac GroupsController parity)

enum GroupColorPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case red, orange, yellow, green, teal, blue, indigo, purple, pink, gray

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .teal: .teal
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .gray: .gray
        }
    }

    var title: String {
        switch self {
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .teal: String(localized: "Teal")
        case .blue: String(localized: "Blue")
        case .indigo: String(localized: "Indigo")
        case .purple: String(localized: "Purple")
        case .pink: String(localized: "Pink")
        case .gray: String(localized: "Gray")
        }
    }
}

struct GroupColorRGBA: Codable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    var color: Color { Color(red: red, green: green, blue: blue, opacity: alpha) }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init?(color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        red = Double(r)
        green = Double(g)
        blue = Double(b)
        alpha = Double(a)
    }
}

enum GroupRuleField: String, CaseIterable, Identifiable, Codable, Sendable {
    case name = "Name"
    case comment = "Comment"
    case anyFile = "Any File"
    case tracker = "Tracker"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .comment: String(localized: "Comment")
        case .anyFile: String(localized: "Any File")
        case .tracker: String(localized: "Tracker")
        }
    }
}

enum GroupRuleOperator: String, CaseIterable, Identifiable, Codable, Sendable {
    case contains = "Contains"
    case startsWith = "Starts With"
    case endsWith = "Ends With"
    case equals = "Equals"
    case notEquals = "Is Not"
    case matches = "Matches"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .contains: String(localized: "Contains")
        case .startsWith: String(localized: "Starts With")
        case .endsWith: String(localized: "Ends With")
        case .equals: String(localized: "Is")
        case .notEquals: String(localized: "Is Not")
        case .matches: String(localized: "Matches")
        }
    }

    func matches(value: String, pattern: String) -> Bool {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lhs = value.lowercased()
        let rhs = trimmed.lowercased()
        switch self {
        case .contains: return lhs.contains(rhs)
        case .startsWith: return lhs.hasPrefix(rhs)
        case .endsWith: return lhs.hasSuffix(rhs)
        case .equals: return lhs == rhs
        case .notEquals: return lhs != rhs
        case .matches:
            guard let regex = try? NSRegularExpression(pattern: trimmed, options: [.caseInsensitive]) else { return false }
            let range = NSRange(value.startIndex..<value.endIndex, in: value)
            return regex.firstMatch(in: value, options: [], range: range) != nil
        }
    }
}

enum GroupRuleMatchMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case any = "Any"
    case all = "All"
    case none = "None"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: String(localized: "Any")
        case .all: String(localized: "All")
        case .none: String(localized: "None")
        }
    }

    func evaluate(_ results: [Bool]) -> Bool {
        guard !results.isEmpty else { return false }
        switch self {
        case .any: return results.contains(true)
        case .all: return results.allSatisfy { $0 }
        case .none: return !results.contains(true)
        }
    }
}

struct GroupAutoAssignRule: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var field: GroupRuleField = .name
    var op: GroupRuleOperator = .contains
    var value: String = ""

    func matches(name: String, trackers: [String], comment: String = "", files: [String] = []) -> Bool {
        switch field {
        case .name:
            return op.matches(value: name, pattern: value)
        case .comment:
            return op.matches(value: comment, pattern: value)
        case .anyFile:
            if op == .notEquals {
                return !files.isEmpty && files.allSatisfy { op.matches(value: $0, pattern: value) }
            }
            return files.contains { op.matches(value: $0, pattern: value) }
        case .tracker:
            if op == .notEquals {
                return !trackers.isEmpty && trackers.allSatisfy { op.matches(value: $0, pattern: value) }
            }
            return trackers.contains { op.matches(value: $0, pattern: value) }
        }
    }
}

struct GroupRuleGroup: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var matchMode: GroupRuleMatchMode = .all
    var rules: [GroupAutoAssignRule] = [GroupAutoAssignRule()]

    func matches(name: String, trackers: [String], comment: String = "", files: [String] = []) -> Bool {
        let active = rules.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !active.isEmpty else { return false }
        return matchMode.evaluate(active.map { $0.matches(name: name, trackers: trackers, comment: comment, files: files) })
    }
}

struct TransferGroup: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var colorPreset: GroupColorPreset
    var customColor: GroupColorRGBA? = nil
    var usesCustomSubfolder: Bool = false
    var customSubfolder: String = ""
    var usesAutoAssignRules: Bool = false
    var matchAllRules: Bool = false
    var matchMode: GroupRuleMatchMode = .any
    var rules: [GroupAutoAssignRule] = []
    var subGroups: [GroupRuleGroup] = []

    var displayColor: Color {
        customColor?.color ?? colorPreset.color
    }

    var effectiveRuleCount: Int {
        rules.count + subGroups.reduce(0) { $0 + $1.rules.count }
    }

    init(
        id: UUID = UUID(),
        name: String,
        colorPreset: GroupColorPreset,
        customColor: GroupColorRGBA? = nil,
        usesCustomSubfolder: Bool = false,
        customSubfolder: String = "",
        usesAutoAssignRules: Bool = false,
        matchAllRules: Bool = false,
        matchMode: GroupRuleMatchMode = .any,
        rules: [GroupAutoAssignRule] = [],
        subGroups: [GroupRuleGroup] = []
    ) {
        self.id = id
        self.name = name
        self.colorPreset = colorPreset
        self.customColor = customColor
        self.usesCustomSubfolder = usesCustomSubfolder
        self.customSubfolder = customSubfolder
        self.usesAutoAssignRules = usesAutoAssignRules
        let resolvedMode: GroupRuleMatchMode = (matchMode == .any && matchAllRules) ? .all : matchMode
        self.matchMode = resolvedMode
        self.matchAllRules = resolvedMode == .all
        self.rules = rules
        self.subGroups = subGroups
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, colorPreset, customColor, usesCustomSubfolder, customSubfolder
        case usesAutoAssignRules, matchAllRules, matchMode, rules, subGroups
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        colorPreset = try c.decode(GroupColorPreset.self, forKey: .colorPreset)
        customColor = try c.decodeIfPresent(GroupColorRGBA.self, forKey: .customColor)
        usesCustomSubfolder = try c.decodeIfPresent(Bool.self, forKey: .usesCustomSubfolder) ?? false
        customSubfolder = try c.decodeIfPresent(String.self, forKey: .customSubfolder) ?? ""
        usesAutoAssignRules = try c.decodeIfPresent(Bool.self, forKey: .usesAutoAssignRules) ?? false
        let legacyAll = try c.decodeIfPresent(Bool.self, forKey: .matchAllRules) ?? false
        matchMode = try c.decodeIfPresent(GroupRuleMatchMode.self, forKey: .matchMode) ?? (legacyAll ? .all : .any)
        matchAllRules = matchMode == .all
        rules = try c.decodeIfPresent([GroupAutoAssignRule].self, forKey: .rules) ?? []
        subGroups = try c.decodeIfPresent([GroupRuleGroup].self, forKey: .subGroups) ?? []
    }

    func matchesAutoAssign(
        name: String,
        trackers: [String],
        comment: String = "",
        files: [String] = [],
        hasMetadata: Bool = true
    ) -> Bool {
        guard usesAutoAssignRules else { return false }
        let activeTop = rules.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let activeSubRules = subGroups.flatMap { group in
            group.rules.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        // Magnets without metadata have no files or comment yet; wait until metadata arrives before matching rules that inspect them.
        if !hasMetadata && (activeTop + activeSubRules).contains(where: { $0.field == .anyFile || $0.field == .comment }) {
            return false
        }
        var results = activeTop.map { $0.matches(name: name, trackers: trackers, comment: comment, files: files) }
        for sub in subGroups where !sub.rules.isEmpty {
            let active = sub.rules.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !active.isEmpty {
                results.append(sub.matches(name: name, trackers: trackers, comment: comment, files: files))
            }
        }
        return matchMode.evaluate(results)
    }
}

/// A transfer, or a file or folder in one, that is about to get another name.
struct RenameRequest: Identifiable, Hashable {
    let transferID: Int
    /// The path in the transfer, beginning with the transfer's own name.
    let path: String
    let isFolder: Bool
    var id: String { "\(transferID)/\(path)" }

    init(transferID: Int, path: String, isFolder: Bool) {
        self.transferID = transferID
        self.path = path
        self.isFolder = isFolder
    }

    init(_ item: TorrentItem) {
        // Without its details, nobody knows yet whether a magnet link is a file.
        self.init(transferID: item.id, path: item.name, isFolder: item.isFolder || !item.hasMetadata)
    }

    var fullName: String { path.split(separator: "/").last.map(String.init) ?? path }

    /// The ending that tells iOS what kind of file it is. "2.0" in a name is not one.
    var ending: String {
        let ending = (fullName as NSString).pathExtension
        let isEnding = (1...8).contains(ending.count) && ending.contains(where: \.isLetter)
            && ending.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return isFolder || !isEnding ? "" : ending
    }

    var editableName: String { ending.isEmpty ? fullName : (fullName as NSString).deletingPathExtension }

    func newName(from text: String) -> String? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains("/"), !typed.hasPrefix(".") else { return nil }
        if ending.isEmpty || typed.lowercased().hasSuffix(".\(ending.lowercased())") { return typed }
        return "\(typed).\(ending)"
    }
}

/// Asks for the screen that moves transfers to another folder.
struct MoveRequest: Identifiable, Hashable {
    let id = UUID()
    let ids: [Int]
}

/// What a transfer is doing, in the words shown everywhere.
enum TransferPhase: Hashable, Sendable {
    case paused, waiting, checking, gettingDetails, findingPeers, offline, trackersUnreachable, tryingPeers, noPeersFound, connecting, nothingArriving, downloading, finishing,
        seeding

    var label: String {
        switch self {
        case .paused: String(localized: "Paused")
        case .waiting: String(localized: "Waiting")
        case .checking: String(localized: "Checking existing data")
        case .gettingDetails: String(localized: "Getting details")
        case .findingPeers: String(localized: "Finding peers")
        case .offline: String(localized: "No internet connection")
        case .trackersUnreachable: String(localized: "Can't reach the trackers")
        case .tryingPeers: String(localized: "Trying to reach peers")
        case .noPeersFound: String(localized: "The trackers know of no peers")
        case .connecting: String(localized: "Waiting for data")
        case .nothingArriving: String(localized: "Stalled")
        case .downloading: String(localized: "Downloading")
        case .finishing: String(localized: "Waiting for the last pieces")
        case .seeding: String(localized: "Seeding")
        }
    }
}

extension TransferPhase {
    /// Nobody is connected yet.
    var isSearching: Bool {
        [.findingPeers, .offline, .trackersUnreachable, .tryingPeers, .noPeersFound].contains(self)
    }
}

/// Why a download has nobody to download from. It claims only what is known.
enum SearchResult: Hashable, Sendable {
    case offline, trackersUnreachable, tryingPeers, noPeersFound

    var phase: TransferPhase {
        switch self {
        case .offline: .offline
        case .trackersUnreachable: .trackersUnreachable
        case .tryingPeers: .tryingPeers
        case .noPeersFound: .noPeersFound
        }
    }

    /// `nil` when the search has no answer yet.
    init?(isOnline: Bool, peersKnown: Int, trackers: [TorrentTrackerItem]) {
        let asked = trackers.filter { !$0.isBackup }
        if !isOnline {
            self = .offline
        } else if peersKnown > 0 {
            self = .tryingPeers
        } else if asked.isEmpty || asked.contains(where: { !$0.hasAnnounced }) {
            return nil
        } else if asked.allSatisfy({ !$0.lastAnnounceSucceeded }) {
            self = .trackersUnreachable
        } else if asked.allSatisfy({ $0.lastAnnounceSucceeded && $0.lastAnnouncePeerCount == 0 && $0.seederCount <= 0 && $0.leecherCount <= 0 }) {
            self = .noPeersFound
        } else {
            return nil
        }
    }
}

/// What the list as a whole is doing, counted once per change. It stays equal while only speeds and progress change,
/// so a view that shows a count isn't drawn again every second.
struct TransferCounts: Equatable, Sendable {
    private(set) var matching: [TransferFilter: Int] = [:]
    /// Everything that isn't paused, also what waits or is being checked.
    private(set) var running = 0
    private(set) var completedRemovable = 0
    private(set) var phases: Set<TransferPhase> = []
    private(set) var hasHeld = false

    init(_ items: [TorrentItem] = []) {
        for item in items {
            for filter in TransferFilter.allCases where filter.includes(item) { matching[filter, default: 0] += 1 }
            if item.status.isActive { running += 1 }
            if item.isComplete && (item.status == .stopped || item.isFinished) { completedRemovable += 1 }
            if item.heldBy != nil { hasHeld = true }
            phases.insert(item.phase)
        }
    }

    subscript(filter: TransferFilter) -> Int { matching[filter] ?? 0 }
}

// MARK: - Core Torrent Value Model

struct TorrentItem: Identifiable, Hashable, Sendable {
    let id: Int
    let hashString: String
    let name: String
    let comment: String
    let creator: String
    let source: String
    var downloadDir: String
    var currentDir: String
    let errorString: String

    let status: TorrentStatusKind
    let errorType: Int
    let priority: TorrentPriorityLevel
    let isPrivate: Bool
    let isFolder: Bool
    let hasMetadata: Bool
    let isFinished: Bool
    /// The engine's own judgment, which it only makes when the queue ignores stalled transfers.
    let isStalled: Bool
    /// Connected to peers, but nothing has arrived for a while.
    var isQuiet = false
    /// Paused because the files that were there before don't match, and nobody has said what to do with them.
    var awaitsFileChoice = false
    /// The rule that paused it, which also resumes it.
    var heldBy: UsageRules.Condition?
    /// The folder outside Transmission that has a copy.
    var copiedTo: String?
    /// How far the comparison with files that were there before is, while it runs.
    var existingFilesProgress: Double?
    let isSequentialDownload: Bool
    let labels: [String]
    let canManualAnnounce: Bool
    /// The engine starts it by itself once its files are checked, also when Remote Access asked for that.
    var startsWhenChecked = false

    let totalSize: UInt64
    let sizeWhenDone: UInt64
    let leftUntilDone: UInt64
    let desiredAvailable: UInt64
    let haveValid: UInt64
    let haveUnchecked: UInt64
    let downloadedEver: UInt64
    let uploadedEver: UInt64
    let corruptEver: UInt64
    let pieceSize: UInt32
    let pieceCount: UInt32
    let fileCount: Int
    let trackerCount: Int
    let webSeedCount: Int

    let percentComplete: Double
    let percentDone: Double
    let metadataPercentComplete: Double
    let recheckProgress: Double
    let seedRatioPercentDone: Double
    let uploadRatio: Double

    let downloadSpeed: UInt64
    let uploadSpeed: UInt64
    let eta: Int
    let etaIdle: Int
    let queuePosition: Int

    let peersConnected: Int
    let peersSendingToUs: Int
    let peersGettingFromUs: Int
    let webSeedsSendingToUs: Int

    let peersFromIncoming: Int
    let peersFromTracker: Int
    let peersFromDHT: Int
    let peersFromPEX: Int
    let peersFromResume: Int
    let peersFromLTEP: Int

    let addedDate: Date?
    let doneDate: Date?
    let activityDate: Date?
    let dateCreated: Date?
    let secondsDownloading: Int
    let secondsSeeding: Int

    let usesDownloadLimit: Bool
    let downloadLimitKBps: Int
    let usesUploadLimit: Bool
    let uploadLimitKBps: Int
    let usesSessionLimits: Bool
    let ratioMode: Int
    let ratioLimit: Double
    let idleMode: Int
    let idleLimitMinutes: Int
    let peerLimit: Int
    let trackerHosts: [String]

    /// Set after a while without a single connection. The engine does not report how long it has looked.
    var peersKnown = 0
    /// What a search that has found no one for a while has come to.
    var searchResult: SearchResult?

    var isMagnetPending: Bool { !hasMetadata }
    var hasError: Bool { errorType != 0 && !errorString.isEmpty }
    /// A problem with the files on this device. Everything else is about trackers, and peers can be found without them.
    var hasFileError: Bool { errorType >= 3 && !errorString.isEmpty }
    var trackerMessage: String? { hasError && !hasFileError ? errorString : nil }

    var phase: TransferPhase {
        switch status {
        case .stopped: return .paused
        case .checkWait, .checking: return .checking
        case .downloadWait, .seedWait: return .waiting
        case .seeding: return .seeding
        case .downloading:
            // The engine asks one peer for each last piece, and tries another only after 25 seconds.
            if hasMetadata, peersConnected > 0, percentDone >= 0.99, leftUntilDone < 20_000_000, downloadSpeed < 50_000 {
                return .finishing
            }
            if downloadSpeed > 0 { return .downloading }
            if peersConnected == 0 && webSeedsSendingToUs == 0 { return searchResult?.phase ?? .findingPeers }
            if !hasMetadata { return .gettingDetails }
            return isStalled || isQuiet ? .nothingArriving : .connecting
        }
    }
    var isComplete: Bool { leftUntilDone == 0 && hasMetadata && sizeWhenDone > 0 }
    var isTransmitting: Bool { downloadSpeed > 0 || uploadSpeed > 0 }

    var displayProgress: Double {
        switch status {
        case .checking, .checkWait:
            return recheckProgress
        default:
            if !hasMetadata {
                return metadataPercentComplete
            }
            return percentDone
        }
    }

    var barColor: Color {
        if hasFileError {
            return TransmissionTheme.errorRed
        }
        switch status {
        case .stopped:
            return isFinished ? TransmissionTheme.ratioSeedLightGreen : TransmissionTheme.pausedGray
        case .checkWait, .checking:
            return TransmissionTheme.checkingYellow
        case .downloadWait, .downloading:
            return hasMetadata ? TransmissionTheme.downloadingBlue : TransmissionTheme.magnetRed
        case .seedWait, .seeding:
            return seedRatioPercentDone < 1.0 && ratioMode != 2
                ? TransmissionTheme.ratioSeedLightGreen
                : TransmissionTheme.seedingGreen
        }
    }

    var statusLine: String {
        if hasFileError {
            if errorString.contains(String(cString: strerror(ENOSPC))) {
                return String(localized: "Not enough remaining disk space. Free some space, then resume.")
            }
            return errorString
        }
        if phase == .gettingDetails {
            return String(localized: "Getting details (\(TRFormat.percent(metadataPercentComplete)))")
        }
        switch status {
        case .stopped:
            if isFinished {
                return String(localized: "Seeding complete • Ratio \(TRFormat.ratio(uploadRatio))")
            }
            if let existingFilesProgress { return String(localized: "Checking existing files (\(TRFormat.percent(existingFilesProgress)))") }
            if awaitsFileChoice { return String(localized: "Paused • Existing files don't match") }
            if let heldBy { return heldBy.pausedStatus }
            if isComplete, let copiedTo { return String(localized: "Completed • Copied to \"\(copiedTo)\"") }
            return isComplete ? String(localized: "Paused • Completed") : String(localized: "Paused • \(TRFormat.percent(percentDone))")
        case .checkWait:
            return String(localized: "Waiting to check existing data…")
        case .checking:
            return String(localized: "Checking existing data (\(TRFormat.percent(recheckProgress)))")
        case .downloadWait:
            return String(localized: "Waiting to download…")
        case .downloading where phase == .finishing:
            return String(localized: "Waiting for the last pieces from \(peersMoving) of \(peersConnected) peers")
        case .downloading where phase == .tryingPeers:
            return String(localized: "Trying \(peersKnown) peers")
        case .downloading where phase == .nothingArriving:
            return String(localized: "Stalled, downloading from \(peersMoving) of \(peersConnected) peers")
        case .downloading where phase.isSearching:
            return phase.label
        case .downloading:
            var parts = [String(localized: "Downloading from \(peersMoving) of \(peersConnected) peers")]
            if webSeedsSendingToUs > 0 { parts.append(String(localized: "\(webSeedsSendingToUs) web seeds")) }
            if eta > 0 { parts.append(TRFormat.eta(eta)) }
            return parts.joined(separator: " · ")
        case .seedWait:
            return String(localized: "Waiting to seed…")
        case .seeding:
            return "\(seedingPhrase) · \(String(localized: "Ratio \(TRFormat.ratio(uploadRatio))"))"
        }
    }

    /// `statusLine` for narrow cards, where the speeds beside it leave less room.
    var shortStatusLine: String {
        guard !hasFileError else { return statusLine }
        switch phase {
        case .downloading:
            return eta > 0
                ? "\(String(localized: "\(peersMoving) of \(peersConnected) peers")) · \(TRFormat.eta(eta))"
                : String(localized: "From \(peersMoving) of \(peersConnected) peers")
        case .seeding: return seedingPhrase
        case .finishing: return phase.label
        default: return statusLine
        }
    }

    /// In the Mac app's words, such as "3 of 14 peers".
    private var seedingPhrase: String { String(localized: "Seeding to \(peersMoving) of \(peersConnected) peers") }

    var doneBytes: UInt64 {
        sizeWhenDone >= leftUntilDone ? sizeWhenDone - leftUntilDone : 0
    }

    /// Peers exchanging data with us.
    private var peersMoving: Int { isComplete ? peersGettingFromUs : peersSendingToUs }

    /// The same, out of all connected ones.
    var peersSummary: String {
        String(localized: "\(peersMoving) of \(peersConnected)", comment: "Peers exchanging data, out of all connected ones.")
    }

    var progressSummary: String {
        if !hasMetadata {
            return String(localized: "Magnet link")
        }
        let have = sizeWhenDone >= leftUntilDone ? (sizeWhenDone - leftUntilDone) : haveValid
        if isComplete {
            return "\(TRFormat.bytes(sizeWhenDone)) · ↑ \(TRFormat.bytes(uploadedEver))"
        }
        return "\(TRFormat.bytes(have)) / \(TRFormat.bytes(sizeWhenDone)) · \(TRFormat.percent(percentDone))"
    }

    /// `progressSummary` for narrow cards: the total size goes first so the percentage always shows.
    var shortProgressSummary: String {
        guard hasMetadata, !isComplete else { return progressSummary }
        return "\(TRFormat.bytes(sizeWhenDone)) · \(TRFormat.percent(percentDone))"
    }

    init(snapshot s: TRTorrentSnapshot) {
        id = s.torrentId
        hashString = s.hashString
        name = s.name
        comment = s.comment
        creator = s.creator
        source = s.source
        downloadDir = s.downloadDir
        currentDir = s.currentDir
        // The engine's advice is for a desktop: it mentions drives and a command this app does not have.
        errorString = s.errorString.hasPrefix("No data found!")
            ? String(localized: "The files are missing. Put them back in the Files app, or use Verify Local Data and then resume to download them again.")
            : s.errorString
        status = TorrentStatusKind(rawValue: s.activity.rawValue) ?? .stopped
        errorType = s.errorType.rawValue
        priority = TorrentPriorityLevel(rawValue: s.priority.rawValue) ?? .normal
        isPrivate = s.isPrivate
        isFolder = s.isFolder
        hasMetadata = s.hasMetadata
        isFinished = s.isFinished
        isStalled = s.isStalled
        isSequentialDownload = s.isSequentialDownload
        labels = s.labels
        canManualAnnounce = s.canManualAnnounce
        startsWhenChecked = s.startsWhenChecked
        totalSize = s.totalSize
        sizeWhenDone = s.sizeWhenDone
        leftUntilDone = s.leftUntilDone
        desiredAvailable = s.desiredAvailable
        haveValid = s.haveValid
        haveUnchecked = s.haveUnchecked
        downloadedEver = s.downloadedEver
        uploadedEver = s.uploadedEver
        corruptEver = s.corruptEver
        pieceSize = s.pieceSize
        pieceCount = s.pieceCount
        fileCount = Int(s.fileCount)
        trackerCount = Int(s.trackerCount)
        webSeedCount = Int(s.webSeedCount)
        percentComplete = s.percentComplete
        percentDone = s.percentDone
        metadataPercentComplete = s.metadataPercentComplete
        recheckProgress = s.recheckProgress
        seedRatioPercentDone = s.seedRatioPercentDone
        uploadRatio = s.uploadRatio
        downloadSpeed = s.downloadSpeedBytesPerSec
        uploadSpeed = s.uploadSpeedBytesPerSec
        eta = s.eta
        etaIdle = s.etaIdle
        queuePosition = Int(s.queuePosition)
        peersConnected = s.peersConnected
        peersKnown = s.peersKnown
        peersSendingToUs = s.peersSendingToUs
        peersGettingFromUs = s.peersGettingFromUs
        webSeedsSendingToUs = s.webSeedsSendingToUs
        peersFromIncoming = s.peersFromIncoming
        peersFromTracker = s.peersFromTracker
        peersFromDHT = s.peersFromDHT
        peersFromPEX = s.peersFromPEX
        peersFromResume = s.peersFromResume
        peersFromLTEP = s.peersFromLTEP
        addedDate = s.addedDate
        doneDate = s.doneDate
        activityDate = s.activityDate
        dateCreated = s.dateCreated
        secondsDownloading = s.secondsDownloading
        secondsSeeding = s.secondsSeeding
        usesDownloadLimit = s.usesDownloadLimit
        downloadLimitKBps = Int(s.downloadLimitKBps)
        usesUploadLimit = s.usesUploadLimit
        uploadLimitKBps = Int(s.uploadLimitKBps)
        usesSessionLimits = s.usesSessionLimits
        ratioMode = s.ratioMode.rawValue
        ratioLimit = s.ratioLimit
        idleMode = s.idleMode.rawValue
        idleLimitMinutes = Int(s.idleLimitMinutes)
        peerLimit = Int(s.peerLimit)
        trackerHosts = s.trackerHosts
    }

    init(
        id: Int,
        hashString: String,
        name: String,
        comment: String = "",
        creator: String = "",
        source: String = "",
        downloadDir: String = "",
        currentDir: String = "",
        errorString: String = "",
        status: TorrentStatusKind,
        errorType: Int = 0,
        priority: TorrentPriorityLevel = .normal,
        isPrivate: Bool = false,
        isFolder: Bool = true,
        hasMetadata: Bool = true,
        isFinished: Bool = false,
        isStalled: Bool = false,
        isSequentialDownload: Bool = false,
        labels: [String] = [],
        canManualAnnounce: Bool = true,
        totalSize: UInt64,
        sizeWhenDone: UInt64,
        leftUntilDone: UInt64,
        desiredAvailable: UInt64 = 0,
        haveValid: UInt64 = 0,
        haveUnchecked: UInt64 = 0,
        downloadedEver: UInt64 = 0,
        uploadedEver: UInt64 = 0,
        corruptEver: UInt64 = 0,
        pieceSize: UInt32 = 262_144,
        pieceCount: UInt32 = 100,
        fileCount: Int = 1,
        trackerCount: Int = 1,
        webSeedCount: Int = 0,
        percentComplete: Double,
        percentDone: Double,
        metadataPercentComplete: Double = 1.0,
        recheckProgress: Double = 0,
        seedRatioPercentDone: Double = 0,
        uploadRatio: Double = 0,
        downloadSpeed: UInt64 = 0,
        uploadSpeed: UInt64 = 0,
        eta: Int = -1,
        etaIdle: Int = -1,
        queuePosition: Int = 0,
        peersConnected: Int = 0,
        peersSendingToUs: Int = 0,
        peersGettingFromUs: Int = 0,
        webSeedsSendingToUs: Int = 0,
        peersFromIncoming: Int = 0,
        peersFromTracker: Int = 0,
        peersFromDHT: Int = 0,
        peersFromPEX: Int = 0,
        peersFromResume: Int = 0,
        peersFromLTEP: Int = 0,
        addedDate: Date? = .now,
        doneDate: Date? = nil,
        activityDate: Date? = .now,
        dateCreated: Date? = nil,
        secondsDownloading: Int = 0,
        secondsSeeding: Int = 0,
        usesDownloadLimit: Bool = false,
        downloadLimitKBps: Int = 100,
        usesUploadLimit: Bool = false,
        uploadLimitKBps: Int = 50,
        usesSessionLimits: Bool = true,
        ratioMode: Int = 0,
        ratioLimit: Double = 2.0,
        idleMode: Int = 0,
        idleLimitMinutes: Int = 30,
        peerLimit: Int = 50,
        trackerHosts: [String] = []
    ) {
        self.id = id
        self.hashString = hashString
        self.name = name
        self.comment = comment
        self.creator = creator
        self.source = source
        self.downloadDir = downloadDir
        self.currentDir = currentDir
        self.errorString = errorString
        self.status = status
        self.errorType = errorType
        self.priority = priority
        self.isPrivate = isPrivate
        self.isFolder = isFolder
        self.hasMetadata = hasMetadata
        self.isFinished = isFinished
        self.isStalled = isStalled
        self.isSequentialDownload = isSequentialDownload
        self.labels = labels
        self.canManualAnnounce = canManualAnnounce
        self.totalSize = totalSize
        self.sizeWhenDone = sizeWhenDone
        self.leftUntilDone = leftUntilDone
        self.desiredAvailable = desiredAvailable
        self.haveValid = haveValid
        self.haveUnchecked = haveUnchecked
        self.downloadedEver = downloadedEver
        self.uploadedEver = uploadedEver
        self.corruptEver = corruptEver
        self.pieceSize = pieceSize
        self.pieceCount = pieceCount
        self.fileCount = fileCount
        self.trackerCount = trackerCount
        self.webSeedCount = webSeedCount
        self.percentComplete = percentComplete
        self.percentDone = percentDone
        self.metadataPercentComplete = metadataPercentComplete
        self.recheckProgress = recheckProgress
        self.seedRatioPercentDone = seedRatioPercentDone
        self.uploadRatio = uploadRatio
        self.downloadSpeed = downloadSpeed
        self.uploadSpeed = uploadSpeed
        self.eta = eta
        self.etaIdle = etaIdle
        self.queuePosition = queuePosition
        self.peersConnected = peersConnected
        self.peersSendingToUs = peersSendingToUs
        self.peersGettingFromUs = peersGettingFromUs
        self.webSeedsSendingToUs = webSeedsSendingToUs
        self.peersFromIncoming = peersFromIncoming
        self.peersFromTracker = peersFromTracker
        self.peersFromDHT = peersFromDHT
        self.peersFromPEX = peersFromPEX
        self.peersFromResume = peersFromResume
        self.peersFromLTEP = peersFromLTEP
        self.addedDate = addedDate
        self.doneDate = doneDate
        self.activityDate = activityDate
        self.dateCreated = dateCreated
        self.secondsDownloading = secondsDownloading
        self.secondsSeeding = secondsSeeding
        self.usesDownloadLimit = usesDownloadLimit
        self.downloadLimitKBps = downloadLimitKBps
        self.usesUploadLimit = usesUploadLimit
        self.uploadLimitKBps = uploadLimitKBps
        self.usesSessionLimits = usesSessionLimits
        self.ratioMode = ratioMode
        self.ratioLimit = ratioLimit
        self.idleMode = idleMode
        self.idleLimitMinutes = idleLimitMinutes
        self.peerLimit = peerLimit
        self.trackerHosts = trackerHosts
    }
}

// MARK: - Inspector Detail Models

struct TorrentFileItem: Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    let length: UInt64
    let have: UInt64
    let progress: Double
    let priority: TorrentPriorityLevel
    let wanted: Bool

    var displayName: String {
        (name as NSString).lastPathComponent
    }

    /// As on the Mac, a finished file is always checked.
    var isChecked: Bool { wanted || isFinished }
    var isFinished: Bool { have >= length }

    init(snapshot s: TRFileSnapshot) {
        id = Int(s.index)
        name = s.name
        length = s.length
        have = s.have
        progress = s.progress
        priority = TorrentPriorityLevel(rawValue: s.priority.rawValue) ?? .normal
        wanted = s.wanted
    }

    init(id: Int, name: String, length: UInt64, have: UInt64, progress: Double, priority: TorrentPriorityLevel, wanted: Bool) {
        self.id = id
        self.name = name
        self.length = length
        self.have = have
        self.progress = progress
        self.priority = priority
        self.wanted = wanted
    }
}

/// A file or folder with how deep it is, so the list only builds the rows on screen.
struct FileTreeRow: Identifiable {
    let node: FileTreeNode
    let depth: Int
    var id: String { node.id }
}

extension [FileTreeNode] {
    func rows(collapsed: Set<String>, depth: Int = 0) -> [FileTreeRow] {
        flatMap { node in
            [FileTreeRow(node: node, depth: depth)]
                + (collapsed.contains(node.id) ? [] : node.children.rows(collapsed: collapsed, depth: depth + 1))
        }
    }
}

struct FileTreeNode: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let fullPath: String
    let isFolder: Bool
    let fileIndex: Int?
    let fileIndexes: [Int]
    let totalSize: UInt64
    let haveSize: UInt64
    let wantedCount: Int
    let priority: TorrentPriorityLevel?
    let children: [FileTreeNode]

    var progress: Double {
        totalSize > 0 ? Double(haveSize) / Double(totalSize) : 1.0
    }

    var isFinished: Bool { haveSize >= totalSize }
    var allWanted: Bool { !fileIndexes.isEmpty && wantedCount == fileIndexes.count }
    var noneWanted: Bool { wantedCount == 0 }

    static func buildTree(from files: [TorrentFileItem]) -> [FileTreeNode] {
        final class Builder {
            let name: String
            let fullPath: String
            var file: TorrentFileItem?
            var children: [String: Builder] = [:]

            init(name: String, fullPath: String) {
                self.name = name
                self.fullPath = fullPath
            }

            func toNode() -> FileTreeNode {
                if let file {
                    return FileTreeNode(
                        id: "file-\(file.id)",
                        name: name,
                        fullPath: fullPath,
                        isFolder: false,
                        fileIndex: file.id,
                        fileIndexes: [file.id],
                        totalSize: file.length,
                        haveSize: file.have,
                        wantedCount: file.isChecked ? 1 : 0,
                        priority: file.priority,
                        children: []
                    )
                }

                let childNodes = children.values
                    .map { $0.toNode() }
                    .sorted { lhs, rhs in
                        if lhs.isFolder != rhs.isFolder {
                            return lhs.isFolder
                        }
                        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                    }

                let indexes = childNodes.flatMap(\.fileIndexes)
                let total = childNodes.reduce(UInt64(0)) { $0 + $1.totalSize }
                let have = childNodes.reduce(UInt64(0)) { $0 + $1.haveSize }
                let wanted = childNodes.reduce(0) { $0 + $1.wantedCount }
                let priorities = Set(childNodes.map(\.priority))
                let uniformPriority: TorrentPriorityLevel? = priorities.count == 1 ? (priorities.first ?? nil) : nil

                return FileTreeNode(
                    id: "dir-\(fullPath)",
                    name: name,
                    fullPath: fullPath,
                    isFolder: true,
                    fileIndex: nil,
                    fileIndexes: indexes,
                    totalSize: total,
                    haveSize: have,
                    wantedCount: wanted,
                    priority: uniformPriority,
                    children: childNodes
                )
            }
        }

        let root = Builder(name: "", fullPath: "")
        for file in files {
            let parts = file.name.split(separator: "/").map(String.init)
            var current = root
            var runningPath = ""
            for (idx, part) in parts.enumerated() {
                runningPath = runningPath.isEmpty ? part : "\(runningPath)/\(part)"
                let child = current.children[part] ?? {
                    let b = Builder(name: part, fullPath: runningPath)
                    current.children[part] = b
                    return b
                }()
                if idx == parts.count - 1 {
                    child.file = file
                }
                current = child
            }
        }

        let topNodes = root.children.values
            .map { $0.toNode() }
            .sorted { lhs, rhs in
                if lhs.isFolder != rhs.isFolder { return lhs.isFolder }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }

        // If the torrent has a single top-level root folder matching the torrent, show its children directly
        if topNodes.count == 1, topNodes[0].isFolder {
            return topNodes[0].children
        }
        return topNodes
    }
}

struct TorrentTrackerItem: Identifiable, Hashable, Sendable {
    let id: UInt32
    let tier: Int
    let announceURL: String
    let scrapeURL: String
    let hostAndPort: String
    let siteName: String
    let lastAnnounceResult: String
    let lastScrapeResult: String
    let announceState: Int
    let scrapeState: Int
    let hasAnnounced: Bool
    let hasScraped: Bool
    let isBackup: Bool
    let lastAnnounceSucceeded: Bool
    let lastAnnounceTimedOut: Bool
    let lastScrapeSucceeded: Bool
    let seederCount: Int
    let leecherCount: Int
    let downloadCount: Int
    let lastAnnouncePeerCount: Int
    let lastAnnounceTime: Date?
    let nextAnnounceTime: Date?
    let lastScrapeTime: Date?

    var statusText: String {
        switch announceState {
        case 3: return String(localized: "Announcing…")
        case 2: return String(localized: "Queued to announce")
        case 0: return isBackup ? String(localized: "Backup tracker") : String(localized: "Inactive")
        default:
            if hasAnnounced {
                if lastAnnounceSucceeded {
                    return String(localized: "Working • \(lastAnnouncePeerCount) peers")
                } else if lastAnnounceTimedOut {
                    return String(localized: "Timed out")
                } else if !lastAnnounceResult.isEmpty {
                    return lastAnnounceResult
                }
                return String(localized: "Announce failed")
            }
            return String(localized: "Waiting to announce")
        }
    }

    init(snapshot s: TRTrackerSnapshot) {
        id = s.trackerId
        tier = Int(s.tier)
        announceURL = s.announceURL
        scrapeURL = s.scrapeURL
        hostAndPort = s.hostAndPort
        siteName = s.siteName
        lastAnnounceResult = s.lastAnnounceResult
        lastScrapeResult = s.lastScrapeResult
        announceState = s.announceState.rawValue
        scrapeState = s.scrapeState.rawValue
        hasAnnounced = s.hasAnnounced
        hasScraped = s.hasScraped
        isBackup = s.isBackup
        lastAnnounceSucceeded = s.lastAnnounceSucceeded
        lastAnnounceTimedOut = s.lastAnnounceTimedOut
        lastScrapeSucceeded = s.lastScrapeSucceeded
        seederCount = s.seederCount
        leecherCount = s.leecherCount
        downloadCount = s.downloadCount
        lastAnnouncePeerCount = Int(s.lastAnnouncePeerCount)
        lastAnnounceTime = s.lastAnnounceTime
        nextAnnounceTime = s.nextAnnounceTime
        lastScrapeTime = s.lastScrapeTime
    }

    init(
        id: UInt32,
        tier: Int,
        announceURL: String,
        hostAndPort: String,
        siteName: String,
        lastAnnounceResult: String,
        announceState: Int,
        hasAnnounced: Bool,
        isBackup: Bool = false,
        lastAnnounceSucceeded: Bool,
        seederCount: Int,
        leecherCount: Int,
        downloadCount: Int,
        lastAnnouncePeerCount: Int,
        lastAnnounceTime: Date? = .now,
        nextAnnounceTime: Date? = .now.addingTimeInterval(1200)
    ) {
        self.id = id
        self.tier = tier
        self.announceURL = announceURL
        self.scrapeURL = ""
        self.hostAndPort = hostAndPort
        self.siteName = siteName
        self.lastAnnounceResult = lastAnnounceResult
        self.lastScrapeResult = ""
        self.announceState = announceState
        self.scrapeState = 1
        self.hasAnnounced = hasAnnounced
        self.hasScraped = true
        self.isBackup = isBackup
        self.lastAnnounceSucceeded = lastAnnounceSucceeded
        self.lastAnnounceTimedOut = false
        self.lastScrapeSucceeded = true
        self.seederCount = seederCount
        self.leecherCount = leecherCount
        self.downloadCount = downloadCount
        self.lastAnnouncePeerCount = lastAnnouncePeerCount
        self.lastAnnounceTime = lastAnnounceTime
        self.nextAnnounceTime = nextAnnounceTime
        self.lastScrapeTime = lastAnnounceTime
    }
}

struct TorrentPeerItem: Identifiable, Hashable, Sendable {
    var id: String { "\(address):\(port)" }
    let address: String
    let port: UInt16
    let clientName: String
    let flagString: String
    let progress: Double
    let rateToClient: UInt64
    let rateToPeer: UInt64
    let isEncrypted: Bool
    let isUTP: Bool
    let isIncoming: Bool
    let isSeed: Bool

    init(snapshot s: TRPeerSnapshot) {
        address = s.address
        port = s.port
        clientName = s.clientName.isEmpty ? String(localized: "Unknown Client") : s.clientName
        flagString = s.flagString
        progress = s.progress
        rateToClient = s.rateToClientBytesPerSec
        rateToPeer = s.rateToPeerBytesPerSec
        isEncrypted = s.isEncrypted
        isUTP = s.isUTP
        isIncoming = s.isIncoming
        isSeed = s.isSeed
    }

    init(
        address: String,
        port: UInt16,
        clientName: String,
        flagString: String,
        progress: Double,
        rateToClient: UInt64,
        rateToPeer: UInt64,
        isEncrypted: Bool,
        isUTP: Bool,
        isIncoming: Bool = false,
        isSeed: Bool = false
    ) {
        self.address = address
        self.port = port
        self.clientName = clientName
        self.flagString = flagString
        self.progress = progress
        self.rateToClient = rateToClient
        self.rateToPeer = rateToPeer
        self.isEncrypted = isEncrypted
        self.isUTP = isUTP
        self.isIncoming = isIncoming
        self.isSeed = isSeed
    }
}

struct TorrentWebSeedItem: Identifiable, Hashable, Sendable {
    var id: String { url }
    let url: String
    let isDownloading: Bool
    let downloadBytesPerSec: UInt64

    init(snapshot s: TRWebSeedSnapshot) {
        url = s.url
        isDownloading = s.isDownloading
        downloadBytesPerSec = s.downloadBytesPerSec
    }

    init(url: String, isDownloading: Bool, downloadBytesPerSec: UInt64) {
        self.url = url
        self.isDownloading = isDownloading
        self.downloadBytesPerSec = downloadBytesPerSec
    }
}

// MARK: - Telemetry, Stats & Logs

struct SpeedSample: Identifiable, Hashable, Sendable {
    var id: Date { timestamp }
    let timestamp: Date
    let downloadBytesPerSec: UInt64
    let uploadBytesPerSec: UInt64

    init(timestamp: Date = .now, downloadBytesPerSec: UInt64, uploadBytesPerSec: UInt64) {
        self.timestamp = timestamp
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
    }
}

struct SessionStatsModel: Hashable, Sendable {
    let ratio: Double
    let uploadedBytes: UInt64
    let downloadedBytes: UInt64
    let filesAdded: UInt64
    let sessionCount: UInt64
    let secondsActive: Int

    init(snapshot s: TRSessionStatsSnapshot) {
        ratio = s.ratio
        uploadedBytes = s.uploadedBytes
        downloadedBytes = s.downloadedBytes
        filesAdded = s.filesAdded
        sessionCount = s.sessionCount
        secondsActive = s.secondsActive
    }

    init(ratio: Double = -1, uploadedBytes: UInt64 = 0, downloadedBytes: UInt64 = 0, filesAdded: UInt64 = 0, sessionCount: UInt64 = 1, secondsActive: Int = 0) {
        self.ratio = ratio
        self.uploadedBytes = uploadedBytes
        self.downloadedBytes = downloadedBytes
        self.filesAdded = filesAdded
        self.sessionCount = sessionCount
        self.secondsActive = secondsActive
    }
}

enum LogSeverity: Int, CaseIterable, Identifiable, Sendable {
    case error = 2
    case warn = 3
    case info = 4
    case debug = 5

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .error: String(localized: "Error")
        case .warn: String(localized: "Warning")
        case .info: String(localized: "Info")
        case .debug: String(localized: "Debug")
        }
    }

    var color: Color {
        switch self {
        case .error: TransmissionTheme.errorText
        case .warn: TransmissionTheme.checkingText
        case .info: TransmissionTheme.downloadingText
        case .debug: .secondary
        }
    }
}

struct LogEntryItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let level: LogSeverity
    let timestamp: Date
    let name: String
    let message: String

    init(snapshot s: TRLogEntrySnapshot) {
        id = UUID()
        switch s.level {
        case .critical, .error: level = .error
        case .warn: level = .warn
        case .info: level = .info
        default: level = .debug
        }
        timestamp = s.timestamp
        name = s.name
        message = s.message
    }

    init(level: LogSeverity, timestamp: Date = .now, name: String, message: String) {
        self.id = UUID()
        self.level = level
        self.timestamp = timestamp
        self.name = name
        self.message = message
    }
}

struct SessionSettingsModel: Equatable, Sendable {
    var downloadDir: String = ""
    var incompleteDir: String = ""
    var incompleteDirEnabled: Bool = false
    var renamePartialFiles: Bool = true
    var startAddedTorrents: Bool = true
    var verifyOnCompletion: Bool = true
    var defaultTrackers: String = ""

    var downloadSpeedLimited: Bool = false
    var downloadSpeedLimitKBps: Int = 2000
    var uploadSpeedLimited: Bool = false
    var uploadSpeedLimitKBps: Int = 500

    var altSpeedEnabled: Bool = false
    var altSpeedDownKBps: Int = 50
    var altSpeedUpKBps: Int = 50
    var altSpeedTimeEnabled: Bool = false
    var altSpeedTimeBeginMinutes: Int = 540
    var altSpeedTimeEndMinutes: Int = 1020
    var altSpeedTimeDayMask: Int = 127

    /// Whether the schedule wants Speed Limit Mode on at this time. A time that ends before it begins ends the next day.
    func speedLimitIsScheduled(at date: Date, calendar: Calendar = .current) -> Bool {
        guard altSpeedTimeEnabled else { return false }
        let time = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        let day = (time.weekday ?? 1) - 1
        let minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        let isOn = { (day: Int) in altSpeedTimeDayMask & (1 << day) != 0 }
        if altSpeedTimeEndMinutes > altSpeedTimeBeginMinutes {
            return isOn(day) && (altSpeedTimeBeginMinutes..<altSpeedTimeEndMinutes).contains(minute)
        }
        return isOn(day) && minute >= altSpeedTimeBeginMinutes || isOn((day + 6) % 7) && minute < altSpeedTimeEndMinutes
    }

    var ratioLimited: Bool = false
    var ratioLimit: Double = 2.0
    var idleLimited: Bool = false
    var idleLimitMinutes: Int = 30

    var downloadQueueEnabled: Bool = true
    var downloadQueueSize: Int = 5
    var seedQueueEnabled: Bool = false
    var seedQueueSize: Int = 10
    var queueStalledEnabled: Bool = true
    var queueStalledMinutes: Int = 30

    var peerPort: Int = 51413
    var peerPortRandomOnStart: Bool = false
    var portForwardingEnabled: Bool = true
    var encryptionMode: Int = 1
    var peerLimitGlobal: Int = 200
    var peerLimitPerTorrent: Int = 50
    var dhtEnabled: Bool = true
    var pexEnabled: Bool = true
    var lpdEnabled: Bool = false
    var utpEnabled: Bool = true
    var prefersTCP: Bool = false

    var blocklistEnabled: Bool = false
    var blocklistURL: String = ""
    var blocklistRuleCount: Int = 0

    var rpcEnabled: Bool = false
    var rpcPort: Int = 9091
    var rpcAuthEnabled: Bool = false
    var rpcUsername: String = ""
    var rpcPassword: String = ""
    var rpcWhitelistEnabled: Bool = true
    var rpcWhitelist: String = "127.0.0.1,::1,192.168.*.*,10.*.*.*"

    init() {}

    init(snapshot s: TRSessionSettingsSnapshot) {
        downloadDir = s.downloadDir
        incompleteDir = s.incompleteDir
        incompleteDirEnabled = s.incompleteDirEnabled
        renamePartialFiles = s.renamePartialFiles
        startAddedTorrents = s.startAddedTorrents
        verifyOnCompletion = s.verifyOnCompletion
        defaultTrackers = s.defaultTrackers
        downloadSpeedLimited = s.downloadSpeedLimited
        downloadSpeedLimitKBps = Int(s.downloadSpeedLimitKBps)
        uploadSpeedLimited = s.uploadSpeedLimited
        uploadSpeedLimitKBps = Int(s.uploadSpeedLimitKBps)
        altSpeedEnabled = s.altSpeedEnabled
        altSpeedDownKBps = Int(s.altSpeedDownKBps)
        altSpeedUpKBps = Int(s.altSpeedUpKBps)
        altSpeedTimeEnabled = s.altSpeedTimeEnabled
        altSpeedTimeBeginMinutes = Int(s.altSpeedTimeBeginMinutes)
        altSpeedTimeEndMinutes = Int(s.altSpeedTimeEndMinutes)
        altSpeedTimeDayMask = Int(s.altSpeedTimeDayMask)
        ratioLimited = s.ratioLimited
        ratioLimit = s.ratioLimit
        idleLimited = s.idleLimited
        idleLimitMinutes = Int(s.idleLimitMinutes)
        downloadQueueEnabled = s.downloadQueueEnabled
        downloadQueueSize = Int(s.downloadQueueSize)
        seedQueueEnabled = s.seedQueueEnabled
        seedQueueSize = Int(s.seedQueueSize)
        queueStalledEnabled = s.queueStalledEnabled
        queueStalledMinutes = Int(s.queueStalledMinutes)
        peerPort = Int(s.peerPort)
        peerPortRandomOnStart = s.peerPortRandomOnStart
        portForwardingEnabled = s.portForwardingEnabled
        encryptionMode = s.encryptionMode.rawValue
        peerLimitGlobal = Int(s.peerLimitGlobal)
        peerLimitPerTorrent = Int(s.peerLimitPerTorrent)
        dhtEnabled = s.dhtEnabled
        pexEnabled = s.pexEnabled
        utpEnabled = s.utpEnabled
        prefersTCP = s.prefersTCP
        blocklistEnabled = s.blocklistEnabled
        blocklistURL = s.blocklistURL
        blocklistRuleCount = Int(s.blocklistRuleCount)
        rpcEnabled = s.rpcEnabled
        rpcPort = Int(s.rpcPort)
        rpcAuthEnabled = s.rpcAuthEnabled
        rpcUsername = s.rpcUsername
        rpcPassword = s.rpcPassword
        rpcWhitelistEnabled = s.rpcWhitelistEnabled
        rpcWhitelist = s.rpcWhitelist
    }

    func toSnapshot() -> TRSessionSettingsSnapshot {
        let s = TRSessionSettingsSnapshot()
        s.downloadDir = downloadDir
        s.incompleteDir = incompleteDir
        s.incompleteDirEnabled = incompleteDirEnabled
        s.renamePartialFiles = renamePartialFiles
        s.startAddedTorrents = startAddedTorrents
        s.verifyOnCompletion = verifyOnCompletion
        s.defaultTrackers = defaultTrackers
        s.downloadSpeedLimited = downloadSpeedLimited
        s.downloadSpeedLimitKBps = UInt(max(0, downloadSpeedLimitKBps))
        s.uploadSpeedLimited = uploadSpeedLimited
        s.uploadSpeedLimitKBps = UInt(max(0, uploadSpeedLimitKBps))
        s.altSpeedEnabled = altSpeedEnabled
        s.altSpeedDownKBps = UInt(max(0, altSpeedDownKBps))
        s.altSpeedUpKBps = UInt(max(0, altSpeedUpKBps))
        s.altSpeedTimeEnabled = altSpeedTimeEnabled
        s.altSpeedTimeBeginMinutes = UInt(max(0, altSpeedTimeBeginMinutes))
        s.altSpeedTimeEndMinutes = UInt(max(0, altSpeedTimeEndMinutes))
        s.altSpeedTimeDayMask = UInt(max(0, altSpeedTimeDayMask))
        s.ratioLimited = ratioLimited
        s.ratioLimit = ratioLimit
        s.idleLimited = idleLimited
        s.idleLimitMinutes = UInt(max(0, idleLimitMinutes))
        s.downloadQueueEnabled = downloadQueueEnabled
        s.downloadQueueSize = UInt(max(1, downloadQueueSize))
        s.seedQueueEnabled = seedQueueEnabled
        s.seedQueueSize = UInt(max(1, seedQueueSize))
        s.queueStalledEnabled = queueStalledEnabled
        s.queueStalledMinutes = UInt(max(1, queueStalledMinutes))
        s.peerPort = UInt16(clamping: max(1, peerPort))
        s.peerPortRandomOnStart = peerPortRandomOnStart
        s.portForwardingEnabled = portForwardingEnabled
        s.encryptionMode = TREncryptionMode(rawValue: encryptionMode) ?? .preferred
        s.peerLimitGlobal = UInt(max(1, peerLimitGlobal))
        s.peerLimitPerTorrent = UInt(max(1, peerLimitPerTorrent))
        s.dhtEnabled = dhtEnabled
        s.pexEnabled = pexEnabled
        s.utpEnabled = utpEnabled
        s.prefersTCP = prefersTCP
        s.blocklistEnabled = blocklistEnabled
        s.blocklistURL = blocklistURL
        s.rpcEnabled = rpcEnabled
        s.rpcPort = UInt16(clamping: max(1, rpcPort))
        s.rpcAuthEnabled = rpcAuthEnabled
        s.rpcUsername = rpcUsername
        s.rpcPassword = rpcPassword
        s.rpcWhitelistEnabled = rpcWhitelistEnabled
        s.rpcWhitelist = rpcWhitelist
        return s
    }
}

struct PendingTorrentAdd: Identifiable, Sendable {
    let id = UUID()
    let data: Data?
    let magnetLink: String?
    let sourceFileURL: URL?
    let name: String
    let hashString: String
    let totalSize: UInt64
    let pieceCount: UInt32
    let pieceSize: UInt32
    let isPrivate: Bool
    let comment: String
    let creator: String
    let trackers: [String]
    let files: [PendingTorrentFile]
    /// The match in a feed that this came from, and the group its rule chose.
    var feedMatchID: String?
    var suggestedGroupID: UUID?
    /// Security-scoped watch folder holding `sourceFileURL`, if imported from an external watch folder.
    var watchFolder: CopyFolder? = nil

    struct PendingTorrentFile: Identifiable, Hashable, Sendable {
        let id: Int
        let path: String
        let length: UInt64
    }
}

/// Notices when connected peers send nothing.
struct ArrivalWatch {
    static let patience: TimeInterval = 120
    private var last: [Int: (bytes: UInt64, at: Date)] = [:]
    private var checkedAt: Date?

    /// The IDs of the downloads that have peers but have received nothing for two minutes.
    mutating func quiet(in items: [TorrentItem], at now: Date) -> Set<Int> {
        // Nothing can arrive while iOS suspends the app, so that time doesn't count.
        if let checkedAt, now.timeIntervalSince(checkedAt) > 15 { last = [:] }
        checkedAt = now
        var next: [Int: (bytes: UInt64, at: Date)] = [:]
        for item in items
        where item.status == .downloading && item.hasMetadata && (item.peersConnected > 0 || item.webSeedsSendingToUs > 0) {
            let bytes = item.doneBytes
            if let earlier = last[item.id], earlier.bytes == bytes, item.downloadSpeed <= 0 {
                next[item.id] = earlier
            } else {
                next[item.id] = (bytes, now)
            }
        }
        last = next
        return Set(next.filter { now.timeIntervalSince($0.value.at) >= Self.patience }.keys)
    }
}
