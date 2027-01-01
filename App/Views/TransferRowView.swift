import SwiftUI

struct TransferRowView: View, Equatable {
    let item: TorrentItem
    let isSelected: Bool
    let group: TransferGroup?
    let rowStyle: TransferRowStyle
    let listBarStyle: ListBarStyle
    let pieces: [Float]
    let availability: [Int8]
    let onTogglePlayPause: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item
            && lhs.isSelected == rhs.isSelected
            && lhs.group == rhs.group
            && lhs.rowStyle == rhs.rowStyle
            && lhs.listBarStyle == rhs.listBarStyle
            && lhs.pieces == rhs.pieces
            && lhs.availability == rhs.availability
    }

    var body: some View {
        // The standard card is unchanged; accessibility text sizes stack each line so nothing is cut off.
        let stacksDetails = dynamicTypeSize.isAccessibilitySize
        let detailLayout = stacksDetails
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 6))
        let isCompact = rowStyle == .compact

        VStack(alignment: .leading, spacing: isCompact ? 6 : 9) {
            if stacksDetails {
                HStack {
                    statusBadge(groupColor: group?.displayColor)
                    Spacer(minLength: 4)
                    playPauseButton
                }
                nameAndSize(group: group, isCompact: isCompact)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    statusBadge(groupColor: group?.displayColor)
                    nameAndSize(group: group, isCompact: isCompact)
                    Spacer(minLength: 4)
                    playPauseButton
                }
            }

            if listBarStyle == .pieces && item.hasMetadata {
                MiniPiecesBarView(
                    completeness: pieces,
                    tintColor: item.barColor
                )
                .equatable()
                .frame(height: isCompact ? 6 : 9)
            } else if listBarStyle == .availability && item.hasMetadata {
                MiniAvailabilityBarView(
                    availability: availability,
                    tintColor: item.barColor
                )
                .equatable()
                .frame(height: isCompact ? 6 : 9)
            } else {
                TransmissionProgressBar(
                    progress: item.displayProgress,
                    color: item.barColor,
                    isCompact: isCompact
                )
            }

            detailLayout {
                Group {
                    if stacksDetails {
                        Text(item.statusLine)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Text(item.statusLine)
                            Text(item.shortStatusLine)
                        }
                    }
                }
                    .font(.caption)
                    .foregroundStyle(item.hasFileError ? TransmissionTheme.errorText : .secondary)
                    .lineLimit(stacksDetails ? 3 : 1)
                    .truncationMode(.tail)

                if !stacksDetails {
                    Spacer(minLength: 4)
                }

                if item.downloadSpeed > 0 || item.uploadSpeed > 0 {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { speeds }
                        VStack(alignment: .leading, spacing: 4) { speeds }
                    }
                    .labelStyle(CompactSpeedLabelStyle())
                    .lineLimit(1)
                    .fixedSize(horizontal: !stacksDetails, vertical: false)
                    .layoutPriority(2)
                } else if isCompact {
                    Text(TRFormat.percent(item.displayProgress))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, isCompact ? 10 : 13)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(isSelected ? 0.38 : 0.06),
                            lineWidth: isSelected ? 2 : 0.75
                        )
                }
        }
    }

    private func nameAndSize(group: TransferGroup?, isCompact: Bool) -> some View {
        let stacksDetails = dynamicTypeSize.isAccessibilitySize
        let detailLayout = stacksDetails
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 6))

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(item.name)
                    .font(isCompact ? .subheadline.weight(.semibold) : .headline)
                    .foregroundStyle(.primary)
                    .lineLimit(stacksDetails ? nil : (isCompact ? 1 : 2))
                    .multilineTextAlignment(.leading)

                if item.priority != .normal {
                    Image(systemName: item.priority == .high ? "chevron.up.2" : "chevron.down.2")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(item.priority == .high ? "High priority" : "Low priority")
                }

                if item.isPrivate {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Private")
                }
            }

            if !isCompact {
                detailLayout {
                    if let group {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(group.displayColor)
                                .frame(width: 6, height: 6)
                            Text(group.name)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(group.displayColor.opacity(0.12), in: Capsule())
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    Group {
                        if stacksDetails {
                            Text(item.progressSummary)
                                .lineLimit(3)
                        } else {
                            ViewThatFits(in: .horizontal) {
                                Text(item.progressSummary)
                                Text(item.shortProgressSummary)
                            }
                            .lineLimit(1)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var speeds: some View {
        if item.downloadSpeed > 0 {
            Label(TRFormat.compactSpeed(item.downloadSpeed), systemImage: "arrow.down")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(TransmissionTheme.downloadingText)
        }
        if item.uploadSpeed > 0 {
            Label(TRFormat.compactSpeed(item.uploadSpeed), systemImage: "arrow.up")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(TransmissionTheme.seedingText)
        }
    }

    private var playPauseButton: some View {
        Button {
            withAnimation(.snappy) {
                onTogglePlayPause()
            }
        } label: {
            Image(systemName: item.status.isActive ? "pause.fill" : "play.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(TransmissionTheme.glassTint)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(width: 32, height: 32)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.status.isActive ? "Pause \(item.name)" : "Resume \(item.name)")
    }

    private func statusBadge(groupColor: Color?) -> some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(item.barColor.opacity(0.14))
                .frame(width: 36, height: 36)
                .overlay {
                    Image(systemName: iconName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(item.barColor)
                }

            if let groupColor {
                Circle()
                    .fill(groupColor)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().stroke(Color(.secondarySystemGroupedBackground), lineWidth: 1.5))
                    .offset(x: 2, y: 2)
            }
        }
    }

    private var iconName: String {
        if item.hasFileError { return "exclamationmark.triangle.fill" }
        if !item.hasMetadata { return "link" }
        switch item.status {
        case .checking, .checkWait: return "checkmark.shield.fill"
        case .downloading, .downloadWait: return item.isFolder ? "folder.fill" : "doc.fill"
        case .seeding, .seedWait: return "checkmark.circle.fill"
        case .stopped: return item.isComplete ? "checkmark.circle" : (item.isFolder ? "folder" : "doc")
        }
    }
}

/// Classic Transmission gradient progress bar reimagined for iOS 27.
struct TransmissionProgressBar: View {
    let progress: Double
    let color: Color
    var isCompact: Bool = false

    var body: some View {
        let clamped = max(0, min(1, progress))
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.09))

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.88), color],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: max(clamped > 0 ? 6 : 0, proxy.size.width * clamped))
                    .animation(.smooth(duration: 0.35), value: clamped)
            }
        }
        .frame(height: isCompact ? 5 : 8)
    }
}

struct CompactSpeedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon
            configuration.title
        }
    }
}
