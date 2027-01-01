import AppIntents

/// What a Focus does with transfers, set in the Settings app under Focus.
struct FocusRule: Codable, Equatable {
    var action: UsageRules.Action
    /// High priority transfers go on when the others are paused.
    var keepsHighPriority: Bool
}

enum FocusAction: String, AppEnum {
    case slowDown, pause

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Transfers"
    static let caseDisplayRepresentations: [FocusAction: DisplayRepresentation] = [
        .slowDown: "Slow Down",
        .pause: "Pause"
    ]
}

struct TransferFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Slow Down or Pause Transfers"
    static let description = IntentDescription("Slows down or pauses transfers while this Focus is on.")

    /// iOS runs this without values when the Focus ends.
    @Parameter(title: "Transfers")
    var action: FocusAction?

    @Parameter(title: "Continue High Priority Transfers", default: true)
    var keepsHighPriority: Bool

    var displayRepresentation: DisplayRepresentation {
        switch action {
        case .slowDown: "Slow Down Transfers"
        case .pause: "Pause Transfers"
        case nil: "Transfers Continue"
        }
    }

    var rule: FocusRule? {
        action.map { FocusRule(action: $0 == .pause ? .pause : .slowDown, keepsHighPriority: keepsHighPriority) }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        TransmissionStore.shared.focusRule = rule
        await TransmissionStore.shared.finishSystemRequest()
        return .result()
    }
}
