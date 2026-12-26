import AppIntents

/// Lets intents compiled into both the app and its widgets reach the engine, which only the app has.
@MainActor
enum TransferControl {
    enum Command {
        case pauseAll
        case setSpeedLimits(Bool)
    }

    static var handler: ((Command) async -> Void)?

    static func perform(_ command: Command) async throws {
        guard let handler else { throw TransferIntentError.appUnavailable }
        await handler(command)
    }
}

enum TransferIntentError: Error, CustomLocalizedStringResourceConvertible {
    case appUnavailable
    case transferNotFound
    case unsupportedLink

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .appUnavailable: "Open Transmission and try again."
        case .transferNotFound: "That transfer is no longer in Transmission."
        case .unsupportedLink: "Transmission can open magnet links and web addresses of torrent files."
        }
    }
}

struct PauseAllTransfersIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause All Transfers"
    static let description = IntentDescription("Pauses every download and stops seeding.")
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await TransferControl.perform(.pauseAll)
        return .result()
    }
}

struct SetSpeedLimitModeIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Set Speed Limit Mode"
    static let description = IntentDescription("Turns the slower speed limits from Transmission's settings on or off.")
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Speed Limit Mode")
    var value: Bool

    init() {}

    init(value: Bool) {
        self.value = value
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Set Speed Limit Mode to \(\.$value)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await TransferControl.perform(.setSpeedLimits(value))
        return .result()
    }
}
