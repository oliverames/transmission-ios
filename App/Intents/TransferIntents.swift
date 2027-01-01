import AppIntents

struct AddTransferIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Transfer"
    static let description = IntentDescription("Opens a magnet link or the web address of a torrent file in Transmission.")
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Link", inputOptions: String.IntentInputOptions(keyboardType: .URL, capitalizationType: .none, autocorrect: false))
    var link: String

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$link) to Transmission")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let isValidMagnet = lower.hasPrefix("magnet:?")
        let isValidWeb = (lower.hasPrefix("http://") || lower.hasPrefix("https://")) && URL(string: text)?.host()?.isEmpty == false
        guard isValidMagnet || isValidWeb else {
            throw TransferIntentError.unsupportedLink
        }
        try await Servers.shared.store.addTorrentFromIntent(text)
        return .result()
    }
}

struct OpenTransferIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Transfer"
    static let description = IntentDescription("Shows a transfer in Transmission.")
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Transfer")
    var target: TransferEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        Servers.shared.show(nil)
        guard TransmissionStore.shared.openTransfer(hash: target.id) else { throw TransferIntentError.transferNotFound }
        return .result()
    }
}

struct PauseTransferIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Transfer"
    static let description = IntentDescription("Pauses one transfer.")

    @Parameter(title: "Transfer")
    var transfer: TransferEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Pause \(\.$transfer)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = TransmissionStore.shared
        guard let item = store.transfer(hash: transfer.id) else { throw TransferIntentError.transferNotFound }
        store.stopTorrent(item.id)
        await store.finishSystemRequest()
        return .result(dialog: "Paused \(item.name).")
    }
}

/// Opens the app, because iOS lets a download continue in the background only when it starts in the foreground.
struct ResumeTransferIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Transfer"
    static let description = IntentDescription("Opens Transmission and resumes one transfer.")
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Transfer")
    var transfer: TransferEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Resume \(\.$transfer)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let store = TransmissionStore.shared
        guard let item = store.transfer(hash: transfer.id) else { throw TransferIntentError.transferNotFound }
        store.startTorrent(item.id)
        return .result()
    }
}

struct ResumeAllTransfersIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume All Transfers"
    static let description = IntentDescription("Opens Transmission and resumes every paused transfer.")
    static var supportedModes: IntentModes { .foreground }

    @MainActor
    func perform() async throws -> some IntentResult {
        TransmissionStore.shared.refreshSnapshot()
        TransmissionStore.shared.startAll()
        return .result()
    }
}

struct GetTransferStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Transfer Status"
    static let description = IntentDescription("Says how many transfers are running and how far along the downloads are.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[TransferEntity]> & ProvidesDialog {
        let store = TransmissionStore.shared
        store.refreshSnapshot()
        let summary = store.makeSnapshot()
        let entities = store.torrents.map(TransferEntity.init)
        guard summary.downloadingCount > 0 else {
            return .result(
                value: entities,
                dialog: "Nothing is downloading. Transfers seeding: \(summary.seedingCount)."
            )
        }
        return .result(
            value: entities,
            dialog: "Transfers downloading: \(summary.downloadingCount), \(TRFormat.percent(summary.overallProgress)) complete. Transfers seeding: \(summary.seedingCount)."
        )
    }
}

struct TransmissionShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .red

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTransferIntent(),
            phrases: ["Add a transfer to \(.applicationName)", "Add a magnet link to \(.applicationName)"],
            shortTitle: "Add Transfer", systemImageName: "plus"
        )
        AppShortcut(
            intent: GetTransferStatusIntent(),
            phrases: ["Check my downloads in \(.applicationName)", "Get \(.applicationName) status"],
            shortTitle: "Transfer Status", systemImageName: "arrow.up.arrow.down.circle"
        )
        AppShortcut(
            intent: PauseAllTransfersIntent(),
            phrases: ["Pause \(.applicationName)", "Pause all transfers in \(.applicationName)"],
            shortTitle: "Pause All", systemImageName: "pause.fill"
        )
        AppShortcut(
            intent: ResumeAllTransfersIntent(),
            phrases: ["Resume \(.applicationName)", "Resume all transfers in \(.applicationName)"],
            shortTitle: "Resume All", systemImageName: "play.fill"
        )
        AppShortcut(
            intent: SetSpeedLimitModeIntent(),
            phrases: ["Set speed limit mode in \(.applicationName)"],
            shortTitle: "Speed Limit Mode", systemImageName: "tortoise.fill"
        )
        AppShortcut(
            intent: OpenTransferIntent(),
            phrases: ["Open \(\.$target) in \(.applicationName)", "Open a transfer in \(.applicationName)"],
            shortTitle: "Open Transfer", systemImageName: "doc.text.magnifyingglass"
        )
    }
}
