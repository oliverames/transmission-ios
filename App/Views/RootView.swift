import SwiftUI
import UniformTypeIdentifiers

enum AppTab: String, Hashable, CaseIterable, Identifiable {
    case transfers
    case activity
    case log
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .transfers: String(localized: "Transfers")
        case .activity: String(localized: "Activity")
        case .log: String(localized: "Log")
        case .settings: String(localized: "Settings")
        }
    }

    var symbolName: String {
        switch self {
        case .transfers: "arrow.up.arrow.down.circle"
        case .activity: "chart.xyaxis.line"
        case .log: "text.alignleft"
        case .settings: "gearshape"
        }
    }
}

struct RootView: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedTab: AppTab = .transfers
    #if DEBUG
    @State private var debugPresentedSheet: DebugReviewSheet? = nil
    @State private var tourPage: String?
    #endif

    var body: some View {
        @Bindable var store = store

        TabView(selection: $selectedTab) {
            Tab(AppTab.transfers.title, systemImage: AppTab.transfers.symbolName, value: AppTab.transfers) {
                TransfersContainerView()
                    .tint(TourSearchTint.variant == "D" ? TransmissionTheme.glassTint : TransmissionTheme.actionTint)
                    .modifier(TransferDrop())
            }
            // Only problems ask for attention. Running transfers show in the list and the speed bar.
            .badge(store.errorTorrentCount)

            Tab(AppTab.activity.title, systemImage: AppTab.activity.symbolName, value: AppTab.activity) {
                NavigationStack {
                    ActivityView()
                }
                .tint(TransmissionTheme.actionTint)
            }

            // A server keeps its log to itself.
            if !store.isServer {
                Tab(AppTab.log.title, systemImage: AppTab.log.symbolName, value: AppTab.log) {
                    NavigationStack {
                        MessageLogView()
                    }
                    .tint(TransmissionTheme.actionTint)
                }
            }

            Tab(AppTab.settings.title, systemImage: AppTab.settings.symbolName, value: AppTab.settings) {
                SettingsView()
                    .tint(TransmissionTheme.actionTint)
            }
            .badge(store.feeds.unseenCount)
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: showsSpeedAccessory) {
            GlobalSpeedAccessoryBar()
        }
        .tint(TransmissionTheme.glassTint)
        .sheet(item: $store.pendingAdd, onDismiss: store.presentNextQueuedAdd) { pending in
            AddTorrentOptionsSheet(pending: pending)
        }
        .sheet(item: $store.moveRequest, onDismiss: store.moveScreenClosed) { request in
            if store.isServer { ServerMoveSheet(request: request) } else { MoveToFolderSheet(request: request) }
        }
        .sheet(item: $store.shownCode) { code in
            QRCodeSheet(code: code)
        }
        .sheet(item: $store.filesToExport) { export in
            SaveToFilesView(urls: export.urls)
                .ignoresSafeArea()
        }
        #if DEBUG
        .fullScreenCover(isPresented: Binding(get: { tourPage != nil }, set: { _ in })) { TourPage(name: tourPage ?? "") }
        .sheet(item: $debugPresentedSheet) { screen in
            switch screen {
            case .quickLimits:
                GlobalQuickOptionsSheet()
                    .presentationDetents([.medium, .large])
                    // Clear glass over the blue pieces map makes switches that are off look on.
                    .presentationBackground(.thickMaterial)
            case .addMagnet:
                AddLinkSheet(isMagnet: true)
            case .createTorrent:
                CreateTorrentSheet()
            case .groups:
                NavigationStack {
                    GroupsSettingsView()
                }
            }
        }
        #endif
        .onChange(of: store.requestedAdd) { _, request in
            if request != nil { selectedTab = .transfers }
        }
        .onChange(of: store.requestedSettings, initial: true) { _, category in
            if category != nil { selectedTab = .settings }
        }
        .onChange(of: store.openedTransferCount) {
            selectedTab = .transfers
        }
        .sensoryFeedback(.selection, trigger: store.settings.altSpeedEnabled)
        .sensoryFeedback(.success, trigger: store.completedTorrentCount) { old, new in new > old }
        .alert("Transmission", item: $store.activeAlertMessage) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .onChange(of: store.activeAlertMessage) { _, message in
            if message == nil { store.presentNextQueuedAdd() }
        }
        .alert(existingFilesQuestion.wrappedValue?.title ?? "", item: existingFilesQuestion) { question in
            switch question.kind {
            case .keptApart(_, canUseFiles: true):
                Button("Keep New Folder", role: .cancel) {}
                Button("Use Existing Files") { store.useExistingFiles(question) }
            case .keptApart(_, canUseFiles: false):
                Button("OK", role: .cancel) {}
            case .mismatch:
                Button("Download to a New Folder") { store.downloadToNewFolder(question) }
                Button("Overwrite Existing Files", role: .destructive) { store.overwriteExistingFiles(question) }
                Button("Keep Paused", role: .cancel) {}
            }
        } message: { question in
            Text(question.message)
        }
        .alert("Download Not Copied", item: unseenCopyFailure) { failure in
            Button("Try Again Later", role: .cancel) {}
            Button("Don't Copy", role: .destructive) {
                store.finishedCopies.setFolder(nil, for: failure.id)
            }
        } message: { failure in
            Text("\(failure.message)\n\nTransmission tries to copy it again the next time you open the app.")
        }
        #if DEBUG
        .task {
            applyDebugReviewLaunchArgument()
        }
        #endif
    }

    private var hasOpenRootSheet: Bool {
        store.pendingAdd != nil || store.moveRequest != nil || store.shownCode != nil || store.filesToExport != nil
    }

    /// Waits for the add sheet and for the message before it to close.
    private var existingFilesQuestion: Binding<ExistingFilesQuestion?> {
        let question = store.activeAlertMessage == nil && !hasOpenRootSheet ? store.existingFilesQuestions.first : nil
        return Binding(
            get: { question },
            set: { if $0 == nil, let question { store.existingFilesQuestions.removeAll { $0 == question } } }
        )
    }

    /// Waits for any other alert or sheet to close.
    private var unseenCopyFailure: Binding<FinishedCopies.Failure?> {
        let failure = store.activeAlertMessage == nil && !hasOpenRootSheet && store.existingFilesQuestions.isEmpty
            ? store.finishedCopies.unseenFailure : nil
        return Binding(
            get: { failure },
            set: { if $0 == nil, let failure { store.finishedCopies.markSeen(failure) } }
        )
    }

    /// Side by side, the speed bar sits under the list instead. An open transfer shows its own speeds.
    /// At accessibility text sizes a floating bar would cover too much, so it scrolls with the list.
    private var showsSpeedAccessory: Bool {
        horizontalSizeClass != .regular
            && !dynamicTypeSize.isAccessibilitySize
            && store.counts[.all] > 0
            && !(selectedTab == .transfers && store.selectedTorrentID != nil)
    }

    #if DEBUG
    private func applyDebugReviewLaunchArgument() {
        guard let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--review-screen=") }) else {
            return
        }
        let target = String(arg.dropFirst("--review-screen=".count))
        switch target {
        case "transfers":
            selectedTab = .transfers
        case "activity":
            selectedTab = .activity
        case "log":
            selectedTab = .log
        case _ where target.hasPrefix("settings"):
            selectedTab = .settings
        case "quick-limits":
            selectedTab = .transfers
            debugPresentedSheet = .quickLimits
        case "add-magnet":
            selectedTab = .transfers
            debugPresentedSheet = .addMagnet
        case "create-torrent":
            selectedTab = .transfers
            debugPresentedSheet = .createTorrent
        case "groups":
            selectedTab = .settings
            debugPresentedSheet = .groups
        case _ where target.hasPrefix("tour-"):
            TourHook.run(String(target.dropFirst(5)), store: store)
            if target == "tour-log" { selectedTab = .log }
            if target.hasPrefix("tour-page") { tourPage = String(target.dropFirst(10)) }
        case "add-options":
            selectedTab = .transfers
            store.pendingAdd = PendingTorrentAdd(
                data: nil,
                magnetLink: nil,
                sourceFileURL: nil,
                name: "Ubuntu 26.04.1 LTS Desktop (ARM64)",
                hashString: "a8e19d44f60c321b5c9f11a084e19b31c4f0d921",
                totalSize: 5_242_880_000,
                pieceCount: 10_000,
                pieceSize: 524_288,
                isPrivate: false,
                comment: "Official Ubuntu 26.04 LTS ARM64 ISO image",
                creator: "mktorrent 1.1",
                trackers: ["https://torrent.ubuntu.com/announce"],
                files: [
                    .init(id: 0, path: "ubuntu-26.04.1-desktop-arm64.iso", length: 5_242_000_000),
                    .init(id: 1, path: "SHA256SUMS", length: 1_024),
                    .init(id: 2, path: "SHA256SUMS.gpg", length: 833)
                ]
            )
        default:
            break
        }
    }
    #endif
}

#if DEBUG
private enum DebugReviewSheet: String, Identifiable {
    case quickLimits = "quick-limits"
    case addMagnet = "add-magnet"
    case createTorrent = "create-torrent"
    case groups = "groups"

    var id: String { rawValue }
}
#endif

/// One split view for every width. The system collapses it to a single column on a folded iPhone Duo or
/// other compact width, so folding and unfolding keeps the open transfer and its Back button.
private struct TransfersContainerView: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var foldCount = 0
    @State private var addSheet: AddRequest?
    @State private var isImportingFiles = false

    /// The columns as they were when the app was last in use.
    @State private var columnsInUse: NavigationSplitViewVisibility = .all

    /// Brings the list back when nothing is open beside it.
    private func showListIfNothingIsOpen() {
        if store.selectedTorrentID == nil { columnVisibility = .all }
    }

    /// Follows the selection: going back in a single column clears it.
    private var compactColumn: Binding<NavigationSplitViewColumn> {
        Binding(
            get: { store.selectedTorrentID == nil ? .sidebar : .detail },
            set: { if $0 == .sidebar { store.selectedTorrentID = nil } }
        )
    }

    // The add screens belong here, because the first transfer replaces the view that asked for them.
    var body: some View {
        content
            .sheet(item: $addSheet) { request in
                switch request {
                case .magnet: AddLinkSheet(isMagnet: true)
                case .url: AddLinkSheet(isMagnet: false)
                case .create: CreateTorrentSheet()
                case .file: EmptyView()
                }
            }
            .fileImporter(
                isPresented: $isImportingFiles,
                allowedContentTypes: [.torrent, .data],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls): urls.forEach(store.handleIncomingURL)
                case .failure(let error): store.activeAlertMessage = error.localizedDescription
                }
            }
            .onChange(of: store.requestedAdd, initial: true) { _, request in
                guard let request else { return }
                store.requestedAdd = nil
                if request == .file { isImportingFiles = true } else { addSheet = request }
            }
            // Set before the first transfer arrives, when there is no split view yet.
            .onChange(of: horizontalSizeClass, initial: true) { _, sizeClass in
                store.selectsAddedTorrents = sizeClass == .regular
            }
    }

    @ViewBuilder
    private var content: some View {
        // With nothing to list, one screen explains how to start instead of two empty columns.
        if store.counts[.all] == 0 {
            NavigationStack {
                TransfersView(highlightsSelection: false)
            }
        } else {
            splitView
        }
    }

    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: compactColumn) {
            TransfersView(highlightsSelection: horizontalSizeClass == .regular)
                .navigationSplitViewColumnWidth(min: 340, ideal: 410, max: 520)
        } detail: {
            if let id = store.selectedTorrentID {
                // A new identity per transfer, so the options never show or save another transfer's values,
                // and per fold: a details column opened beside the list can collapse without Back and Pause.
                TorrentInspectorView(torrentID: id)
                    .id([id, foldCount])
            } else {
                AllTransfersView()
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: horizontalSizeClass) { _, sizeClass in
            if sizeClass != .regular { foldCount += 1 }
        }
        // iOS resizes the window for its app switcher pictures and hides the list to fit, so put it back on return.
        .onChange(of: scenePhase) { old, phase in
            if old == .active { columnsInUse = columnVisibility }
            if phase == .active {
                columnVisibility = columnsInUse
                showListIfNothingIsOpen()
            }
        }
        // Rotating and unfolding can hide it too.
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { _ in
            if scenePhase == .active { showListIfNothingIsOpen() }
        }
        .onChange(of: store.selectedTorrentID) { showListIfNothingIsOpen() }
        #if DEBUG
        .task {
            if let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--review-screen=inspector-") }),
               store.selectedTorrentID == nil {
                store.inspectorTab = InspectorTab.allCases.first { arg.hasSuffix($0.rawValue.lowercased()) } ?? .overview
                store.selectedTorrentID = store.inspectorTab == .files ? 2 : 1
            }
        }
        #endif
    }
}

/// Liquid Glass bar that says what the transfers are doing and opens the speed limits.
/// Tapping the speed summary opens the Quick Bandwidth & Limits sheet (Mac GlobalOptionsPopover parity).
struct GlobalSpeedAccessoryBar: View {
    /// The system fixes the accessory's height, so there larger text is offered through the large content viewer.
    var largestTextSize = DynamicTypeSize.xxLarge

    @Environment(TransmissionStore.self) private var store
    @State private var isShowingQuickLimits = false

    private enum LimitLabel { case full, short, none }

    var body: some View {
        let downSpeed = store.totalDownloadSpeed
        let upSpeed = store.totalUploadSpeed
        let moving = downSpeed > 0 || upSpeed > 0
        let downText = downSpeed > 0 ? TRFormat.compactSpeed(downSpeed) : nil
        let upText = upSpeed > 0 ? TRFormat.compactSpeed(upSpeed) : nil
        let spoken: String = moving
            ? String(localized: "Download \(downText ?? TRFormat.compactSpeed(0)), upload \(upText ?? TRFormat.compactSpeed(0)), \(store.transferCountSummary)", comment: "Two speeds, then such as 2 active, 1 paused.")
            : store.activitySummary
        let metricText = store.statusBarMetricText
        let activitySummaryText = moving ? "" : store.activitySummary
        let activityStateText = moving ? "" : store.activityState
        let limitOn = store.settings.altSpeedEnabled

        // Beside a minimized tab bar there is much less room.
        ViewThatFits(in: .horizontal) {
            content(showsCount: true, limit: .full, moving: moving, downText: downText, upText: upText,
                    spoken: spoken, metricText: metricText, activitySummary: activitySummaryText, activityState: activityStateText, limitOn: limitOn)
            content(showsCount: false, limit: .full, moving: moving, downText: downText, upText: upText,
                    spoken: spoken, metricText: metricText, activitySummary: activitySummaryText, activityState: activityStateText, limitOn: limitOn)
            content(showsCount: false, limit: .short, moving: moving, downText: downText, upText: upText,
                    spoken: spoken, metricText: metricText, activitySummary: activitySummaryText, activityState: activityStateText, limitOn: limitOn)
            content(showsCount: false, limit: .none, moving: moving, downText: downText, upText: upText,
                    spoken: spoken, metricText: metricText, activitySummary: activitySummaryText, activityState: activityStateText, limitOn: limitOn)
        }
        .buttonStyle(.plain)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .dynamicTypeSize(...largestTextSize)
        .sheet(isPresented: $isShowingQuickLimits) {
            GlobalQuickOptionsSheet()
                .presentationDetents([.medium, .large])
                // Clear glass over the blue pieces map makes switches that are off look on.
                .presentationBackground(.thickMaterial)
        }
    }

    private func content(
        showsCount: Bool,
        limit: LimitLabel,
        moving: Bool,
        downText: String?,
        upText: String?,
        spoken: String,
        metricText: String,
        activitySummary: String,
        activityState: String,
        limitOn: Bool
    ) -> some View {
        HStack(spacing: 6) {
            Button {
                isShowingQuickLimits = true
            } label: {
                summary(
                    showsCount: showsCount,
                    moving: moving,
                    downText: downText,
                    upText: upText,
                    metricText: metricText,
                    activitySummary: activitySummary,
                    activityState: activityState
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Speed Limits")
            .accessibilityValue(spoken)
            .accessibilityShowsLargeContentViewer {
                Text(spoken)
            }

            speedLimitButton(limit, isOn: limitOn)
        }
    }

    private func summary(
        showsCount: Bool,
        moving: Bool,
        downText: String?,
        upText: String?,
        metricText: String,
        activitySummary: String,
        activityState: String
    ) -> some View {
        HStack(spacing: 10) {
            if moving {
                if let downText {
                    speed(downText, symbol: "arrow.down", color: TransmissionTheme.downloadingBlue)
                }
                if let upText {
                    speed(upText, symbol: "arrow.up", color: TransmissionTheme.seedingGreen)
                }
                if showsCount {
                    Spacer(minLength: 4)
                    Text(metricText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            } else {
                Text(showsCount ? activitySummary : activityState)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if showsCount {
                    Spacer(minLength: 4)
                    Text(metricText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    /// The Mac app's turtle. It says whether the limit is on, so nobody has to know the picture, and red stays for actions.
    private func speedLimitButton(_ label: LimitLabel, isOn: Bool) -> some View {
        Button {
            withAnimation(.snappy) { store.toggleTurtleMode() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn ? "tortoise.fill" : "tortoise")
                    .font(.subheadline.weight(.semibold))
                if label != .none {
                    Text(label == .full ? (isOn ? "Limit On" : "Limit Off") : (isOn ? "On" : "Off"))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 10)
            .frame(minWidth: 40, minHeight: 32)
            .background(isOn ? AnyShapeStyle(TransmissionTheme.turtleText) : AnyShapeStyle(.primary.opacity(0.07)), in: .capsule)
            .frame(minWidth: 44, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Speed Limit")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
        .accessibilityShowsLargeContentViewer {
            Label(isOn ? "Speed Limit On" : "Speed Limit Off", systemImage: isOn ? "tortoise.fill" : "tortoise")
        }
    }

    private func speed(_ text: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.caption2.weight(.bold))
                .foregroundStyle(color)
            Text(text)
                .font(.caption.monospacedDigit().weight(.semibold))
                .lineLimit(1)
        }
        .fixedSize()
    }
}

private struct GlobalQuickOptionsSheet: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            Form {
                Section("Global Limits") {
                    Toggle(isOn: $store.editableSettings.altSpeedEnabled) {
                        HStack(spacing: 10) {
                            Image(systemName: "tortoise.fill")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(TransmissionTheme.turtleText)
                                .frame(minWidth: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Speed Limit Mode")
                                Text("↓ \(store.settings.altSpeedDownKBps) / ↑ \(store.settings.altSpeedUpKBps) KB/s")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Toggle("Limit Download Speed", isOn: $store.editableSettings.downloadSpeedLimited)
                    if store.settings.downloadSpeedLimited {
                        SpeedField("Download", speed: $store.editableSettings.downloadSpeedLimitKBps, in: 10...500_000, step: 100)
                    }

                    Toggle("Limit Upload Speed", isOn: $store.editableSettings.uploadSpeedLimited)
                    if store.settings.uploadSpeedLimited {
                        SpeedField("Upload", speed: $store.editableSettings.uploadSpeedLimitKBps, in: 10...500_000, step: 50)
                    }
                }

                Section("Default Seeding Limits") {
                    Toggle("Stop Seeding at Ratio", isOn: $store.editableSettings.ratioLimited)
                    if store.settings.ratioLimited {
                        Stepper("Ratio: \(TRFormat.ratio(store.settings.ratioLimit))", value: $store.editableSettings.ratioLimit, in: 0.1...50.0, step: 0.25)
                    }

                    Toggle("Stop Seeding if Idle", isOn: $store.editableSettings.idleLimited)
                    if store.settings.idleLimited {
                        Stepper("\(store.settings.idleLimitMinutes) min", value: $store.editableSettings.idleLimitMinutes, in: 1...10_080, step: 5)
                    }
                }

                Section("Status Bar") {
                    Picker("Show", selection: $store.statusBarMetric) {
                        ForEach(StatusBarMetric.allCases) { metric in
                            Text(metric.title).tag(metric)
                        }
                    }
                    StatusBarMetricPreview()
                }
            }
            .navigationTitle("Speed Limits")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                        .tint(TransmissionTheme.glassTint)
                }
            }
        }
    }
}

private struct StatusBarMetricPreview: View {
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        LabeledContent(store.statusBarMetric.title, value: store.statusBarMetricText)
            .monospacedDigit()
    }
}

#if DEBUG
// TEMPORARY: screenshots for issue 59. Removed before merging.
@MainActor
enum TourHook {
    static func run(_ name: String, store: TransmissionStore) {
        switch name {
        case "qr":
            store.shownCode = QRCode(name: store.torrents[0].name, magnet: "magnet:?xt=urn:btih:\(store.torrents[0].hashString)&dn=Ubuntu&tr=https://torrent.ubuntu.com/announce")
        case "move": store.moveRequest = MoveRequest(ids: [2])
        case "move-open": store.moveRequest = MoveRequest(ids: [1])
        case "server", "server-open", "server-move", "servers":
            Task {
                if Servers.shared.list.isEmpty {
                    try? Servers.shared.save(Server(name: "Home NAS", address: Server.address(from: "localhost")!), password: "")
                    try? Servers.shared.save(Server(name: "Seedbox", address: Server.address(from: "seedbox.example.com")!), password: "")
                }
                if name == "servers" { return }
                Servers.shared.show(Servers.shared.list[0].id)
                try? await Task.sleep(for: .seconds(6))
                let shown = Servers.shared.store
                NSLog("TOUR transfers on server: %d", shown.torrents.count)
                if name == "server-open" { shown.selectedTorrentID = shown.torrents.first?.id }
                if name == "server-move" { shown.moveRequest = MoveRequest(ids: shown.torrents.prefix(1).map(\.id)) }
            }
        case "open": store.selectedTorrentID = 1
        case "feeds":
            Task {
                do { try await store.feeds.add("http://localhost:8000/feed.xml") } catch { NSLog("TOUR feed: %@", "\(error)") }
                try? await store.feeds.add("http://localhost:8000/second.xml")
                store.feeds.save(FeedList.Rule(words: "ubuntu", unwantedWords: "beta server"))
                store.feeds.save(FeedList.Rule(words: "fedora workstation"))
                store.requestedSettings = .feeds
            }
        case "player-wait", "player-problem":
            let gone = name == "player-problem"
            FilePlayer.shared.play(ArrivingFile(name: "film.mp4", size: 1_000_000, url: { nil }, ready: { _, _, _ in gone ? -1 : 0 }))
        default: break
        }
    }
}

struct TourPage: View {
    let name: String
    var body: some View {
        switch name {
        case "icon": NavigationStack { AppIconSettingsView() }
        case "addfeed": AddFeedSheet()
        case "rule": FeedRuleSheet(rule: FeedList.Rule(words: "ubuntu desktop"))
        case "serverform": ServerForm(server: Server(name: "", address: Server.address(from: "localhost")!))
        default: TourSteppers()
        }
    }
}

struct TourSteppers: View {
    @State private var n = 5
    @State private var on = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Probe") {
                    Stepper("Plain", value: $n)
                    HStack { Text("HStack hidden"); Spacer(); Stepper("x", value: $n).labelsHidden() }
                    LabeledContent("Labeled") { Stepper("x", value: $n).labelsHidden() }
                    HStack { Text("Tint clear"); Spacer(); Stepper("x", value: $n).labelsHidden().tint(.clear) }
                    Toggle("Off", isOn: $on)
                    Picker("Seg", selection: $n) { Text("5").tag(5); Text("6").tag(6) }.pickerStyle(.segmented)
                    HStack { Text("tertiary"); Spacer(); Color(.tertiarySystemFill).frame(width: 94, height: 32).clipShape(.capsule) }
                    HStack { Text("secondary"); Spacer(); Color(.secondarySystemFill).frame(width: 94, height: 32).clipShape(.capsule) }
                    HStack { Text("quaternary"); Spacer(); Color(.quaternarySystemFill).frame(width: 94, height: 32).clipShape(.capsule) }
                }
            }.navigationTitle("Steppers")
        }
    }
}

struct TourSearchTint: ViewModifier {
    static let variant = ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--search-variant=") }.map { String($0.suffix(1)) } ?? ""
    func body(content: Content) -> some View {
        switch Self.variant {
        case "B": content.background(TourSearchProbe())
        default: content
        }
    }
}

struct TourSearchProbe: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ c: Probe, context: Context) { c.apply() }
    final class Probe: UIViewController {
        override func didMove(toParent parent: UIViewController?) { super.didMove(toParent: parent); apply() }
        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); apply(); dump() }
        func apply() {
            var c: UIViewController? = self
            while let now = c {
                if now.navigationItem.searchController != nil {
                    now.navigationItem.searchBarPlacementBarButtonItem.tintColor = UIColor(TransmissionTheme.glassTint)
                }
                c = now.parent
            }
        }
        func dump() {
            var c: UIViewController? = self
            while let now = c {
                let i = now.navigationItem
                NSLog("TOUR %@ search=%@ placement=%ld right=%@ groups=%@ barTint=%@", "\(type(of: now))", "\(String(describing: i.searchController))", i.searchBarPlacement.rawValue, "\(i.rightBarButtonItems ?? [])", "\(i.trailingItemGroups.map { $0.barButtonItems.map { "\($0) \(String(describing: $0.tintColor))" } })", "\(String(describing: now.navigationController?.navigationBar.tintColor))")
                c = now.parent
            }
        }
    }
}
#endif
