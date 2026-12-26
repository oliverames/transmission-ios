import BackgroundTasks
import Foundation

/// The part of `BGContinuedProcessingTask` the app uses. iOS alone can create that class.
protocol ContinuedTask: AnyObject {
    var progress: Progress { get }
    func updateTitle(_ title: String, subtitle: String)
    func setTaskCompleted(success: Bool)
}

extension BGContinuedProcessingTask: ContinuedTask {}

/// Why downloads stopped while the app was off the screen. None of these is a failure: the transfer is intact.
enum BackgroundPause: String {
    case nothingArriving
    case endedBySystem

    var message: String {
        switch self {
        case .nothingArriving:
            "Nothing was arriving. This happens when no one is sharing the file or the connection is lost. "
                + "Transmission keeps trying while it is open."
        case .endedBySystem:
            "iOS ended the time Transmission had in the background. Downloads continue while it is open."
        }
    }
}

/// Notes when each download last moved. iOS ends a background task whose progress stands still.
struct DownloadPulse {
    /// How long a download can stand still, or take to start, before it counts as stalled. On an iPhone
    /// Duo, iOS 27 ended stalled tasks after 33 seconds and showed "Task failed" whatever the app reported.
    /// A task the app ends first shows the app's own words.
    static let patience: TimeInterval = 25

    private struct Beat {
        var done: UInt64
        var size: UInt64
        var checked: Double
        var movedAt: Date
    }
    private var beats: [Int: Beat] = [:]
    private var startedAt: [Int: Date] = [:]

    /// Someone started this download, so it gets time to find its first peer.
    mutating func start(_ id: Int, at now: Date = .now) {
        startedAt[id] = now
    }

    mutating func update(_ items: [TorrentItem], at now: Date = .now) {
        var current: [Int: Beat] = [:]
        for item in items {
            var beat = Beat(done: item.doneBytes, size: item.sizeWhenDone, checked: item.recheckProgress, movedAt: .distantPast)
            if let last = beats[item.id] {
                let moved = beat.done > last.done || beat.size != last.size || beat.checked > last.checked
                beat.movedAt = moved ? now : last.movedAt
            }
            current[item.id] = beat
        }
        beats = current
        startedAt = startedAt.filter { now.timeIntervalSince($0.value) < Self.patience }
    }

    func isMoving(_ id: Int, at now: Date = .now) -> Bool {
        let last = max(beats[id]?.movedAt ?? .distantPast, startedAt[id] ?? .distantPast)
        return now.timeIntervalSince(last) < Self.patience
    }
}

/// One background task from iOS, from its start until it is handed back exactly once.
@MainActor
final class BackgroundDownload {
    private let task: any ContinuedTask
    /// Every download the task has covered, finished ones included, so its progress never goes back.
    private var coveredIDs: Set<Int> = []
    private(set) var isEnded = false

    init(task: any ContinuedTask) {
        self.task = task
    }

    func covers(_ id: Int) -> Bool { coveredIDs.contains(id) }

    func update(downloads: [TorrentItem], all torrents: [TorrentItem], speed: UInt64) {
        guard !isEnded, let first = downloads.first else { return }
        coveredIDs.formUnion(downloads.map(\.id))
        let covered = torrents.filter { coveredIDs.contains($0.id) }
        let total = covered.reduce(UInt64(0)) { $0 + $1.sizeWhenDone }
        let done = covered.reduce(UInt64(0)) { $0 + $1.doneBytes }

        // Counted in bytes, so even a slow finish keeps moving.
        task.progress.totalUnitCount = Int64(clamping: max(total, 1))
        task.progress.completedUnitCount = Int64(clamping: done)
        let percent = TRFormat.percent(total > 0 ? Double(done) / Double(total) : 0)
        task.updateTitle(
            downloads.count == 1 ? first.name : "Downloading \(downloads.count) transfers",
            subtitle: "\(percent) • ↓ \(TRFormat.compactSpeed(speed))"
        )
    }

    /// iOS shows an unsuccessful task as failed. Nothing has failed when a download only pauses.
    func end(pausedBecause pause: BackgroundPause? = nil) {
        guard !isEnded else { return }
        isEnded = true
        if pause != nil {
            task.updateTitle("Paused in the background", subtitle: "Open Transmission to continue")
        }
        task.setTaskCompleted(success: true)
    }
}
