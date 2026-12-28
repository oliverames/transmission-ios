import Foundation

/// What to do with transfers while a connection costs money or the battery is low.
struct UsageRules: Codable, Equatable {
    enum Condition: String, Codable, CaseIterable, Identifiable {
        case cellular, lowDataMode, lowPowerMode

        var id: Self { self }

        var title: String {
            switch self {
            case .cellular: String(localized: "On Cellular or a Hotspot")
            case .lowDataMode: String(localized: "In Low Data Mode")
            case .lowPowerMode: String(localized: "In Low Power Mode")
            }
        }

        /// What a transfer paused by this waits for.
        var pausedStatus: String {
            switch self {
            case .cellular: String(localized: "Paused • Waiting for Wi-Fi")
            case .lowDataMode: String(localized: "Paused • Low Data Mode is on")
            case .lowPowerMode: String(localized: "Paused • Low Power Mode is on")
            }
        }

        var pausedTitle: String {
            switch self {
            case .cellular: String(localized: "Paused on cellular data")
            case .lowDataMode: String(localized: "Paused in Low Data Mode")
            case .lowPowerMode: String(localized: "Paused in Low Power Mode")
            }
        }
    }

    /// From the mildest to the strictest.
    enum Action: Int, Codable, CaseIterable, Identifiable, Comparable {
        case proceed, slowDown, pause

        var id: Self { self }

        var title: String {
            switch self {
            case .proceed: String(localized: "Continue")
            case .slowDown: String(localized: "Slow Down")
            case .pause: String(localized: "Pause")
            }
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private var actions: [String: Action] = [:]

    subscript(condition: Condition) -> Action {
        get { actions[condition.rawValue] ?? .proceed }
        set { actions[condition.rawValue] = newValue }
    }

    /// The strictest rule for the conditions that are true now.
    func current(in conditions: Set<Condition>) -> (action: Action, because: Condition)? {
        Condition.allCases
            .filter { conditions.contains($0) && self[$0] != .proceed }
            .map { (action: self[$0], because: $0) }
            .reduce(nil) { best, next in best.map { $0.action >= next.action ? $0 : next } ?? next }
    }
}

/// Remembers what the rules changed, so only that is undone. Kept across launches, because iOS can end the app while
/// a rule applies.
struct UsageHold: Codable, Equatable {
    /// Transfers paused by a rule, which resume by themselves.
    private(set) var paused: Set<String> = []
    /// Those of them that the engine has stopped by now. Not saved, because after a launch it may still have to stop them.
    private var stopped: Set<String> = []
    /// Transfers someone resumed or paused since. The rule leaves them alone until it no longer applies.
    private(set) var exempt: Set<String> = []
    /// Whether a rule turned Speed Limit Mode on.
    private(set) var isSlowing = false
    /// Someone turned Speed Limit Mode off anyway.
    private var leavesSpeed = false

    private enum CodingKeys: CodingKey {
        case paused, exempt, isSlowing, leavesSpeed
    }

    struct Changes: Equatable {
        var pause: Set<String> = []
        var resume: Set<String> = []
        var speedLimit: Bool?
    }

    /// - Parameters:
    ///   - running: The transfers that download, seed or wait to.
    ///   - speedLimitIsScheduled: Whether the schedule wants Speed Limit Mode on now. The engine turns it on only when
    ///     the scheduled time begins, so it has to stay on after the rule.
    mutating func apply(
        _ action: UsageRules.Action, running: Set<String>, speedLimitIsOn: Bool, speedLimitIsScheduled: Bool = false
    ) -> Changes {
        var changes = Changes()
        if action == .pause {
            // Remote Access can resume a transfer without the app being asked.
            resumedOrPausedByHand(stopped.intersection(running))
            stopped = paused.subtracting(running)
            changes.pause = running.subtracting(exempt)
            paused.formUnion(changes.pause)
        } else {
            changes.resume = paused.subtracting(running)
            paused = []
            stopped = []
            exempt = []
        }
        if action == .slowDown {
            if !speedLimitIsOn && !leavesSpeed {
                isSlowing = true
                changes.speedLimit = true
            }
        } else {
            if isSlowing && speedLimitIsOn && !speedLimitIsScheduled { changes.speedLimit = false }
            isSlowing = false
            leavesSpeed = false
        }
        return changes
    }

    mutating func resumedOrPausedByHand(_ hashes: some Sequence<String>) {
        paused.subtract(hashes)
        stopped.subtract(hashes)
        exempt.formUnion(hashes)
    }

    mutating func speedLimitTurnedOffByHand() {
        isSlowing = false
        leavesSpeed = true
    }

    mutating func forget(_ hash: String) {
        paused.remove(hash)
        stopped.remove(hash)
        exempt.remove(hash)
    }
}
