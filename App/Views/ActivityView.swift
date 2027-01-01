import SwiftUI

struct ActivityView: View {
    @Environment(TransmissionStore.self) private var store
    @State private var isConfirmingResetStats = false

    var body: some View {
        FoldColumns {
            LiveBandwidthCard()
            SpeedChartCard()
        } trailing: {
            StatusCard()
            StatsCard(title: "Current Session", isCumulative: false)
            StatsCard(title: "All Sessions", isCumulative: true)
        }
        .navigationTitle("Activity")
        .toolbar {
            if !store.isServer {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Reset Statistics", systemImage: "arrow.counterclockwise", role: .destructive) {
                        if store.isAlertSuppressed(.resetStats) {
                            store.resetStats()
                        } else {
                            isConfirmingResetStats = true
                        }
                    }
                    .tint(TransmissionTheme.glassTint)
                    .confirmationDialog("Reset Statistics?", isPresented: $isConfirmingResetStats, titleVisibility: .visible) {
                        Button("Reset", role: .destructive) { store.resetStats() }
                        Button("Reset and Don't Ask Again", role: .destructive) {
                            store.suppressAlert(.resetStats)
                            store.resetStats()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This clears the totals for all sessions: downloaded, uploaded and running time. It can't be undone.")
                    }
                }
            }
        }
    }
}

/// Fills the space beside the list while no transfer is open.
struct AllTransfersView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("All Transfers")
                        .font(.title3.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose a transfer to see its files, peers, and trackers here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                LiveBandwidthCard()
                SpeedChartCard()
                StatusCard()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground))
    }
}

/// Cards that scroll in one column, or in two where there is room. On an iPhone Duo the space between the columns is
/// at the fold, also while it lies flat, so folding it moves nothing across.
private struct FoldColumns<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static var spacing: CGFloat { 16 }

    var body: some View {
        GeometryReader { proxy in
            let columns = columns(in: proxy)
            let layout = columns.map { AnyLayout(HStackLayout(alignment: .top, spacing: $0.gap)) }
                ?? AnyLayout(VStackLayout(spacing: Self.spacing))
            ScrollView {
                layout {
                    VStack(spacing: Self.spacing) { leading }
                        .frame(width: columns?.leadingWidth)
                    VStack(spacing: Self.spacing) { trailing }
                }
                .padding(.horizontal, Self.spacing)
                .padding(.vertical, 12)
            }
        }
        .background(Color(.systemGroupedBackground))
    }

    private func columns(in proxy: GeometryProxy) -> (leadingWidth: CGFloat, gap: CGFloat)? {
        let width = proxy.size.width
        guard width >= 700, !dynamicTypeSize.isAccessibilitySize else { return nil }
        var fold: CGRect?
        if #available(iOS 27.1, *) {
            fold = proxy.reservedRegions(kind: .division, options: .includeInactive).map(\.frame)
                .first { $0.height > $0.width && $0.minX > width / 4 && $0.maxX < width * 3 / 4 }
        }
        let middle = fold?.midX ?? width / 2
        let gap = max(Self.spacing, fold?.width ?? 0)
        return (middle - gap / 2 - Self.spacing, gap)
    }
}

private struct LiveBandwidthCard: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 14) {
            let tileLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 12))
                : AnyLayout(HStackLayout(spacing: 12))
            tileLayout {
                speedTile(
                    label: "Download",
                    value: TRFormat.speed(store.totalDownloadSpeed),
                    symbol: "arrow.down.circle.fill",
                    color: TransmissionTheme.downloadingText
                )
                speedTile(
                    label: "Upload",
                    value: TRFormat.speed(store.totalUploadSpeed),
                    symbol: "arrow.up.circle.fill",
                    color: TransmissionTheme.seedingText
                )
            }

            HStack {
                Button {
                    withAnimation(.snappy) {
                        store.toggleTurtleMode()
                    }
                } label: {
                    Label(
                        store.settings.altSpeedEnabled
                            ? "Speed Limit On (↓ \(store.settings.altSpeedDownKBps) / ↑ \(store.settings.altSpeedUpKBps) KB/s)"
                            : "Turn On Speed Limit",
                        systemImage: store.settings.altSpeedEnabled ? "tortoise.fill" : "tortoise"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .tint(store.settings.altSpeedEnabled ? TransmissionTheme.turtleText : TransmissionTheme.glassTint)
            }
        }
        .activityCard()
    }

    private func speedTile(label: LocalizedStringKey, value: String, symbol: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(label, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            Text(value)
                .font(.title3.monospacedDigit().weight(.bold))
                .minimumScaleFactor(0.75)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct SpeedChartCard: View {
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SpeedChartHeader(title: "Speed")

            if store.globalSpeedHistory.count >= 2 {
                SpeedChart(samples: store.globalSpeedHistory)
                    .frame(height: 170)
            } else {
                Text("Start a transfer to see live bandwidth history.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 110)
            }
        }
        .activityCard()
    }
}

private struct StatusCard: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = 20.0

    var body: some View {
        // All of it is about this device.
        if !store.isServer { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Status")
                .font(.subheadline.weight(.semibold))

            integration("Background Transfers", icon: "arrow.down.circle.dotted") {
                Text(store.backgroundCoordinator.backgroundStatusSummary)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Divider()

            integration("Live Activity", icon: "platter.filled.top.and.arrow.up.iphone") {
                Text(store.liveActivity.lastStatusNote)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(store.liveActivity.isActivityActive ? TransmissionTheme.seedingText : .secondary)
            }

            Divider()

            integration("Port Forwarding", icon: "network") {
                Text(portForwardingLabel)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(store.portForwardingState == .mapped ? TransmissionTheme.seedingText : .secondary)
            }
        }
        .labelReservedIconWidth(iconWidth)
        .activityCard()
    }

    private func integration(_ name: LocalizedStringKey, icon: String, @ViewBuilder status: () -> some View) -> some View {
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Label(name, systemImage: icon)
                .font(.subheadline)
                .layoutPriority(1)
            if !isStacked { Spacer(minLength: 4) }
            status()
                .multilineTextAlignment(isStacked ? .leading : .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var portForwardingLabel: String {
        switch store.portForwardingState {
        case .mapped: String(localized: "Mapped (Port \(String(store.settings.peerPort)))")
        case .mapping: String(localized: "Mapping…")
        case .unmapping: String(localized: "Unmapping…")
        case .error: String(localized: "Error")
        default: String(localized: "Unmapped")
        }
    }
}

private struct StatsCard: View {
    let title: LocalizedStringKey
    let isCumulative: Bool
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        let stats = isCumulative ? store.cumulativeStats : store.sessionStats
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            InfoRow("Downloaded", TRFormat.bytes(stats.downloadedBytes))
            Divider()
            InfoRow("Uploaded", TRFormat.bytes(stats.uploadedBytes))
            Divider()
            InfoRow("Share Ratio", TRFormat.ratio(stats.ratio))
            Divider()
            InfoRow("Time Active", TRFormat.duration(stats.secondsActive))
            Divider()
            InfoRow("Torrents Added", stats.filesAdded.formatted())
            if stats.sessionCount > 1 {
                Divider()
                InfoRow("Sessions Started", stats.sessionCount.formatted())
            }
        }
        .activityCard()
    }
}

private extension View {
    func activityCard() -> some View {
        padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
