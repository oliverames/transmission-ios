import ActivityKit
import Foundation

/// One Live Activity follows one transfer, or stands for the transfers that have none of their own.
struct TransferActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        enum Ending: String, Codable, Sendable {
            case finished, paused, removed
            /// Stopped by an error, which `stateText` explains.
            case failed
        }

        var name: String
        /// What it is doing, in the app's own words.
        var stateText: String
        /// `nil` while nothing can be measured, as when it looks for peers.
        var progress: Double?
        var isUploading = false
        var downloadSpeed: UInt64 = 0
        var uploadSpeed: UInt64 = 0
        var peers = 0
        var secondsLeft = -1
        var speedLimitsEnabled = false
        /// The app is about to be suspended by iOS.
        var isSuspended = false
        var ending: Ending?
    }

    /// The transfer's info hash, or `nil` for the summary of the rest.
    var transferID: String?
}
