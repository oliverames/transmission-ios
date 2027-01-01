import AppIntents
import SwiftUI
import WidgetKit

private struct TransfersEntry: TimelineEntry {
    let date: Date
    let snapshot: TransfersSnapshot?

    /// The app updates the widget at least every 30 minutes while something moves. Later than this, iOS has closed it.
    static let freshFor: TimeInterval = 45 * 60

    var isOutdated: Bool {
        guard let snapshot, snapshot.downloadingCount + snapshot.seedingCount > 0 else { return false }
        return date >= snapshot.updatedAt.addingTimeInterval(Self.freshFor)
    }
}

private struct TransfersProvider: TimelineProvider {
    func placeholder(in context: Context) -> TransfersEntry {
        TransfersEntry(date: .now, snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (TransfersEntry) -> Void) {
        completion(TransfersEntry(date: .now, snapshot: context.isPreview ? .sample : .load()))
    }

    /// The app reloads the widget when something changes. The second entry is for when it no longer can.
    func getTimeline(in context: Context, completion: @escaping (Timeline<TransfersEntry>) -> Void) {
        let now = TransfersEntry(date: .now, snapshot: .load())
        var entries = [now]
        if let snapshot = now.snapshot, snapshot.downloadingCount + snapshot.seedingCount > 0, !now.isOutdated {
            entries.append(TransfersEntry(date: snapshot.updatedAt.addingTimeInterval(TransfersEntry.freshFor), snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .never))
    }
}

struct TransfersWidget: Widget {
    static let kind = "TransfersWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: TransfersProvider()) { entry in
            TransfersWidgetView(snapshot: entry.snapshot ?? TransfersSnapshot(), isAvailable: entry.snapshot != nil, isOutdated: entry.isOutdated)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Transfers")
        .description("See how your downloads are coming along.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct TransfersWidgetView: View {
    let snapshot: TransfersSnapshot
    let isAvailable: Bool
    let isOutdated: Bool
    @Environment(\.widgetFamily) private var family

    private var lead: TransfersSnapshot.Transfer? { snapshot.transfers.first }

    private var summary: String {
        guard isAvailable else { return "Transmission" }
        if isOutdated {
            let time = snapshot.updatedAt.formatted(date: .omitted, time: .shortened)
            return String(localized: "Updated \(time)", comment: "When a widget last had news from the app.")
        }
        if snapshot.downloadingCount > 0 { return String(localized: "\(snapshot.downloadingCount) downloading") }
        if snapshot.seedingCount > 0 { return String(localized: "\(snapshot.seedingCount) seeding") }
        return snapshot.totalCount == 0 ? String(localized: "No transfers") : String(localized: "All paused")
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(
                snapshot.downloadingCount > 0 && !isOutdated ? "\(summary) • \(wholePercent(snapshot.overallProgress))" : summary,
                systemImage: "arrow.up.arrow.down"
            )
        case .accessoryCircular:
            let showsProgress = isAvailable && !isOutdated && snapshot.downloadingCount > 0
            Gauge(value: showsProgress ? snapshot.overallProgress : 0) {
                Image(systemName: "arrow.down")
            } currentValueLabel: {
                if showsProgress {
                    Text(wholePercent(snapshot.overallProgress))
                } else if !isAvailable || isOutdated {
                    Image(systemName: "arrow.up.arrow.down")
                } else {
                    Image(systemName: snapshot.seedingCount > 0 ? "arrow.up" : "pause.fill")
                }
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel("Transmission")
            .accessibilityValue(summary)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label(summary, systemImage: "arrow.up.arrow.down")
                    .font(.headline)
                    .widgetAccentable()
                if let lead {
                    Text(lead.name).lineLimit(1).truncationMode(.middle).privacySensitive()
                    ProgressView(value: lead.progress).accessibilityLabel("Progress")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(TransferLink.url(for: lead?.id))
        case .systemMedium:
            VStack(alignment: .leading, spacing: 8) {
                header
                if snapshot.transfers.isEmpty {
                    emptyMessage
                } else {
                    ForEach(snapshot.transfers.prefix(3)) { transfer in
                        if let url = TransferLink.url(for: transfer.id) {
                            Link(destination: url) { TransferLine(transfer: transfer) }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                header
                Spacer(minLength: 0)
                if let lead {
                    Text(wholePercent(lead.progress))
                        .font(.title.weight(.bold).monospacedDigit())
                        .widgetAccentable()
                    TransferLine(transfer: lead, showsPercent: false)
                } else {
                    emptyMessage
                }
            }
            .widgetURL(TransferLink.url(for: lead?.id))
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: snapshot.speedLimitsEnabled ? "tortoise.fill" : "arrow.up.arrow.down.circle.fill")
                .foregroundStyle(snapshot.speedLimitsEnabled ? TransmissionTheme.turtleTeal : TransmissionTheme.accentRedBright)
                .widgetAccentable()
                .accessibilityHidden(true)
            Text(summary)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.caption.weight(.semibold))
    }

    private var emptyMessage: some View {
        Text(isAvailable ? "Add a magnet link or torrent file to get started." : "Open Transmission to see your transfers here.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

private struct TransferLine: View {
    let transfer: TransfersSnapshot.Transfer
    var showsPercent = true

    private var color: Color {
        switch transfer.state {
        case .downloading: TransmissionTheme.downloadingBlue
        case .seeding: TransmissionTheme.seedingGreen
        case .verifying: TransmissionTheme.checkingYellow
        case .paused: TransmissionTheme.pausedGray
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(transfer.name)
                    .privacySensitive()
                    .lineLimit(showsPercent ? 1 : 2)
                    .truncationMode(.middle)
                if showsPercent {
                    Spacer(minLength: 8)
                    Text(wholePercent(transfer.progress))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption.weight(.medium))
            ProgressView(value: transfer.progress)
                .tint(color)
                .widgetAccentable()
                .accessibilityLabel("Progress")
        }
    }
}

/// Rounded down, so an unfinished transfer never reads as 100%.
func wholePercent(_ fraction: Double) -> String {
    "\(Int((max(0, min(1, fraction)) * 100).rounded(.down)))%"
}

struct SpeedLimitControl: ControlWidget {
    static let kind = "SpeedLimitControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: Provider()) { isOn in
            ControlWidgetToggle("Speed Limit Mode", isOn: isOn, action: SetSpeedLimitModeIntent()) { isOn in
                Label(isOn ? "On" : "Off", systemImage: isOn ? "tortoise.fill" : "tortoise")
            }
            .tint(TransmissionTheme.turtleTeal)
        }
        .displayName("Speed Limit Mode")
        .description("Slow Transmission down to your alternative speed limits.")
    }

    struct Provider: ControlValueProvider {
        let previewValue = false

        func currentValue() async throws -> Bool {
            guard let snapshot = TransfersSnapshot.load() else { throw TransferIntentError.appUnavailable }
            return snapshot.speedLimitsEnabled
        }
    }
}

struct PauseAllControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "PauseAllControl") {
            ControlWidgetButton(action: PauseAllTransfersIntent()) {
                Label("Pause Transfers", systemImage: "pause.fill")
            }
        }
        .displayName("Pause Transfers")
        .description("Pause every transfer in Transmission.")
    }
}

#if DEBUG
#Preview("Small", as: .systemSmall) { TransfersWidget() } timeline: {
    TransfersEntry(date: .now, snapshot: .sample)
    TransfersEntry(date: .now, snapshot: .init())
    TransfersEntry(date: .now.addingTimeInterval(3600), snapshot: .sample)
}

#Preview("Medium", as: .systemMedium) { TransfersWidget() } timeline: {
    TransfersEntry(date: .now, snapshot: .sample)
}

#Preview("Rectangular", as: .accessoryRectangular) { TransfersWidget() } timeline: {
    TransfersEntry(date: .now, snapshot: .sample)
}
#endif
