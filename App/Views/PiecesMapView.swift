import SwiftUI

/// Horizontal Transmission Pieces Bar for the transfer list row.
struct MiniPiecesBarView: View, Equatable {
    let completeness: [Float]
    let tintColor: Color

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let capsule = Path(roundedRect: rect, cornerRadius: size.height / 2)
            context.fill(capsule, with: .color(Color.primary.opacity(0.09)))

            guard !completeness.isEmpty else { return }
            let count = completeness.count
            let cellWidth = size.width / CGFloat(count)

            context.clip(to: capsule)
            var fullPath = Path()
            for idx in 0..<count {
                let val = CGFloat(max(0, min(1, completeness[idx])))
                guard val > 0.01 else { continue }
                let cellRect = CGRect(
                    x: CGFloat(idx) * cellWidth,
                    y: 0,
                    width: ceil(cellWidth),
                    height: size.height
                )
                if val >= 0.999 {
                    fullPath.addRect(cellRect)
                } else {
                    context.fill(Path(cellRect), with: .color(tintColor.opacity(0.25 + 0.75 * val)))
                }
            }
            if !fullPath.isEmpty {
                context.fill(fullPath, with: .color(tintColor))
            }
        }
    }
}

/// Horizontal Transmission Availability Bar for the transfer list row (matching Mac View > Availability).
struct MiniAvailabilityBarView: View, Equatable {
    let availability: [Int8]
    let tintColor: Color

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let capsule = Path(roundedRect: rect, cornerRadius: size.height / 2)
            context.fill(capsule, with: .color(Color.primary.opacity(0.09)))

            guard !availability.isEmpty else { return }
            let count = availability.count
            let cellWidth = size.width / CGFloat(count)

            context.clip(to: capsule)
            var havePath = Path()
            var missingPath = Path()
            for idx in 0..<count {
                let avail = availability[idx]
                let cellRect = CGRect(
                    x: CGFloat(idx) * cellWidth,
                    y: 0,
                    width: ceil(cellWidth),
                    height: size.height
                )
                if avail == -1 {
                    havePath.addRect(cellRect)
                } else if avail == 0 {
                    missingPath.addRect(cellRect)
                } else {
                    let fraction = min(1.0, Double(avail) / 10.0)
                    context.fill(Path(cellRect), with: .color(TransmissionTheme.seedingGreen.opacity(0.25 + 0.65 * fraction)))
                }
            }
            if !havePath.isEmpty {
                context.fill(havePath, with: .color(tintColor))
            }
            if !missingPath.isEmpty {
                context.fill(missingPath, with: .color(TransmissionTheme.errorRed.opacity(0.65)))
            }
        }
    }
}

enum PiecesDisplayMode: String, CaseIterable, Identifiable {
    case progress = "Progress"
    case availability = "Availability"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .progress: "Progress"
        case .availability: "Availability"
        }
    }
}

/// Authentic Transmission 18x18 Pieces Map (matching macosx/PiecesView.mm),
/// including orange blink feedback when a piece transitions to complete.
struct PiecesMapView: View {
    let torrentID: Int
    let pieceCount: Int
    let completeness: [Float]
    let availability: [Int8]
    @Binding var mode: PiecesDisplayMode

    @State private var previousCompleteness: [Float] = []
    @State private var blinkingIndices: Set<Int> = []
    @State private var blinkTasks: [UUID: Task<Void, Never>] = [:]

    private let maxAcross = 18
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiatesWithoutColor
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Pieces Mode", selection: $mode) {
                ForEach(PiecesDisplayMode.allCases) { m in
                    Text(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)

            let cellCount = min(max(1, pieceCount), maxAcross * maxAcross)
            let across = max(1, Int(ceil(sqrt(Double(cellCount)))))
            let rows = max(1, Int(ceil(Double(cellCount) / Double(across))))

            Canvas { context, size in
                let gap: CGFloat = 2
                let cellW = (size.width - gap * CGFloat(across - 1)) / CGFloat(across)
                let cellH = (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows)

                if differentiatesWithoutColor {
                    for i in 0..<cellCount {
                        let row = i / across
                        let col = i % across
                        let rect = CGRect(
                            x: CGFloat(col) * (cellW + gap),
                            y: CGFloat(row) * (cellH + gap),
                            width: max(2, cellW),
                            height: max(2, cellH)
                        )
                        draw(mark(at: i), in: rect, color: colorForCell(at: i), context: context)
                    }
                } else {
                    var havePath = Path()
                    var missingPath = Path()
                    var blinkPath = Path()
                    for i in 0..<cellCount {
                        let row = i / across
                        let col = i % across
                        let rect = CGRect(
                            x: CGFloat(col) * (cellW + gap),
                            y: CGFloat(row) * (cellH + gap),
                            width: max(2, cellW),
                            height: max(2, cellH)
                        )
                        let rounded = Path(roundedRect: rect, cornerRadius: 3)
                        if blinkingIndices.contains(i) {
                            blinkPath.addPath(rounded)
                        } else if mode == .progress {
                            let val = i < completeness.count ? Double(max(0, min(1, completeness[i]))) : 0
                            if val >= 0.999 {
                                havePath.addPath(rounded)
                            } else if val <= 0.001 {
                                missingPath.addPath(rounded)
                            } else {
                                context.fill(rounded, with: .color(TransmissionTheme.downloadingBlue.opacity(0.2 + 0.7 * val)))
                            }
                        } else {
                            let avail = i < availability.count ? availability[i] : 0
                            if avail == -1 {
                                havePath.addPath(rounded)
                            } else if avail == 0 {
                                missingPath.addPath(rounded)
                            } else {
                                let fraction = min(1.0, Double(avail) / 10.0)
                                context.fill(rounded, with: .color(TransmissionTheme.seedingGreen.opacity(0.25 + 0.75 * fraction)))
                            }
                        }
                    }
                    if !missingPath.isEmpty { context.fill(missingPath, with: .color(Color.primary.opacity(0.08))) }
                    if !havePath.isEmpty { context.fill(havePath, with: .color(TransmissionTheme.downloadingBlue)) }
                    if !blinkPath.isEmpty { context.fill(blinkPath, with: .color(TransmissionTheme.pieceBlinkOrange)) }
                }
            }
            .accessibilityElement()
            .accessibilityLabel(mode == .progress ? "Pieces map, progress" : "Pieces map, availability")
            .accessibilityValue(voiceOverEnabled ? accessibilitySummary : "")
            .aspectRatio(CGFloat(across) / CGFloat(rows), contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 340)
            .padding(10)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onAppear {
                if previousCompleteness.isEmpty { previousCompleteness = completeness }
            }
            .onDisappear {
                blinkTasks.values.forEach { $0.cancel() }
                blinkTasks.removeAll()
                blinkingIndices.removeAll()
            }
            .onChange(of: completeness) { _, newValue in
                detectBlinks(newValue)
            }

            legendView
        }
    }

    private var accessibilitySummary: String {
        let have = completeness.isEmpty ? 0 : Double(completeness.reduce(0, +)) / Double(completeness.count)
        guard mode == .availability, !availability.isEmpty else {
            return String(localized: "\(TRFormat.percent(have)) of \(pieceCount) pieces complete")
        }
        let missing = availability.count { $0 == 0 }
        return missing == 0
            ? String(localized: "Every section is available")
            : String(localized: "\(missing) of \(availability.count) sections unavailable")
    }

    private enum Mark { case full, dot, hollow }

    /// The shape says the same as the color: a full cell is here, a dot is on its way or available, an outline is missing.
    private func mark(at index: Int) -> Mark {
        switch mode {
        case .progress:
            let part = index < completeness.count ? completeness[index] : 0
            return part >= 0.999 ? .full : (part <= 0.001 ? .hollow : .dot)
        case .availability:
            let count = index < availability.count ? availability[index] : 0
            return count == -1 ? .full : (count == 0 ? .hollow : .dot)
        }
    }

    private func draw(_ mark: Mark, in rect: CGRect, color: Color, context: GraphicsContext) {
        switch mark {
        case .full: context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(color))
        case .dot: context.fill(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.22, dy: rect.height * 0.22)), with: .color(color))
        case .hollow: context.stroke(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3), with: .color(.secondary))
        }
    }

    private func colorForCell(at index: Int) -> Color {
        if blinkingIndices.contains(index) {
            return TransmissionTheme.pieceBlinkOrange
        }

        switch mode {
        case .progress:
            guard index < completeness.count else { return Color.primary.opacity(0.08) }
            let val = Double(max(0, min(1, completeness[index])))
            if val >= 0.999 {
                return TransmissionTheme.downloadingBlue
            } else if val <= 0.001 {
                return Color.primary.opacity(0.08)
            } else {
                return TransmissionTheme.downloadingBlue.opacity(0.2 + 0.7 * val)
            }
        case .availability:
            guard index < availability.count else { return Color.primary.opacity(0.08) }
            let avail = availability[index]
            if avail == -1 {
                return TransmissionTheme.downloadingBlue
            } else if avail == 0 {
                return Color.primary.opacity(0.08)
            } else {
                let fraction = min(1.0, Double(avail) / 10.0)
                return TransmissionTheme.seedingGreen.opacity(0.25 + 0.75 * fraction)
            }
        }
    }

    private func detectBlinks(_ newValues: [Float]) {
        guard previousCompleteness.count == newValues.count else {
            previousCompleteness = newValues
            return
        }
        var newlyDone: Set<Int> = []
        for idx in newValues.indices {
            if previousCompleteness[idx] < 1.0 && newValues[idx] >= 1.0 {
                newlyDone.insert(idx)
            }
        }
        previousCompleteness = newValues
        guard !newlyDone.isEmpty else { return }
        blinkingIndices.formUnion(newlyDone)
        let id = UUID()
        blinkTasks[id] = Task {
            defer { blinkTasks[id] = nil }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            blinkingIndices.subtract(newlyDone)
        }
    }

    private var legendView: some View {
        HStack(spacing: 14) {
            legendDot(color: TransmissionTheme.downloadingBlue, label: "Have")
            if mode == .availability {
                legendDot(color: TransmissionTheme.seedingGreen, label: "Available", mark: .dot)
            } else {
                legendDot(color: TransmissionTheme.downloadingBlue.opacity(0.45), label: "Partial", mark: .dot)
            }
            legendDot(color: Color.primary.opacity(0.12), label: "Missing", mark: .hollow)
            legendDot(color: TransmissionTheme.pieceBlinkOrange, label: "Just Finished")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func legendDot(color: Color, label: LocalizedStringKey, mark: Mark = .full) -> some View {
        HStack(spacing: 4) {
            Group {
                switch differentiatesWithoutColor ? mark : .full {
                case .full: RoundedRectangle(cornerRadius: 2).fill(color)
                case .dot: Circle().fill(color).padding(1)
                case .hollow: RoundedRectangle(cornerRadius: 2).strokeBorder(.secondary)
                }
            }
            .frame(width: 9, height: 9)
            Text(label)
        }
    }
}
