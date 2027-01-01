import BackgroundTasks
import Foundation
import UIKit

/// Coordinates iOS 27 background downloads using BGContinuedProcessingTask (iOS 26+/27),
/// BGProcessingTask, BGAppRefreshTask, and short-term UIApplication background task assertions.
@MainActor
@Observable
final class BackgroundTransferCoordinator {
    static let shared = BackgroundTransferCoordinator()

    // Info.plist builds BGTaskSchedulerPermittedIdentifiers from the same bundle identifier.
    private static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "org.transmissionbt.transmission.ios"
    static let refreshTaskIdentifier = "\(bundleIdentifier).refresh"
    static let processingTaskIdentifier = "\(bundleIdentifier).processing"
    static let continuedTaskPrefix = "\(bundleIdentifier).transfer"

    private(set) var isContinuedTaskRunning = false
    private(set) var backgroundStatusSummary: String = String(localized: "Standby")
    private(set) var lastScheduledAt: Date?

    /// Set when downloads stopped in the background, until someone closes the note or nothing is left to download.
    private(set) var pause: BackgroundPause? = UserDefaults.standard.string(forKey: pauseKey)
        .flatMap(BackgroundPause.init) {
        didSet { UserDefaults.standard.set(pause?.rawValue, forKey: Self.pauseKey) }
    }
    private static let pauseKey = "tr.ios.backgroundPause"

    private var download: BackgroundDownload?
    private var pulse = DownloadPulse()
    private var activeContinuedTaskIdentifier: String?
    /// Downloads whose continued task was refused, expired or cancelled by the user. The app asks again
    /// for them only after someone opens it, never while it stays in the background.
    private var declinedDownloadIDs: Set<Int> = []
    private var retriesWhenActive = false
    /// iOS can refuse for a moment, as in Split View while the other app has the keyboard.
    private var nextRequest: Date = .distantPast
    private var refusals = 0
    /// The short time iOS gives every app that leaves the screen.
    private var shortTime: BackgroundTime?
    private weak var store: TransmissionStore?

    private init() {}

    func attach(store: TransmissionStore) {
        self.store = store
    }

    /// The handlers belong to the main actor, so they must be delivered on the main queue: on any other
    /// queue Swift stops the app when iOS calls them. Expiration handlers can arrive on any thread and are
    /// `@Sendable` for the same reason.
    ///
    /// Must be called during application launch before `didFinishLaunchingWithOptions` returns.
    func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskIdentifier, using: .main) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                await Self.shared.handleAppRefresh(refreshTask)
            }
        }

        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.processingTaskIdentifier, using: .main) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                await Self.shared.handleBackgroundProcessing(processingTask)
            }
        }
    }

    /// Requests an iOS 26/27 Continued Processing Task so user-initiated downloads keep running in background.
    func ensureContinuedProcessingIfNeeded(enabled: Bool, torrents: [TorrentItem], totalDownloadSpeed: UInt64, namesTransfers: Bool) {
        let activeDownloads = torrents.filter {
            $0.status == .downloading || $0.status == .downloadWait
                // A finished download is still being checked.
                || ($0.status == .checking || $0.status == .checkWait) && download?.covers($0.id) == true
        }
        pulse.update(activeDownloads)

        guard enabled, !activeDownloads.isEmpty else {
            let failed = torrents.contains { $0.hasFileError && !$0.isComplete && download?.covers($0.id) == true }
            endContinuedTask(failed: failed)
            // At launch, transfers may still be loading or being checked.
            if pause != nil, !torrents.isEmpty, !torrents.contains(where: { $0.status == .checking || $0.status == .checkWait }) {
                pause = nil
            }
            backgroundStatusSummary = enabled ? String(localized: "Standby") : String(localized: "Disabled")
            return
        }

        let moving = activeDownloads.filter { pulse.isMoving($0.id) }
        guard !moving.isEmpty else {
            if activeContinuedTaskIdentifier != nil {
                pauseInBackground(.nothingArriving)
            }
            backgroundStatusSummary = String(localized: "Waiting for data")
            return
        }

        if let download {
            download.update(downloads: activeDownloads, all: torrents, speed: totalDownloadSpeed, namesTransfers: namesTransfers)
            if download.isStandingStill() {
                pauseInBackground(.nothingArriving)
                pulse.forgetStarts()
                backgroundStatusSummary = String(localized: "Waiting for data")
            }
            return
        }

        guard activeContinuedTaskIdentifier == nil, Date.now >= nextRequest,
              UIApplication.shared.applicationState != .background,
              moving.contains(where: { !declinedDownloadIDs.contains($0.id) }) else { return }
        let requestedIDs = Set(activeDownloads.map(\.id))

        let taskID = "\(Self.continuedTaskPrefix).\(UUID().uuidString.prefix(8))"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: .main) { task in
            guard let continuedTask = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                Self.shared.handleContinuedProcessing(continuedTask)
            }
        }
        guard registered else {
            declinedDownloadIDs.formUnion(requestedIDs)
            backgroundStatusSummary = String(localized: "Ready (Standard)")
            return
        }

        let title = BackgroundDownload.title(for: activeDownloads, namesTransfers: namesTransfers)
        let subtitle = "↓ \(TRFormat.compactSpeed(totalDownloadSpeed))"

        let request = BGContinuedProcessingTaskRequest(
            identifier: taskID,
            title: title,
            subtitle: subtitle
        )
        request.strategy = .queue
        request.requiredResources = []

        activeContinuedTaskIdentifier = taskID
        lastScheduledAt = .now
        backgroundStatusSummary = String(localized: "Requesting…")

        Task {
            do {
                try await BGTaskScheduler.shared.submitTaskRequest(request)
                if self.activeContinuedTaskIdentifier != taskID {
                    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
                } else if self.download == nil {
                    self.backgroundStatusSummary = String(localized: "Queued")
                }
            } catch {
                guard self.activeContinuedTaskIdentifier == taskID else { return }
                self.activeContinuedTaskIdentifier = nil
                self.nextRequest = .now.addingTimeInterval(min(15 * pow(2, Double(self.refusals)), 120))
                self.refusals += 1
                self.backgroundStatusSummary = String(localized: "Ready (Standard)")
                self.store?.note(String(localized: "iOS refused background time: \(error.localizedDescription)"), about: "Background")
            }
        }
    }

    /// Adding or resuming a transfer is a new user action, so it may ask for background time again.
    func userDidStartTransfer(_ id: Int) {
        pulse.start(id)
        declinedDownloadIDs.remove(id)
    }

    private func resetRefusals() {
        nextRequest = .distantPast
        refusals = 0
    }

    func handleSceneDidEnterBackground(enabled: Bool, hasActiveTransfers: Bool, checksFeeds: Bool) {
        pause = nil
        let runsTransfers = enabled && hasActiveTransfers
        if checksFeeds || runsTransfers {
            Task { await scheduleAppRefresh() }
        }
        guard runsTransfers else { return }

        Task { await scheduleBackgroundProcessing() }

        if shortTime == nil {
            shortTime = BackgroundTime(name: "TransmissionTransfers") { [weak self] in self?.shortBackgroundTimeEnds() }
        }
    }

    func handleSceneDidBecomeActive() {
        endUIBackgroundAssertion()
        resetRefusals()
        if retriesWhenActive {
            retriesWhenActive = false
            declinedDownloadIDs.removeAll()
        }
    }

    private func endUIBackgroundAssertion() {
        shortTime?.end()
        shortTime = nil
    }

    private func handleContinuedProcessing(_ task: BGContinuedProcessingTask) {
        guard task.identifier == activeContinuedTaskIdentifier else {
            task.setTaskCompleted(success: true)
            return
        }
        let download = BackgroundDownload(task: task)
        self.download = download
        isContinuedTaskRunning = true
        backgroundStatusSummary = String(localized: "Running in background")
        resetRefusals()
        store?.note(String(localized: "iOS gave background time"), about: "Background")

        task.expirationHandler = { @Sendable [weak self, weak download] in
            Task { @MainActor in
                guard let self, let download, self.download === download else { return }
                let rescheduleTime = BackgroundTime(name: "RescheduleBackground", endsEarly: false)
                self.declinedDownloadIDs.formUnion(self.store?.torrents.map(\.id) ?? [])
                self.retriesWhenActive = true
                self.store?.note(String(localized: "iOS ended the background time"), about: "Background")
                self.pauseInBackground(.endedBySystem)
                self.backgroundStatusSummary = String(localized: "Ready (Standard)")
                await self.scheduleBackgroundProcessing()
                rescheduleTime.end()
            }
        }

        if let store {
            let active = store.torrents.filter { $0.status == .downloading || $0.status == .downloadWait }
            download.update(downloads: active, all: store.torrents, speed: store.totalDownloadSpeed,
                            namesTransfers: !store.liveActivity.isActivityActive)
        }
    }

    /// Hands the task back and leaves a note, if anyone could have missed it.
    private func pauseInBackground(_ reason: BackgroundPause) {
        store?.note(reason.message, about: "Background")
        store?.saveSessionState()
        let isInBackground = UIApplication.shared.applicationState == .background
        if isInBackground {
            let backgroundTime = BackgroundTime(name: "ShowPause", endsEarly: false)
            pause = reason
            store?.syncLiveActivity()
            store?.publishSnapshot(force: true)
            Task {
                await store?.liveActivity.waitForUpdates()
                backgroundTime.end()
            }
        }
        endContinuedTask(pausedBecause: isInBackground ? reason : nil)
    }

    func dismissPause() {
        pause = nil
    }

    private func endContinuedTask(pausedBecause reason: BackgroundPause? = nil, failed: Bool = false) {
        if let download {
            download.end(pausedBecause: reason, failed: failed)
        } else if let identifier = activeContinuedTaskIdentifier {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
        download = nil
        activeContinuedTaskIdentifier = nil
        isContinuedTaskRunning = false
    }

    /// The short time iOS gives every app is over. Without a continued task, downloads stop here.
    private func shortBackgroundTimeEnds() {
        store?.saveSessionState()
        if download == nil, let store {
            let downloads = store.torrents.filter { $0.status == .downloading }
            if !downloads.isEmpty {
                pauseInBackground(downloads.contains { pulse.isMoving($0.id) } ? .endedBySystem : .nothingArriving)
            }
        }
        endUIBackgroundAssertion()
    }

    /// Someone turned Background Downloads off, so iOS must not start the app for it anymore.
    func cancelScheduledWork() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskIdentifier)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.processingTaskIdentifier)
    }

    private func scheduleBackgroundProcessing() async {
        let request = BGProcessingTaskRequest(identifier: Self.processingTaskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        lastScheduledAt = .now
        try? await BGTaskScheduler.shared.submitTaskRequest(request)
    }

    private func scheduleAppRefresh() async {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? await BGTaskScheduler.shared.submitTaskRequest(request)
    }

    private func handleAppRefresh(_ task: BGAppRefreshTask) async {
        guard let store, store.backgroundDownloadsEnabled || store.feeds.isInUse else {
            task.setTaskCompleted(success: true)
            return
        }
        store.refreshSnapshot()
        let runsTransfers = store.backgroundDownloadsEnabled && store.activeTorrentCount > 0
        if runsTransfers || store.feeds.isInUse { await scheduleAppRefresh() }
        let work = Task { [weak self] in
            async let feeds: Void = store.checkFeedsIfDue()
            if runsTransfers { try? await Task.sleep(for: .seconds(20)) }
            await feeds
            self?.store?.refreshSnapshot()
            self?.store?.saveSessionState()
        }
        task.expirationHandler = { @Sendable in work.cancel() }
        await work.value
        task.setTaskCompleted(success: !work.isCancelled)
    }

    private func handleBackgroundProcessing(_ task: BGProcessingTask) async {
        guard store?.backgroundDownloadsEnabled == true else {
            task.setTaskCompleted(success: true)
            return
        }
        // libtransmission transfers on its own thread, so stay alive until iOS ends the grant
        // or nothing is left to download. The store keeps itself up to date meanwhile.
        store?.refreshSnapshot()
        let work = Task { [weak self] in
            while !Task.isCancelled {
                guard let store = self?.store,
                      store.torrents.contains(where: { [.downloading, .downloadWait, .checking, .checkWait].contains($0.status) })
                else { break }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        task.expirationHandler = { @Sendable in work.cancel() }
        await work.value

        store?.saveSessionState()
        if let store, store.torrents.contains(where: { $0.status == .downloading }) {
            await scheduleBackgroundProcessing()
        }
        task.setTaskCompleted(success: !work.isCancelled)
    }
}
