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
            String(localized: """
                Nothing was arriving. This happens when no peer has the missing pieces or the connection is lost. \
                Transmission keeps trying while it is open.
                """)
        case .endedBySystem:
            String(localized: "iOS ended the time Transmission had in the background. Downloads continue while it is open.")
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
        var details: Double
        var movedAt: Date
    }
    private var beats: [Int: Beat] = [:]
    private var startedAt: [Int: Date] = [:]

    /// A task has just ended without progress, so only new data or a new start may ask for another one.
    mutating func forgetStarts() {
        startedAt = [:]
    }

    /// Someone started this download, so it gets time to find its first peer.
    mutating func start(_ id: Int, at now: Date = .now) {
        startedAt[id] = now
    }

    mutating func update(_ items: [TorrentItem], at now: Date = .now) {
        var current: [Int: Beat] = [:]
        for item in items {
            var beat = Beat(done: item.doneBytes, size: item.sizeWhenDone, checked: item.recheckProgress,
                            details: item.metadataPercentComplete, movedAt: .distantPast)
            if let last = beats[item.id] {
                let moved = beat.done > last.done || beat.size != last.size || beat.checked > last.checked
                    || beat.details > last.details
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
    /// Fine enough that even a slow download moves it every second.
    static let units: Int64 = 1_000_000_000_000
    /// Keeps headroom below 1.0 while work is active so recheck or newly added downloads can still advance progress.
    private static let activeCompletionRatio = 0.9995
    /// Stands in for the size of a magnet link's details, and again for its files until their size is known.
    private static let detailsSize = 1_000_000.0

    private let task: any ContinuedTask
    /// Every download the task has covered, finished ones included, so its progress never goes back.
    private var coveredIDs: Set<Int> = []
    private(set) var isEnded = false

    /// When the progress iOS sees last rose. Adding or resuming a transfer does not count: iOS ends a task
    /// whose progress stands still, however many transfers it covers.
    private var progressedAt: Date
    private var fraction = 0.0
    /// The amounts at which `fraction` was last tied to real sizes. More work continues from there, never backwards.
    private var base = (fraction: 0.0, done: 0.0, total: 0.0)
    private var lastDone = 0.0

    init(task: any ContinuedTask, at now: Date = .now) {
        self.task = task
        progressedAt = now
        task.progress.totalUnitCount = Self.units
    }

    func covers(_ id: Int) -> Bool { coveredIDs.contains(id) }

    func isStandingStill(at now: Date = .now) -> Bool {
        now.timeIntervalSince(progressedAt) >= DownloadPulse.patience
    }

    func update(downloads: [TorrentItem], all torrents: [TorrentItem], speed: UInt64, namesTransfers: Bool = true, at now: Date = .now) {
        guard !isEnded, let first = downloads.first else { return }
        coveredIDs.formUnion(downloads.map(\.id))
        var done = 0.0
        var total = 0.0
        for item in torrents where coveredIDs.contains(item.id) {
            let work = Self.work(of: item)
            done += work.done
            total += work.total
        }

        // A magnet link has no size until its details arrive, and a new transfer adds to the total.
        if base.total == 0, total > 0 {
            fraction = min(1.0, max(0.0, done / total)) * Self.activeCompletionRatio
            task.progress.completedUnitCount = Int64(fraction * Double(Self.units))
            base = (fraction, done, total)
        } else if total != base.total || done < base.done {
            let anchorDone = total > base.total && done >= lastDone ? lastDone : done
            base = (fraction, anchorDone, total)
        }
        lastDone = done
        let left = base.total - base.done
        let progress = left > 0 ? min(1.0, max(0.0, (done - base.done) / left)) : 0.0
        let new = left > 0 ? base.fraction + (1.0 - base.fraction) * progress * Self.activeCompletionRatio : fraction
        if new > fraction {
            fraction = new
            let count = Int64(fraction * Double(Self.units))
            if count > task.progress.completedUnitCount {
                task.progress.completedUnitCount = count
                progressedAt = now
            }
        }

        let detail = if speed > 0 {
            "↓ \(TRFormat.compactSpeed(speed))"
        } else {
            downloads.count == 1 ? first.phase.label : TransferPhase.findingPeers.label
        }
        task.updateTitle(
            Self.title(for: downloads, namesTransfers: namesTransfers),
            subtitle: "\(TRFormat.percent(fraction)) • \(detail)"
        )
    }

    /// iOS shows this beside the app's own Live Activities, so it doesn't repeat a name that is there already.
    static func title(for downloads: [TorrentItem], namesTransfers: Bool) -> String {
        guard downloads.count == 1 else { return String(localized: "Downloading \(downloads.count) transfers") }
        return namesTransfers ? downloads[0].name : String(localized: "Downloading in the background")
    }

    private static func work(of item: TorrentItem) -> (done: Double, total: Double) {
        guard item.hasMetadata else { return (item.metadataPercentComplete * detailsSize, detailsSize * 2) }
        let size = Double(item.sizeWhenDone)
        // Checking reads every file again, which is work of its own.
        if item.status == .checking || item.status == .checkWait {
            return (size + size * item.recheckProgress, size * 2)
        }
        return (Double(item.doneBytes), size)
    }

    /// iOS shows an unsuccessful task as failed. Nothing has failed when a download only pauses.
    /// - Parameter failed: Whether an error on this device, such as a full disk, stopped a download.
    func end(pausedBecause pause: BackgroundPause? = nil, failed: Bool = false) {
        guard !isEnded else { return }
        isEnded = true
        if pause != nil {
            task.updateTitle(String(localized: "Paused in the background"), subtitle: String(localized: "Open Transmission to continue"))
        } else if failed {
            task.updateTitle(String(localized: "Download Stopped"), subtitle: String(localized: "Open Transmission to see why"))
        } else {
            task.progress.completedUnitCount = Self.units
        }
        task.setTaskCompleted(success: !failed)
    }
}
