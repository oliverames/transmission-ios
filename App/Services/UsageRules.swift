import Foundation
import Network

/// What to do with transfers while a connection costs money, the battery is low or no VPN protects them.
struct UsageRules: Codable, Equatable {
    enum Condition: String, Codable, CaseIterable, Identifiable {
        case noVPN, cellular, hotspot, lowDataMode, lowPowerMode, focus, lowSpace

        /// Those with a choice between slowing down and pausing in Settings.
        static let adjustable: [Condition] = [.cellular, .hotspot, .lowDataMode, .lowPowerMode]

        /// Resuming a transfer by hand must not send anything outside the VPN.
        var allowsExceptions: Bool { self != .noVPN }

        var id: Self { self }

        var title: String {
            switch self {
            case .noVPN: String(localized: "Without a VPN")
            case .cellular: String(localized: "On Cellular Data")
            case .hotspot: String(localized: "On a Personal Hotspot")
            case .lowDataMode: String(localized: "In Low Data Mode")
            case .lowPowerMode: String(localized: "In Low Power Mode")
            case .focus: String(localized: "During a Focus")
            case .lowSpace: String(localized: "Low on Space")
            }
        }

        /// What a transfer paused by this waits for.
        var pausedStatus: String {
            switch self {
            case .noVPN: String(localized: "Paused • Waiting for a VPN")
            case .cellular: String(localized: "Paused • Waiting for Wi-Fi")
            case .hotspot: String(localized: "Paused • On a Personal Hotspot")
            case .lowDataMode: String(localized: "Paused • Low Data Mode is on")
            case .lowPowerMode: String(localized: "Paused • Low Power Mode is on")
            case .focus: String(localized: "Paused • A Focus is on")
            case .lowSpace: String(localized: "Paused • Low on space")
            }
        }

        var pausedTitle: String {
            switch self {
            case .noVPN: String(localized: "Paused without a VPN")
            case .cellular: String(localized: "Paused on cellular data")
            case .hotspot: String(localized: "Paused on a Personal Hotspot")
            case .lowDataMode: String(localized: "Paused in Low Data Mode")
            case .lowPowerMode: String(localized: "Paused in Low Power Mode")
            case .focus: String(localized: "Paused during a Focus")
            case .lowSpace: String(localized: "Downloads paused to keep space free")
            }
        }

        /// What someone can do about it.
        var pausedAdvice: String {
            switch self {
            case .noVPN: String(localized: "Transfers continue when your VPN is connected. You can change this in Settings under Network.")
            case .lowSpace: String(localized: "Downloads continue when there is more free space. You can change how much to keep free in Settings under Transfers.")
            case .focus: String(localized: "Transfers continue when the Focus ends. You can resume one now, or change the Focus in the Settings app.")
            default: String(localized: "Transfers continue by themselves afterwards. You can resume one now, or change this in Settings under Network.")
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
        // Earlier versions had one rule for both.
        get { actions[condition.rawValue] ?? (condition == .hotspot ? self[.cellular] : .proceed) }
        set { actions[condition.rawValue] = newValue }
    }

    /// Whether nothing may be sent or received outside a VPN.
    var requiresVPN: Bool {
        get { self[.noVPN] == .pause }
        set { self[.noVPN] = newValue ? .pause : .proceed }
    }

    /// What a connection means for the rules.
    static func conditions(expensive: Bool, constrained: Bool, cellular: Bool, vpn: Bool) -> Set<Condition> {
        var conditions: Set<Condition> = []
        if expensive { conditions.insert(cellular ? .cellular : .hotspot) }
        if constrained { conditions.insert(.lowDataMode) }
        if !vpn { conditions.insert(.noVPN) }
        return conditions
    }

    /// The strictest rule for the conditions that are true now. The first condition wins when several are as strict.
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
    /// How often a rule has ended with transfers that the engine was still about to stop.
    private var lateStops = 0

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
    ///   - allowsExceptions: Whether a transfer that someone resumed goes on.
    mutating func apply(
        _ action: UsageRules.Action, running: Set<String>, speedLimitIsOn: Bool, speedLimitIsScheduled: Bool = false,
        allowsExceptions: Bool = true
    ) -> Changes {
        var changes = Changes()
        if action == .pause {
            lateStops = 0
            // Remote Access can resume a transfer without the app being asked.
            if allowsExceptions { resumedOrPausedByHand(stopped.intersection(running)) }
            stopped = paused.subtracting(running)
            changes.pause = allowsExceptions ? running.subtracting(exempt) : running
            paused.formUnion(changes.pause)
        } else {
            changes.resume = paused.subtracting(running)
            // The engine may not have come to stopping these. Starting them has no effect until it has.
            paused = lateStops < 10 ? paused.intersection(running).subtracting(stopped) : []
            lateStops = paused.isEmpty ? 0 : lateStops + 1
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

    /// Keeps a transfer from starting until the rule no longer applies.
    mutating func hold(_ hashes: some Sequence<String>) {
        paused.formUnion(hashes)
        exempt.subtract(hashes)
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

extension NWPath {
    /// Whether traffic normally goes through a VPN. A VPN that only reaches some addresses, such as those of an office,
    /// isn't the normal way out and doesn't count. iCloud Private Relay has no interface of its own.
    var usesVPN: Bool {
        usesInterfaceType(.other) && availableInterfaces.contains { interface in
            interface.type == .other && ["utun", "ipsec", "ppp", "tap", "tun"].contains(where: interface.name.hasPrefix)
        }
    }
}

/// Decides when downloads wait so the device doesn't run out of space.
struct SpaceFloor {
    /// The room needed above the limit before downloads go on, so they don't start and stop all the time.
    static let margin: UInt64 = 200_000_000

    private(set) var isLow = false

    mutating func update(free: UInt64?, keeping minimum: UInt64) {
        guard minimum > 0 else {
            isLow = false
            return
        }
        guard let free else { return }
        isLow = free < (isLow ? minimum + Self.margin : minimum)
    }
}
