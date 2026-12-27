import AppIntents

/// The address a Live Activity opens. It only ever reaches this app.
enum TransferLink {
    static let scheme = "transmission-transfer"

    static func url(for transferID: String?) -> URL? {
        transferID.flatMap { URL(string: "\(scheme):\($0)") }
    }
}

/// Lets intents compiled into both the app and its widgets reach the engine, which only the app has.
@MainActor
enum TransferControl {
    enum Command {
        case pauseAll
        case pause(transferID: String)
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

/// The Pause button of one transfer's Live Activity. Shortcuts has its own action, which lets people pick a transfer.
struct PauseOneTransferIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause This Transfer"
    static let isDiscoverable = false
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Transfer")
    var transferID: String

    init() {}

    init(transferID: String) {
        self.transferID = transferID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await TransferControl.perform(.pause(transferID: transferID))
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
