import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct TransmissionLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TransmissionActivityAttributes.self) { context in
            LiveActivityContentView(state: context.state, isStale: context.isStale)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: context.state.symbolName)
                            .font(.headline)
                            .foregroundStyle(context.state.isTurtleMode ? TransmissionTheme.turtleTeal : TransmissionTheme.accentRedBright)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Transmission")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text("\(context.state.activeCount) Active")
                                .font(.caption.weight(.bold))
                        }
                        .lineLimit(1)
                        .fixedSize()
                    }
                    .padding(.leading, 8)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Label(TRFormat.compactSpeed(context.state.downloadSpeedBytesPerSec), systemImage: "arrow.down")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(TransmissionTheme.downloadingBlue)
                        Label(TRFormat.compactSpeed(context.state.uploadSpeedBytesPerSec), systemImage: "arrow.up")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(TransmissionTheme.seedingGreen)
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.trailing, 8)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        // On its own row: beside the camera, a long name squeezes both sides into slivers.
                        Text(context.state.leadTorrentName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        LiveActivityProgressBar(state: context.state)
                        HStack {
                            Text(wholePercent(context.state.overallProgress))
                                .font(.caption2.monospacedDigit().weight(.semibold))
                            Spacer()
                            if context.isStale || context.state.isPaused {
                                Text(context.state.isPaused ? "Paused in the background" : "Waiting for update")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else if context.state.leadTorrentETA >= 0 {
                                Text("\(TRFormat.duration(context.state.leadTorrentETA)) remaining")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } else if context.state.seedingCount > 0 {
                                Text("Seeding \(context.state.seedingCount)")
                                    .font(.caption2)
                                    .foregroundStyle(TransmissionTheme.seedingGreen)
                            }
                        }
                        LiveActivityButtons(state: context.state)
                    }
                    .padding(.top, 2)
                    // Keeps the text clear of the island's rounded corners.
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                Image(systemName: context.state.symbolName)
                    .foregroundStyle(context.state.isTurtleMode ? TransmissionTheme.turtleTeal : TransmissionTheme.accentRedBright)
            } compactTrailing: {
                CompactTrailingView(state: context.state)
            } minimal: {
                ProgressRing(state: context.state)
            }
        }
        // The small size is what Apple Watch and CarPlay show.
        .supplementalActivityFamilies([.small, .medium])
    }
}

private struct LiveActivityContentView: View {
    let state: TransmissionActivityAttributes.ContentState
    let isStale: Bool
    @Environment(\.activityFamily) private var family

    var body: some View {
        if family == .small {
            SmallLiveActivityView(state: state)
        } else {
            LockScreenLiveActivityView(state: state, isStale: isStale)
        }
    }
}

private struct SmallLiveActivityView: View {
    let state: TransmissionActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(state.leadTorrentName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                Text(wholePercent(state.overallProgress)).monospacedDigit()
            }
            .font(.caption.weight(.semibold))
            LiveActivityProgressBar(state: state)
            Label(
                TRFormat.compactSpeed(state.downloadingCount > 0 ? state.downloadSpeedBytesPerSec : state.uploadSpeedBytesPerSec),
                systemImage: state.downloadingCount > 0 ? "arrow.down" : "arrow.up"
            )
            .font(.caption2.monospacedDigit())
            .foregroundStyle(state.downloadingCount > 0 ? TransmissionTheme.downloadingBlue : TransmissionTheme.seedingGreen)
        }
        .padding(8)
    }
}

private struct LiveActivityButtons: View {
    let state: TransmissionActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 10) {
            Button(intent: PauseAllTransfersIntent()) {
                Label(state.activeCount == 1 ? "Pause" : "Pause All", systemImage: "pause.fill")
                    .frame(maxWidth: .infinity)
            }
            Button(intent: SetSpeedLimitModeIntent(value: !state.isTurtleMode)) {
                Label(state.isTurtleMode ? "Full Speed" : "Slow Down", systemImage: state.isTurtleMode ? "hare.fill" : "tortoise.fill")
                    .frame(maxWidth: .infinity)
            }
            .tint(TransmissionTheme.turtleTeal)
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .buttonStyle(.bordered)
    }
}

/// Shows the speed where it fits on one line and a progress ring in iPhone Duo's narrow island.
private struct CompactTrailingView: View {
    let state: TransmissionActivityAttributes.ContentState
    @Environment(\.isDynamicIslandLimitedInWidth) private var isLimitedInWidth

    var body: some View {
        if isLimitedInWidth {
            ProgressRing(state: state)
        } else {
            ViewThatFits(in: .horizontal) {
                Text(widgetCompactSpeed(state.downloadSpeedBytesPerSec))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(state.downloadingCount > 0 ? TransmissionTheme.downloadingBlue : TransmissionTheme.seedingGreen)
                    .lineLimit(1)
                ProgressRing(state: state)
            }
        }
    }
}

private struct ProgressRing: View {
    let state: TransmissionActivityAttributes.ContentState

    var body: some View {
        let color = state.downloadingCount > 0 ? TransmissionTheme.downloadingBlue : TransmissionTheme.seedingGreen
        ZStack {
            Circle().stroke(color.opacity(0.3), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0, min(1, state.overallProgress)))
                .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: state.downloadingCount > 0 ? "arrow.down" : "arrow.up")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(color)
        }
        .frame(width: 20, height: 20)
        .padding(2)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(TRFormat.percent(state.overallProgress))
    }
}

/// Drawn by hand because a Live Activity ignores `tint` on a linear `ProgressView`.
private struct LiveActivityProgressBar: View {
    let state: TransmissionActivityAttributes.ContentState

    var body: some View {
        GeometryReader { proxy in
            let fraction = max(0, min(1, state.overallProgress))
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.18))
                Capsule()
                    .fill(state.downloadingCount > 0 ? TransmissionTheme.downloadingBlue : TransmissionTheme.seedingGreen)
                    .frame(width: max(fraction > 0 ? 6 : 0, proxy.size.width * fraction))
                    .widgetAccentable()
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(TRFormat.percent(state.overallProgress))
    }
}

private struct LockScreenLiveActivityView: View {
    let state: TransmissionActivityAttributes.ContentState
    let isStale: Bool
    @Environment(\.widgetRenderingMode) private var widgetRenderingMode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            widgetRenderingMode == .accented
                                ? AnyShapeStyle(.primary.opacity(0.18))
                                : AnyShapeStyle(TransmissionTheme.accentRed.gradient)
                        )
                        .frame(width: 28, height: 28)
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                }
                .widgetAccentable()

                VStack(alignment: .leading, spacing: 1) {
                    Text(state.leadTorrentName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if state.isTurtleMode {
                    Image(systemName: "tortoise.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TransmissionTheme.turtleTeal)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(TransmissionTheme.turtleTeal.opacity(0.18), in: Capsule())
                        .widgetAccentable()
                }

                Text(wholePercent(state.overallProgress))
                    .font(.headline.monospacedDigit().weight(.bold))
                    .widgetAccentable()
            }

            LiveActivityProgressBar(state: state)

            HStack {
                Label(TRFormat.compactSpeed(state.downloadSpeedBytesPerSec), systemImage: "arrow.down")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(TransmissionTheme.downloadingBlue)
                    .widgetAccentable()
                Spacer()
                Label(TRFormat.compactSpeed(state.uploadSpeedBytesPerSec), systemImage: "arrow.up")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(TransmissionTheme.seedingGreen)
                    .widgetAccentable()
                if state.leadTorrentETA >= 0, !isStale, !state.isPaused {
                    Spacer()
                    Label(TRFormat.duration(state.leadTorrentETA), systemImage: "clock")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            LiveActivityButtons(state: state)
        }
        .padding(14)
    }

    private var subtitle: String {
        if isStale || state.isPaused {
            return state.isPaused ? "Paused in the background" : "Waiting for update"
        }
        if state.activeCount == 1 {
            return state.downloadingCount > 0 ? "Downloading" : "Seeding"
        }
        return "\(state.downloadingCount) downloading • \(state.seedingCount) seeding"
    }
}

private func widgetCompactSpeed(_ bytesPerSec: UInt64) -> String {
    let d = Double(bytesPerSec)
    if d >= 1_000_000 { return String(format: "%.1fM", d / 1_000_000) }
    if d >= 1_000 { return String(format: "%.0fK", d / 1_000) }
    return "\(bytesPerSec)B"
}

#if DEBUG
private extension TransmissionActivityAttributes.ContentState {
    static let sample = Self(
        activeCount: 3, downloadingCount: 1, seedingCount: 2,
        downloadSpeedBytesPerSec: 14_800_000, uploadSpeedBytesPerSec: 4_700_000,
        overallProgress: 0.69, leadTorrentName: "Ubuntu 26.04.1 LTS Desktop (ARM64)",
        leadTorrentProgress: 0.69, leadTorrentETA: 109, isTurtleMode: false, isPaused: false
    )
}

#Preview("Lock Screen", as: .content, using: TransmissionActivityAttributes()) {
    TransmissionLiveActivityWidget()
} contentStates: {
    TransmissionActivityAttributes.ContentState.sample
}

#Preview("Expanded", as: .dynamicIsland(.expanded), using: TransmissionActivityAttributes()) {
    TransmissionLiveActivityWidget()
} contentStates: {
    TransmissionActivityAttributes.ContentState.sample
}

#Preview("Compact", as: .dynamicIsland(.compact), using: TransmissionActivityAttributes()) {
    TransmissionLiveActivityWidget()
} contentStates: {
    TransmissionActivityAttributes.ContentState.sample
}
#endif

private extension TransmissionActivityAttributes.ContentState {
    var symbolName: String {
        if isTurtleMode { return "tortoise.fill" }
        return downloadingCount > 0 ? "arrow.down.circle.fill" : "arrow.up.circle.fill"
    }
}
