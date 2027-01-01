import ActivityKit
import Foundation
import UIKit

/// Decides which transfers get a Live Activity.
struct LiveActivityPlan: Equatable {
    /// Apple says there is a limit per app but not what it is. Developers report five.
    static let usualLimit = 5

    /// Info hashes of the transfers with one of their own.
    var own: [String] = []
    /// Transfers that share the summary.
    var rest: [String] = []

    /// Transfers that already have one keep it, so they don't come and go as speeds change.
    init(candidates: [TorrentItem], shown: Set<String>, limit: Int) {
        func rank(_ item: TorrentItem) -> Int {
            if shown.contains(item.hashString) { return 0 }
            switch item.phase {
            case .downloading, .finishing: return 1
            case .seeding: return 3
            default: return 2
            }
        }
        let ordered = candidates.sorted { (rank($0), $0.queuePosition, $0.id) < (rank($1), $1.queuePosition, $1.id) }
            .map(\.hashString)
        guard ordered.count > limit else {
            own = ordered
            return
        }
        own = Array(ordered.prefix(max(limit - 1, 0)))
        rest = Array(ordered.dropFirst(own.count))
    }
}

/// How many activities to try. iOS can allow fewer for a while, so a lower number is forgotten after ten minutes.
struct LiveActivityLimit {
    private var lowered: (count: Int, at: Date)?

    mutating func lower(to count: Int, at now: Date) {
        lowered = (count, now)
    }

    func current(at now: Date) -> Int {
        guard let lowered, now.timeIntervalSince(lowered.at) < 600 else { return LiveActivityPlan.usualLimit }
        return lowered.count
    }
}

/// The result of a finished download, which stays on the Lock Screen for a while.
struct FinishedResult: Equatable {
    enum Fate { case showing, expired, swipedAway }

    let activityID: String
    let leavesAt: Date

    func fate(isShowing: Bool, at now: Date) -> Fate {
        if isShowing { return .showing }
        return now < leavesAt ? .swipedAway : .expired
    }
}

/// Shows what each active transfer is doing on the Lock Screen and in the Dynamic Island.
@MainActor
@Observable
final class LiveActivityCoordinator {
    private typealias State = TransferActivityAttributes.ContentState
    private static let summaryKey = "summary"
    /// Without news for this long, iOS has suspended the app, and the activity says so.
    private static let staleAfter: TimeInterval = 30
    /// ActivityKit enforces a 4 KB JSON limit across attributes + content state.
    private static let maxFieldCharacters = 200

    private struct Shown {
        var activityID: String
        var state: State
        var updatedAt: Date
    }

    private(set) var isActivityActive = false
    private(set) var lastStatusNote: String = String(localized: "Idle")

    /// By info hash, or `summaryKey`.
    @ObservationIgnored private var shown: [String: Shown] = [:]
    /// Someone removed the activity from the Lock Screen, so it stays away until the transfer is started again.
    @ObservationIgnored private var dismissed: Set<String> = []
    /// These show their result. Seeding starts another one only when the result has gone.
    @ObservationIgnored private var finished: [String: FinishedResult] = [:]
    /// Until iOS has ended an activity, it still counts toward the limit.
    @ObservationIgnored private var endingsUnderway = 0
    @ObservationIgnored private var lastUploads: [String: Date] = [:]
    @ObservationIgnored private var limit = LiveActivityLimit()
    @ObservationIgnored private var nextRequest: Date = .distantPast
    @ObservationIgnored private var hasAdopted = false
    @ObservationIgnored private var lastDismissalCheck = Date.distantPast
    @ObservationIgnored private var lastAuthCheck = Date.distantPast
    @ObservationIgnored private var cachedActivitiesEnabled: Bool?
    @ObservationIgnored private var pendingWork: Task<Void, Never>?

    /// Returns once iOS has every change made so far. A button's intent waits for this, because iOS can suspend the app
    /// as soon as the intent ends.
    func waitForUpdates() async {
        await pendingWork?.value
    }

    /// Runs ActivityKit calls one after another, so an older state never replaces a newer one.
    private func enqueue(_ work: @escaping @Sendable () async -> Void) {
        pendingWork = Task { [previous = pendingWork] in
            await previous?.value
            await work()
        }
    }

    var isSupportedBySystem: Bool {
        let now = Date.now
        if let cached = cachedActivitiesEnabled, now.timeIntervalSince(lastAuthCheck) < 10 {
            return cached
        }
        let enabled = ActivityAuthorizationInfo().areActivitiesEnabled
        cachedActivitiesEnabled = enabled
        lastAuthCheck = now
        return enabled
    }

    func userDidStartTransfer(_ hash: String) {
        dismissed.remove(hash)
        dismissed.remove(Self.summaryKey)
        finished[hash] = nil
        nextRequest = .distantPast
        limit = LiveActivityLimit()
    }

    func sync(enabled: Bool, torrents: [TorrentItem], speedLimitsEnabled: Bool, isSuspended: Bool, at now: Date = .now) {
        guard enabled, isSupportedBySystem else {
            endAll()
            lastStatusNote = enabled ? String(localized: "Off in the iOS Settings app") : String(localized: "Off")
            return
        }
        adoptEarlierActivities()
        noteDismissals(at: now)

        // One that was swiped away must not use up a place.
        let candidates = torrents.filter { isBusy($0, at: now) && !dismissed.contains($0.hashString) }
        let plan = LiveActivityPlan(candidates: candidates, shown: Set(shown.keys), limit: limit.current(at: now))
        let byHash = Dictionary(torrents.map { ($0.hashString, $0) }) { first, _ in first }

        for hash in Array(shown.keys) where hash != Self.summaryKey && !plan.own.contains(hash) {
            end(hash, item: byHash[hash], movedToSummary: plan.rest.contains(hash))
        }
        for hash in plan.own {
            guard let item = byHash[hash] else { continue }
            show(hash, state(of: item, speedLimitsEnabled: speedLimitsEnabled, isSuspended: isSuspended), at: now)
        }
        if plan.rest.isEmpty {
            if let summary = shown.removeValue(forKey: Self.summaryKey) { finish(summary, with: nil, keepFor: 0) }
        } else {
            let items = plan.rest.compactMap { byHash[$0] }
            show(Self.summaryKey, summary(of: items, speedLimitsEnabled: speedLimitsEnabled, isSuspended: isSuspended), at: now)
        }

        isActivityActive = !shown.isEmpty
        if isActivityActive {
            lastStatusNote = String(localized: "Showing \(shown.count)", comment: "How many Live Activities there are.")
        } else if candidates.isEmpty {
            lastStatusNote = String(localized: "Nothing to show")
        }
    }

    /// Downloads count while they look for peers. Seeding counts while someone downloads, with a pause in between.
    private func isBusy(_ item: TorrentItem, at now: Date) -> Bool {
        switch item.phase {
        case .paused, .waiting: return false
        case .checking: return !item.isComplete || shown[item.hashString] != nil
        case .seeding:
            if item.uploadSpeed > 0 { lastUploads[item.hashString] = now }
            guard finished[item.hashString] == nil, let last = lastUploads[item.hashString] else { return false }
            // A download that has just finished ends with its result instead.
            if let earlier = shown[item.hashString], !earlier.state.isUploading { return false }
            return now.timeIntervalSince(last) < 120
        default: return true
        }
    }

    private static func capped(_ text: String) -> String {
        text.count > maxFieldCharacters ? String(text.prefix(maxFieldCharacters - 1)) + "…" : text
    }

    private func state(of item: TorrentItem, speedLimitsEnabled: Bool, isSuspended: Bool) -> State {
        let hasProgress = !item.phase.isSearching || item.displayProgress > 0
        return State(
            name: Self.capped(item.name),
            stateText: Self.capped(item.phase.label),
            progress: hasProgress ? item.displayProgress : nil,
            isUploading: item.phase == .seeding,
            downloadSpeed: item.downloadSpeed,
            uploadSpeed: item.uploadSpeed,
            peers: item.peersConnected,
            secondsLeft: item.phase == .downloading ? item.eta : -1,
            speedLimitsEnabled: speedLimitsEnabled,
            isSuspended: isSuspended
        )
    }

    private func summary(of items: [TorrentItem], speedLimitsEnabled: Bool, isSuspended: Bool) -> State {
        let downloads = items.filter { $0.phase != .seeding }
        let wanted = downloads.reduce(0.0) { $0 + Double($1.sizeWhenDone) }
        let done = downloads.reduce(0.0) { $0 + Double($1.doneBytes) }
        return State(
            name: String(localized: "\(items.count) more transfers"),
            stateText: downloads.isEmpty ? TransferPhase.seeding.label : String(localized: "\(downloads.count) downloading"),
            progress: wanted > 0 ? done / wanted : nil,
            isUploading: downloads.isEmpty,
            downloadSpeed: items.reduce(0) { $0 + $1.downloadSpeed },
            uploadSpeed: items.reduce(0) { $0 + $1.uploadSpeed },
            peers: items.reduce(0) { $0 + $1.peersConnected },
            speedLimitsEnabled: speedLimitsEnabled,
            isSuspended: isSuspended
        )
    }

    // MARK: - ActivityKit

    private func show(_ key: String, _ state: State, at now: Date) {
        guard !dismissed.contains(key) else { return }
        if var current = shown[key] {
            // Speeds and progress can wait for the next update. A new state cannot.
            let isPrompt = current.state.stateText != state.stateText || current.state.name != state.name
                || current.state.isSuspended != state.isSuspended || current.state.speedLimitsEnabled != state.speedLimitsEnabled
            let age = now.timeIntervalSince(current.updatedAt)
            let minInterval: TimeInterval = UIApplication.shared.applicationState == .background ? 10 : 5
            guard isPrompt || (age >= minInterval && current.state != state) || age >= Self.staleAfter / 2 else { return }
            current.state = state
            current.updatedAt = now
            shown[key] = current
            let id = current.activityID
            let content = content(state, for: key, at: now)
            enqueue { await Self.activity(id)?.update(content) }
            return
        }

        // iOS only starts them for an app on the screen. The next pass comes a second later.
        guard endingsUnderway == 0, now >= nextRequest, UIApplication.shared.applicationState == .active else { return }
        do {
            let activity = try Activity.request(
                attributes: TransferActivityAttributes(transferID: key == Self.summaryKey ? nil : key),
                content: content(state, for: key, at: now)
            )
            shown[key] = Shown(activityID: activity.id, state: state, updatedAt: now)
        } catch ActivityAuthorizationError.targetMaximumExceeded where shown.count >= 1 {
            // The next pass makes room for the summary.
            limit.lower(to: shown.count, at: now)
        } catch {
            nextRequest = now.addingTimeInterval(30)
            lastStatusNote = String(localized: "Not available: \(error.localizedDescription)")
        }
    }

    private func content(_ state: State, for key: String, at now: Date) -> ActivityContent<State> {
        // The Dynamic Island shows the highest score: what downloads now, then what tries to.
        let score: Double = key == Self.summaryKey ? 0 : (state.downloadSpeed > 0 ? 3 : (state.isUploading ? 1 : 2))
        return ActivityContent(state: state, staleDate: now.addingTimeInterval(Self.staleAfter), relevanceScore: score)
    }

    private func end(_ hash: String, item: TorrentItem?, movedToSummary: Bool) {
        guard var current = shown.removeValue(forKey: hash) else { return }
        guard !movedToSummary, let item else {
            finish(current, with: movedToSummary ? nil : .removed, keepFor: 0)
            return
        }
        if item.isComplete, !current.state.isUploading {
            let showsFor: TimeInterval = 30 * 60
            finished[hash] = FinishedResult(activityID: current.activityID, leavesAt: .now.addingTimeInterval(showsFor))
            finish(current, with: .finished, keepFor: showsFor)
        } else if item.hasFileError {
            current.state.stateText = Self.capped(item.statusLine)
            finish(current, with: .failed, keepFor: 30 * 60)
        } else if item.status == .stopped {
            finish(current, with: .paused, keepFor: 2 * 60)
        } else {
            finish(current, with: nil, keepFor: 0)
        }
    }

    private func finish(_ current: Shown, with ending: State.Ending?, keepFor seconds: TimeInterval) {
        var state = current.state
        state.ending = ending
        state.downloadSpeed = 0
        state.uploadSpeed = 0
        state.secondsLeft = -1
        state.isSuspended = false
        if ending == .finished { state.progress = 1 }
        let content = ActivityContent(state: state, staleDate: nil)
        let policy: ActivityUIDismissalPolicy = seconds > 0 ? .after(.now.addingTimeInterval(seconds)) : .immediate
        let id = current.activityID
        endingsUnderway += 1
        enqueue { [weak self] in
            await Self.activity(id)?.end(content, dismissalPolicy: policy)
            await self?.endingDone()
        }
    }

    private func endingDone() { endingsUnderway -= 1 }

    func endAll() {
        // Earlier launches may have left some that are not known here.
        guard !shown.isEmpty || !hasAdopted else { return }
        adoptEarlierActivities()
        for current in shown.values { finish(current, with: nil, keepFor: 0) }
        shown = [:]
        isActivityActive = false
    }

    private func adoptEarlierActivities() {
        guard !hasAdopted else { return }
        hasAdopted = true
        for activity in Activity<TransferActivityAttributes>.activities {
            let key = activity.attributes.transferID ?? Self.summaryKey
            if activity.activityState == .ended, activity.content.state.ending == .finished {
                if shown[key] == nil {
                    finished[key] = FinishedResult(activityID: activity.id, leavesAt: .distantPast)
                }
                continue
            }
            guard activity.activityState == .active || activity.activityState == .stale || activity.activityState == .pending else { continue }
            if let existing = shown[key] {
                finish(existing, with: nil, keepFor: 0)
            }
            finished[key] = nil
            shown[key] = Shown(activityID: activity.id, state: activity.content.state, updatedAt: .distantPast)
        }
    }

    private func noteDismissals(at now: Date) {
        guard !shown.isEmpty || !finished.isEmpty else { return }
        guard now.timeIntervalSince(lastDismissalCheck) >= 5 else { return }
        lastDismissalCheck = now
        let states = Dictionary(Activity<TransferActivityAttributes>.activities.map { ($0.id, $0.activityState) }) { first, _ in first }
        // An ending still underway looks active. One that iOS has removed is dismissed or no longer listed.
        for (hash, result) in finished {
            let isShowing = states[result.activityID].map { $0 != .dismissed } ?? false
            switch result.fate(isShowing: isShowing, at: now) {
            case .showing: continue
            case .expired: finished[hash] = nil
            case .swipedAway:
                finished[hash] = nil
                dismissed.insert(hash)
            }
        }
        for (key, current) in shown {
            switch states[current.activityID] {
            case .active, .stale, .pending: continue
            case .ended:
                // iOS ends them after eight hours. A new one may follow.
                shown[key] = nil
            default:
                shown[key] = nil
                dismissed.insert(key)
            }
        }
    }

    private nonisolated static func activity(_ id: String) -> Activity<TransferActivityAttributes>? {
        Activity<TransferActivityAttributes>.activities.first { $0.id == id }
    }
}
