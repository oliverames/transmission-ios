import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private typealias ActivityState = TransferActivityAttributes.ContentState

struct TransmissionLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TransferActivityAttributes.self) { context in
            LiveActivityContentView(state: context.state.current(isStale: context.isStale), transferID: context.attributes.transferID)
                .widgetURL(TransferLink.url(for: context.attributes.transferID))
        } dynamicIsland: { context in
            let state = context.state.current(isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: state.symbolName)
                            .font(.headline)
                            .foregroundStyle(state.color)
                        if let progress = state.progress {
                            Text(wholePercent(progress))
                                .font(.headline.monospacedDigit())
                        }
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.leading, 8)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    SpeedLabel(state: state)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.trailing, 8)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        // On its own row: beside the camera, a long name squeezes both sides into slivers.
                        Text(state.name)
                            .privacySensitive()
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        LiveActivityProgressBar(state: state)
                        DetailRow(state: state)
                        LiveActivityButtons(state: state, transferID: context.attributes.transferID)
                    }
                    .padding(.top, 2)
                    // Keeps the text clear of the island's rounded corners.
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                Image(systemName: state.symbolName)
                    .foregroundStyle(state.color)
            } compactTrailing: {
                CompactTrailingView(state: state)
            } minimal: {
                ProgressRing(state: state)
            }
            .widgetURL(TransferLink.url(for: context.attributes.transferID))
        }
        // The small size is what Apple Watch and CarPlay show.
        .supplementalActivityFamilies([.small, .medium])
    }
}

private struct LiveActivityContentView: View {
    let state: ActivityState
    let transferID: String?
    @Environment(\.activityFamily) private var family

    var body: some View {
        if family == .small {
            SmallLiveActivityView(state: state)
        } else {
            LockScreenLiveActivityView(state: state, transferID: transferID)
        }
    }
}

private struct SmallLiveActivityView: View {
    let state: ActivityState

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(state.name)
                    .privacySensitive()
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                if let progress = state.progress { Text(wholePercent(progress)).monospacedDigit() }
            }
            .font(.caption.weight(.semibold))
            LiveActivityProgressBar(state: state)
            Text(state.statusText)
                .privacySensitive(state.ending == .failed)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(8)
    }
}

private struct LockScreenLiveActivityView: View {
    let state: ActivityState
    let transferID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: state.symbolName)
                    .font(.title2)
                    .foregroundStyle(state.color)
                    .widgetAccentable()

                VStack(alignment: .leading, spacing: 1) {
                    Text(state.name)
                        .privacySensitive()
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(state.statusText)
                        .privacySensitive(state.ending == .failed)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let progress = state.progress {
                    Text(wholePercent(progress))
                        .font(.headline.monospacedDigit().weight(.bold))
                        .widgetAccentable()
                }
            }

            LiveActivityProgressBar(state: state)

            if state.isRunning {
                HStack {
                    SpeedLabel(state: state)
                    Spacer()
                    if state.peers > 0 {
                        Label(state.peers.formatted(), systemImage: "person.2.fill")
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("\(state.peers) peers")
                    }
                    if state.secondsLeft >= 0 {
                        Spacer()
                        Label(TRFormat.duration(state.secondsLeft), systemImage: "clock")
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("\(TRFormat.duration(state.secondsLeft)) left")
                    }
                }
                .font(.caption.monospacedDigit().weight(.medium))
                .lineLimit(1)

                LiveActivityButtons(state: state, transferID: transferID)
            }
        }
        .padding(14)
    }
}

/// The state, then the time left or the peers.
private struct DetailRow: View {
    let state: ActivityState

    var body: some View {
        HStack {
            Text(state.statusText)
            Spacer()
            if state.isRunning {
                if state.secondsLeft >= 0 {
                    Text("\(TRFormat.duration(state.secondsLeft)) left")
                } else if state.peers > 0 {
                    Text("\(state.peers) peers")
                }
            }
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

private struct SpeedLabel: View {
    let state: ActivityState

    var body: some View {
        if state.isRunning {
            HStack(spacing: 10) {
                if state.downloadSpeed > 0 {
                    Label(TRFormat.compactSpeed(state.downloadSpeed), systemImage: "arrow.down")
                        .foregroundStyle(TransmissionTheme.downloadingBlue)
                }
                if state.uploadSpeed > 0, state.isUploading || state.downloadSpeed == 0 {
                    Label(TRFormat.compactSpeed(state.uploadSpeed), systemImage: "arrow.up")
                        .foregroundStyle(TransmissionTheme.seedingGreen)
                }
            }
            .widgetAccentable()
        }
    }
}

private struct LiveActivityButtons: View {
    let state: ActivityState
    let transferID: String?

    var body: some View {
        if state.isRunning {
            HStack(spacing: 10) {
                if let transferID {
                    Button(intent: PauseOneTransferIntent(transferID: transferID)) {
                        Label("Pause", systemImage: "pause.fill").frame(maxWidth: .infinity)
                    }
                } else {
                    Button(intent: PauseAllTransfersIntent()) {
                        Label("Pause All", systemImage: "pause.fill").frame(maxWidth: .infinity)
                    }
                }
                Button(intent: SetSpeedLimitModeIntent(value: !state.speedLimitsEnabled)) {
                    Label("Speed Limit", systemImage: state.speedLimitsEnabled ? "tortoise.fill" : "tortoise")
                        .frame(maxWidth: .infinity)
                }
                .accessibilityAddTraits(state.speedLimitsEnabled ? .isSelected : [])
                .tint(state.speedLimitsEnabled ? TransmissionTheme.turtleTeal : .primary)
            }
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .buttonStyle(.bordered)
        }
    }
}

/// Shows the speed where it fits on one line and a progress ring in iPhone Duo's narrow island.
private struct CompactTrailingView: View {
    let state: ActivityState
    @Environment(\.isDynamicIslandLimitedInWidth) private var isLimitedInWidth

    var body: some View {
        let speed = state.isUploading ? state.uploadSpeed : state.downloadSpeed
        if isLimitedInWidth || speed == 0 || !state.isRunning {
            ProgressRing(state: state)
        } else {
            ViewThatFits(in: .horizontal) {
                Text(widgetCompactSpeed(speed))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(state.color)
                    .lineLimit(1)
                ProgressRing(state: state)
            }
        }
    }
}

private struct ProgressRing: View {
    let state: ActivityState

    var body: some View {
        ZStack {
            Circle().stroke(state.color.opacity(0.3), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0, min(1, state.progress ?? 0)))
                .stroke(state.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: state.smallSymbolName)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(state.color)
        }
        .frame(width: 20, height: 20)
        .padding(2)
        .accessibilityElement()
        .accessibilityLabel(state.statusText)
        .accessibilityValue(state.progress.map(TRFormat.percent) ?? "")
    }
}

/// Drawn by hand because a Live Activity ignores `tint` on a linear `ProgressView`.
private struct LiveActivityProgressBar: View {
    let state: ActivityState

    var body: some View {
        GeometryReader { proxy in
            let fraction = max(0, min(1, state.progress ?? 0))
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.18))
                Capsule()
                    .fill(state.color)
                    .frame(width: max(fraction > 0 ? 6 : 0, proxy.size.width * fraction))
                    .widgetAccentable()
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

private func widgetCompactSpeed(_ bytesPerSec: UInt64) -> String {
    let d = Double(bytesPerSec)
    if d >= 1_000_000 { return String(localized: "\(TRFormat.decimal(d / 1_000_000, digits: 1))M", comment: "Megabytes per second, as short as possible.") }
    if d >= 1_000 { return String(localized: "\(TRFormat.decimal(d / 1_000, digits: 0))K", comment: "Kilobytes per second, as short as possible.") }
    return String(localized: "\(String(bytesPerSec))B", comment: "Bytes per second, as short as possible.")
}

private extension TransferActivityAttributes.ContentState {
    /// Without news from the app, iOS has suspended it, so nothing must look as if it still runs.
    func current(isStale: Bool) -> Self {
        var state = self
        if isStale, ending == nil { state.isSuspended = true }
        return state
    }

    var isRunning: Bool { ending == nil && !isSuspended }

    var statusText: String {
        switch ending {
        case .finished: String(localized: "Finished")
        case .paused: String(localized: "Paused")
        case .removed: String(localized: "Removed")
        case .failed: stateText
        case nil: isSuspended ? String(localized: "Paused, open to continue") : stateText
        }
    }

    var color: Color {
        if ending == .finished { return TransmissionTheme.seedingGreen }
        if ending == .failed { return TransmissionTheme.errorRed }
        if !isRunning { return .secondary }
        return isUploading ? TransmissionTheme.seedingGreen : TransmissionTheme.downloadingBlue
    }

    var symbolName: String {
        if ending == .finished { return "checkmark.circle.fill" }
        if ending == .failed { return "exclamationmark.triangle.fill" }
        if !isRunning { return "pause.circle.fill" }
        if speedLimitsEnabled { return "tortoise.circle.fill" }
        return isUploading ? "arrow.up.circle.fill" : "arrow.down.circle.fill"
    }

    var smallSymbolName: String {
        if ending == .finished { return "checkmark" }
        if ending == .failed { return "exclamationmark" }
        if !isRunning { return "pause.fill" }
        return isUploading ? "arrow.up" : "arrow.down"
    }
}

#if DEBUG
private extension TransferActivityAttributes.ContentState {
    static let downloading = Self(
        name: "Ubuntu 26.04.1 LTS Desktop (ARM64)", stateText: "Downloading", progress: 0.69,
        downloadSpeed: 14_800_000, uploadSpeed: 700_000, peers: 42, secondsLeft: 109
    )
    static let searching = Self(name: "Debian 14 DVD", stateText: "Finding peers")
    static let suspended = Self(name: "Debian 14 DVD", stateText: "Downloading", progress: 0.2, isSuspended: true)
    static let failed = Self(
        name: "Debian 14 DVD", stateText: "Not enough remaining disk space. Free some space, then resume.", progress: 0.8, ending: .failed
    )
    static let finished = Self(name: "Debian 14 DVD", stateText: "Downloading", progress: 1, ending: .finished)
}

#Preview("Lock Screen", as: .content, using: TransferActivityAttributes(transferID: "1")) {
    TransmissionLiveActivityWidget()
} contentStates: {
    TransferActivityAttributes.ContentState.downloading
    TransferActivityAttributes.ContentState.searching
    TransferActivityAttributes.ContentState.suspended
    TransferActivityAttributes.ContentState.failed
    TransferActivityAttributes.ContentState.finished
}

#Preview("Expanded", as: .dynamicIsland(.expanded), using: TransferActivityAttributes(transferID: "1")) {
    TransmissionLiveActivityWidget()
} contentStates: {
    TransferActivityAttributes.ContentState.downloading
}
#endif
