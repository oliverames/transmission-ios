import SwiftUI
import UniformTypeIdentifiers

enum TransmissionTheme {
    /// Signature Transmission gearshift crimson accent.
    static let accentRed = Color(red: 0.78, green: 0.16, blue: 0.17)
    static let accentRedBright = Color(red: 0.90, green: 0.24, blue: 0.25)
    /// For links, switches and other actions. Red is kept for the brand and for adding a transfer.
    static let actionTint = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.38, green: 0.67, blue: 1.0, alpha: 1)
            : UIColor(red: 0.02, green: 0.40, blue: 0.84, alpha: 1)
    })

    /// Classic Transmission progress bar colors (matching macosx/ProgressGradients.mm).
    static let downloadingBlue = Color(red: 0.22, green: 0.56, blue: 0.96)
    static let seedingGreen = Color(red: 0.24, green: 0.78, blue: 0.34)
    static let ratioSeedLightGreen = Color(red: 0.44, green: 0.87, blue: 0.48)
    static let checkingYellow = Color(red: 0.91, green: 0.72, blue: 0.14)
    static let errorRed = Color(red: 0.88, green: 0.28, blue: 0.30)
    static let pausedGray = Color(red: 0.55, green: 0.57, blue: 0.61)
    static let turtleTeal = Color(red: 0.16, green: 0.64, blue: 0.82)
    static let pieceBlinkOrange = Color.orange
}

extension UTType {
    static let torrent = UTType(importedAs: "org.bittorrent.torrent")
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
            return String(localized: "\(String(format: "%.1f", d / 1_000_000_000)) GB/s")
        } else if d >= 1_000_000 {
            return String(localized: "\(String(format: "%.1f", d / 1_000_000)) MB/s")
        } else if d >= 1_000 {
            return String(localized: "\(String(format: "%.0f", d / 1_000)) KB/s")
        } else {
            return String(localized: "\(String(bytesPerSec)) B/s")
        }
    }

    static func percent(_ fraction: Double) -> String {
        let clamped = max(0.0, min(1.0, fraction))
        guard clamped < 1 else { return "100%" }
        // Rounded down, so an unfinished transfer never reads as 100%.
        return String(format: "%.1f%%", (clamped * 1000.0).rounded(.down) / 10.0)
    }

    static func ratio(_ value: Double) -> String {
        if value <= -2.0 {
            return "∞"
        }
        if value < 0 {
            return String(localized: "N/A", comment: "Shown instead of a ratio when there is none.")
        }
        return String(format: "%.2f", value)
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
