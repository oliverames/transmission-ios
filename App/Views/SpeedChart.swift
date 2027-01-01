import Charts
import SwiftUI

/// Download and upload over the last minutes. The upload line is dashed, so color is not the only difference.
struct SpeedChart: View, Equatable {
    let samples: [SpeedSample]
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.samples == rhs.samples
    }

    private func peaks() -> (down: UInt64, up: UInt64) {
        var peakDown: UInt64 = 0
        var peakUp: UInt64 = 0
        for sample in samples {
            if sample.downloadBytesPerSec > peakDown { peakDown = sample.downloadBytesPerSec }
            if sample.uploadBytesPerSec > peakUp { peakUp = sample.uploadBytesPerSec }
        }
        return (peakDown, peakUp)
    }

    var body: some View {
        let (peakDown, peakUp) = peaks()
        let peak = max(peakDown, peakUp)
        // Below a megabyte per second, a scale in MB/s would only show 0.0.
        let (unit, unitName) = peak >= 1_000_000 ? (1_000_000.0, "MB/s") : (1_000.0, "KB/s")

        Chart {
            series(\.downloadBytesPerSec, name: "Download", unit: unit, color: TransmissionTheme.downloadingBlue, dash: [])
            series(\.uploadBytesPerSec, name: "Upload", unit: unit, color: TransmissionTheme.seedingGreen, dash: [5, 4])
        }
        .chartYAxisLabel(unitName)
        .chartXAxis(.hidden)
        // With no traffic, the scale would otherwise be made up.
        .chartYScale(domain: 0...max(Double(peak) / unit * 1.1, 1))
        // Hundreds of points are no use to hear one by one.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speed graph")
        .accessibilityValue(voiceOverEnabled ? summary(peakDown: peakDown, peakUp: peakUp) : "")
    }

    @ChartContentBuilder
    private func series(
        _ speed: KeyPath<SpeedSample, UInt64>, name: String, unit: Double, color: Color, dash: [CGFloat]
    ) -> some ChartContent {
        let fill = LinearGradient(colors: [color.opacity(0.22), color.opacity(0.02)], startPoint: .top, endPoint: .bottom)
        let stroke = StrokeStyle(lineWidth: 2, lineCap: .round, dash: dash)
        ForEach(samples) { sample in
            AreaMark(
                x: .value("Time", sample.timestamp), y: .value(name, Double(sample[keyPath: speed]) / unit),
                series: .value("Series", "\(name) area"), stacking: .unstacked
            )
            .foregroundStyle(fill)
            .interpolationMethod(.monotone)

            LineMark(
                x: .value("Time", sample.timestamp), y: .value(name, Double(sample[keyPath: speed]) / unit),
                series: .value("Series", name)
            )
            .foregroundStyle(color)
            .lineStyle(stroke)
            .interpolationMethod(.monotone)
        }
    }

    private func summary(peakDown: UInt64, peakUp: UInt64) -> String {
        let downNow = TRFormat.speed(samples.last?.downloadBytesPerSec ?? 0)
        let upNow = TRFormat.speed(samples.last?.uploadBytesPerSec ?? 0)
        return String(localized: """
            Download \(downNow), highest \(TRFormat.speed(peakDown)). \
            Upload \(upNow), highest \(TRFormat.speed(peakUp)).
            """, comment: "Read aloud for the speed graph: the speed now and the highest one shown.")
    }
}

struct SpeedChartHeader: View {
    let title: LocalizedStringKey

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                heading
                Spacer()
                legend
            }
            VStack(alignment: .leading, spacing: 6) {
                heading
                legend
            }
        }
    }

    private var heading: some View {
        Text(title).font(.subheadline.weight(.semibold))
    }

    private var legend: some View {
        HStack(spacing: 12) {
            key("Down", color: TransmissionTheme.downloadingBlue, dash: [])
            key("Up", color: TransmissionTheme.seedingGreen, dash: [4, 3])
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func key(_ name: LocalizedStringKey, color: Color, dash: [CGFloat]) -> some View {
        HStack(spacing: 4) {
            Line().stroke(color, style: StrokeStyle(lineWidth: 2, dash: dash)).frame(width: 14, height: 2)
            Text(name)
        }
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { $0.addLines([CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY)]) }
        }
    }
}

/// A name and its value, read as one. At the largest text sizes the value goes below, so neither is cut off.
struct InfoRow: View {
    let label: LocalizedStringKey
    let value: String
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ label: LocalizedStringKey, _ value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        let isStacked = typeSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(label)
                .foregroundStyle(.secondary)
            if !isStacked { Spacer(minLength: 0) }
            Text(value)
                .monospacedDigit()
                .multilineTextAlignment(isStacked ? .leading : .trailing)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
