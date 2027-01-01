import SwiftUI
import UniformTypeIdentifiers

enum TransmissionTheme {
    /// Signature Transmission gearshift crimson accent.
    static let accentRed = Color(red: 0.78, green: 0.16, blue: 0.17)
    static let accentRedBright = Color(red: 0.90, green: 0.24, blue: 0.25)
    /// For every button on Liquid Glass: toolbars, the selected tab and the buttons on cards.
    static let glassTint = text(Color(red: 1.0, green: 0.33, blue: 0.32), onLight: accentRed)
    /// For links, switches and other actions in the content itself.
    static let actionTint = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.38, green: 0.67, blue: 1.0, alpha: 1)
            : UIColor(red: 0.02, green: 0.40, blue: 0.84, alpha: 1)
    })

    /// Classic Transmission progress bar colors (matching macosx/ProgressGradients.mm).
    static let downloadingBlue = Color(red: 0.22, green: 0.56, blue: 0.96)
    static let magnetRed = Color(red: 0.84, green: 0.28, blue: 0.34)
    static let seedingGreen = Color(red: 0.24, green: 0.78, blue: 0.34)
    static let ratioSeedLightGreen = Color(red: 0.44, green: 0.87, blue: 0.48)
    static let checkingYellow = Color(red: 0.91, green: 0.72, blue: 0.14)
    static let errorRed = Color(red: 0.88, green: 0.28, blue: 0.30)
    static let pausedGray = Color(red: 0.55, green: 0.57, blue: 0.61)
    static let turtleTeal = Color(red: 0.16, green: 0.64, blue: 0.82)
    static let pieceBlinkOrange = Color.orange

    /// The same colors for text. In light mode they are darker, because small text in the bar colors is hard to read on white.
    static let downloadingText = text(downloadingBlue, onLight: Color(red: 0.17, green: 0.43, blue: 0.74))
    static let seedingText = text(seedingGreen, onLight: Color(red: 0.15, green: 0.49, blue: 0.21))
    static let checkingText = text(checkingYellow, onLight: Color(red: 0.52, green: 0.41, blue: 0.08))
    static let errorText = text(errorRed, onLight: Color(red: 0.76, green: 0.24, blue: 0.26))
    static let turtleText = text(turtleTeal, onLight: Color(red: 0.12, green: 0.46, blue: 0.59))

    private static func text(_ dark: Color, onLight light: Color) -> Color {
        let (light, dark) = (UIColor(light), UIColor(dark))
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

extension UTType {
    static let torrent = UTType(importedAs: "org.bittorrent.torrent")
}

extension View {
    /// A Liquid Glass button in the color that all of them share.
    func glassButton() -> some View {
        buttonStyle(.glass).tint(TransmissionTheme.glassTint)
    }
}

enum TRFormat {
    static func bytes(_ value: UInt64) -> String {
        guard value > 0 else { return String(localized: "0 KB") }
        return ByteCountFormatter.string(fromByteCount: Int64(min(value, UInt64(Int64.max))), countStyle: .file)
    }

    /// Piece sizes are powers of two, so 65,536 bytes reads as 64 KB and not 66 KB.
    static func pieceSize(_ value: UInt32) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }

    static func speed(_ bytesPerSec: UInt64) -> String {
        if bytesPerSec == 0 {
            return String(localized: "0 B/s")
        }
        return String(localized: "\(bytes(bytesPerSec))/s", comment: "A speed. The variable is an amount with its unit, such as 1.2 MB.")
    }

    static func compactSpeed(_ bytesPerSec: UInt64) -> String {
        let d = Double(bytesPerSec)
        if d >= 1_000_000_000 {
            return String(localized: "\(decimal(d / 1_000_000_000, digits: 1)) GB/s")
        } else if d >= 1_000_000 {
            return String(localized: "\(decimal(d / 1_000_000, digits: 1)) MB/s")
        } else if d >= 1_000 {
            return String(localized: "\(decimal(d / 1_000, digits: 0)) KB/s")
        } else {
            return String(localized: "\(String(bytesPerSec)) B/s")
        }
    }

    static func decimal(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }

    static func percent(_ fraction: Double) -> String {
        let clamped = max(0.0, min(1.0, fraction))
        guard clamped < 1 else { return 1.0.formatted(.percent) }
        // Rounded down, so an unfinished transfer never reads as 100%.
        return clamped.formatted(.percent.precision(.fractionLength(1)).rounded(rule: .down))
    }

    static func ratio(_ value: Double) -> String {
        if value <= -2.0 {
            return "∞"
        }
        if value < 0 {
            return String(localized: "N/A", comment: "Shown instead of a ratio when there is none.")
        }
        return decimal(value, digits: 2)
    }

    static func eta(_ seconds: Int) -> String {
        if seconds < 0 {
            return String(localized: "Unknown")
        }
        return duration(seconds)
    }

    static func duration(_ seconds: Int) -> String {
        guard seconds > 0 else { return String(localized: "0s") }
        let d = seconds / 86400
        let h = (seconds % 86400) / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if d > 0 {
            return String(localized: "\(String(d))d \(h)h", comment: "Days and hours, as short as possible.")
        } else if h > 0 {
            return String(localized: "\(h)h \(m)m", comment: "Hours and minutes, as short as possible.")
        } else if m > 0 {
            return String(localized: "\(m)m \(s)s", comment: "Minutes and seconds, as short as possible.")
        } else {
            return String(localized: "\(s)s", comment: "Seconds, as short as possible.")
        }
    }

    static func minutesOfDay(_ minutes: Int) -> String {
        let clamped = ((minutes % 1440) + 1440) % 1440
        let h = clamped / 60
        let m = clamped % 60
        var comps = DateComponents()
        comps.hour = h
        comps.minute = m
        let date = Calendar.current.date(from: comps) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}
