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
    private(set) var backgroundStatusSummary: String = "Standby"
    private(set) var lastScheduledAt: Date?

    private var activeContinuedTask: BGContinuedProcessingTask?
    private var activeContinuedTaskIdentifier: String?
    /// Every download the current task has covered, finished ones included, so its progress never goes back.
    private var continuedTaskDownloadIDs: Set<Int> = []
    /// Downloads whose continued task was refused, expired or cancelled by the user. The app asks again
    /// for them only after someone opens it, never while it stays in the background.
    private var declinedDownloadIDs: Set<Int> = []
    private var retriesWhenActive = false
    private var uiBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var backgroundTimeWatch: Task<Void, Never>?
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
    func ensureContinuedProcessingIfNeeded(enabled: Bool, activeDownloads: [TorrentItem], totalDownloadSpeed: UInt64) {
        guard enabled else {
            finishContinuedTask(success: true)
            backgroundStatusSummary = "Disabled"
            return
        }

        guard !activeDownloads.isEmpty else {
            finishContinuedTask(success: true)
            backgroundStatusSummary = "Standby"
            return
        }

        if let task = activeContinuedTask {
            updateContinuedTaskProgress(task, downloads: activeDownloads, totalDownloadSpeed: totalDownloadSpeed)
            return
        }

        guard activeContinuedTaskIdentifier == nil,
              UIApplication.shared.applicationState != .background,
              activeDownloads.contains(where: { !declinedDownloadIDs.contains($0.id) }) else { return }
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
            backgroundStatusSummary = "Ready (Standard)"
            return
        }

        let title = activeDownloads.count == 1
            ? activeDownloads[0].name
            : "Downloading \(activeDownloads.count) transfers"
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
        backgroundStatusSummary = "Requesting…"

        Task {
            do {
                try await BGTaskScheduler.shared.submitTaskRequest(request)
                if self.activeContinuedTaskIdentifier != taskID {
                    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
                } else if self.activeContinuedTask == nil {
                    self.backgroundStatusSummary = "Queued"
                }
            } catch {
                guard self.activeContinuedTaskIdentifier == taskID else { return }
                self.activeContinuedTaskIdentifier = nil
                self.declinedDownloadIDs.formUnion(requestedIDs)
                self.retriesWhenActive = true
                self.backgroundStatusSummary = "Ready (Standard)"
            }
        }
    }

    /// Resuming a transfer is a new user action, so it may ask for background time again.
    func userDidStartTransfer(_ id: Int) {
        declinedDownloadIDs.remove(id)
    }

    func handleSceneDidEnterBackground(enabled: Bool, hasActiveTransfers: Bool) {
        guard enabled, hasActiveTransfers else { return }

        scheduleBackgroundProcessing()
        scheduleAppRefresh()

        if uiBackgroundTaskID == .invalid {
            uiBackgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "TransmissionTransfers") { [weak self] in
                // End it before returning: iOS may stop an app that still holds the time after this.
                self?.store?.saveSessionState()
                self?.endUIBackgroundAssertion()
            }
            endBackgroundTimeEarly()
        }
    }

    /// iOS warns only about three seconds before the time runs out and ends the app if the answer is late,
    /// which happens on a busy device. Giving the time back first leaves the app suspended instead.
    private func endBackgroundTimeEarly() {
        backgroundTimeWatch = Task { [weak self] in
            while !Task.isCancelled {
                if UIApplication.shared.backgroundTimeRemaining < 8 {
                    self?.store?.saveSessionState()
                    self?.endUIBackgroundAssertion()
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func handleSceneDidBecomeActive() {
        endUIBackgroundAssertion()
        if retriesWhenActive {
            retriesWhenActive = false
            declinedDownloadIDs.removeAll()
        }
    }

    private func endUIBackgroundAssertion() {
        backgroundTimeWatch?.cancel()
        backgroundTimeWatch = nil
        if uiBackgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(uiBackgroundTaskID)
            uiBackgroundTaskID = .invalid
        }
    }

    private func handleContinuedProcessing(_ task: BGContinuedProcessingTask) {
        guard task.identifier == activeContinuedTaskIdentifier else {
            task.setTaskCompleted(success: true)
            return
        }
        activeContinuedTask = task
        isContinuedTaskRunning = true
        backgroundStatusSummary = "Running in background"

        task.expirationHandler = { @Sendable [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.store?.saveSessionState()
                self.declinedDownloadIDs.formUnion(self.store?.torrents.map(\.id) ?? [])
                self.retriesWhenActive = true
                self.finishContinuedTask(success: false)
                self.backgroundStatusSummary = "Ready (Standard)"
                self.scheduleBackgroundProcessing()
            }
        }

        if let store {
            let active = store.torrents.filter { $0.status == .downloading || $0.status == .downloadWait }
            updateContinuedTaskProgress(task, downloads: active, totalDownloadSpeed: store.totalDownloadSpeed)
        }
    }

    private func updateContinuedTaskProgress(
        _ task: BGContinuedProcessingTask,
        downloads: [TorrentItem],
        totalDownloadSpeed: UInt64
    ) {
        continuedTaskDownloadIDs.formUnion(downloads.map(\.id))
        let covered = store?.torrents.filter { continuedTaskDownloadIDs.contains($0.id) } ?? downloads
        let totalBytes = covered.reduce(UInt64(0)) { $0 + $1.sizeWhenDone }
        let doneBytes = covered.reduce(UInt64(0)) {
            $0 + ($1.sizeWhenDone >= $1.leftUntilDone ? ($1.sizeWhenDone - $1.leftUntilDone) : 0)
        }

        // iOS ends a task whose progress stands still, so count bytes: even a slow finish keeps moving.
        task.progress.totalUnitCount = Int64(clamping: max(totalBytes, 1))
        task.progress.completedUnitCount = Int64(clamping: doneBytes)
        let fraction = totalBytes > 0 ? Double(doneBytes) / Double(totalBytes) : 0

        let title = downloads.count == 1
            ? downloads[0].name
            : "Downloading \(downloads.count) transfers"
        let subtitle = "\(TRFormat.percent(fraction)) • ↓ \(TRFormat.compactSpeed(totalDownloadSpeed))"
        task.updateTitle(title, subtitle: subtitle)
    }

    private func finishContinuedTask(success: Bool) {
        if let task = activeContinuedTask {
            task.setTaskCompleted(success: success)
            activeContinuedTask = nil
        } else if let identifier = activeContinuedTaskIdentifier {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
        activeContinuedTaskIdentifier = nil
        continuedTaskDownloadIDs = []
        isContinuedTaskRunning = false
    }

    private func scheduleBackgroundProcessing() {
        let request = BGProcessingTaskRequest(identifier: Self.processingTaskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        lastScheduledAt = .now
        Task {
            try? await BGTaskScheduler.shared.submitTaskRequest(request)
        }
    }

    private func scheduleAppRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        Task {
            try? await BGTaskScheduler.shared.submitTaskRequest(request)
        }
    }

    private func handleAppRefresh(_ task: BGAppRefreshTask) async {
        scheduleAppRefresh()
        let work = Task { [weak self] in
            self?.store?.refreshSnapshot()
            try? await Task.sleep(for: .seconds(20))
            self?.store?.refreshSnapshot()
            self?.store?.saveSessionState()
        }
        task.expirationHandler = { @Sendable in work.cancel() }
        await work.value
        task.setTaskCompleted(success: !work.isCancelled)
    }

    private func handleBackgroundProcessing(_ task: BGProcessingTask) async {
        // libtransmission transfers on its own thread, so stay alive until iOS ends the grant
        // or nothing is left to download.
        let work = Task { [weak self] in
            while !Task.isCancelled {
                self?.store?.refreshSnapshot()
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
            scheduleBackgroundProcessing()
        }
        task.setTaskCompleted(success: !work.isCancelled)
    }
}
