import Charts
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

enum InspectorTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case files = "Files"
    case peers = "Peers"
    case trackers = "Trackers"
    case options = "Options"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .files: String(localized: "Files")
        case .peers: String(localized: "Peers")
        case .trackers: String(localized: "Trackers")
        case .options: String(localized: "Options")
        }
    }
}

private struct PreviewedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

struct TorrentInspectorView: View {
    let torrentID: Int

    @Environment(TransmissionStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openURL) private var openURL

    @State private var piecesMode: PiecesDisplayMode = .progress
    @State private var showsPiecesMap = false
    @State private var showsPeerFlagLegend = false
    @State private var copiedHash = false
    @State private var pendingRemoval: RemovalRequest? = nil
    @State private var isShowingAddTracker = false
    @State private var newTrackerURL = ""
    @State private var isShowingEditTrackers = false
    @State private var editableTrackerText = ""
    @State private var trackerProblem: String?
    @State private var pendingRename: RenameRequest? = nil
    @State private var fileFilter = ""
    @State private var collapsedFolders: Set<String> = []
    @State private var cachedShownFiles: [TorrentFileItem] = []
    @State private var cachedFileTree: [FileTreeNode] = []
    @State private var cachedFileRows: [FileTreeRow] = []
    @State private var removalTask: Task<Void, Never>? = nil
    @State private var previewedFile: PreviewedFile?
    @State private var unshownFile: PreviewedFile?
    @State private var fileForOtherApp: TorrentFileItem?
    @State private var sharedFile: PreviewedFile?
    @State private var details = TransferDetails()
    @Environment(\.scenePhase) private var scenePhase

    private var request: TransferDetails.Request {
        .init(
            transferID: torrentID, tab: store.inspectorTab, pieces: showsPiecesMap ? piecesMode : nil,
            changeCount: store.changeCount, isOnScreen: scenePhase != .background
        )
    }

    /// Reads the open section now, after every command, and then as often as it can change.
    private func readDetails() async {
        guard request.isOnScreen, request.tab != .options else { return }
        while request.isOnScreen, !Task.isCancelled {
            let new = await store.details(request)
            guard !Task.isCancelled else { return }
            if let new, new != details {
                details = new
                if let files = new.files {
                    rebuildFileCache(from: files)
                }
            }
            try? await Task.sleep(for: .seconds(item?.status.isActive == true ? (store.isServer ? 2 : 1) : 5))
        }
    }

    private func rebuildFileCache(from files: TransferDetails.Files) {
        let result = files.filtered(fileFilter)
        cachedShownFiles = result.shown
        cachedFileTree = result.tree
        cachedFileRows = result.tree.rows(collapsed: collapsedFolders)
    }

    private var item: TorrentItem? {
        store.torrents.first { $0.id == torrentID }
    }

    var body: some View {
        if let item {
            ScrollView {
                VStack(spacing: 14) {
                    // The full name wraps here, where the title bar would cut it off.
                    Text(item.name)
                        .font((horizontalSizeClass == .regular ? Font.title3 : .title2).weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, 16)

                    inspectorTabPicker
                        .padding(.horizontal, 16)

                    Group {
                        switch store.inspectorTab {
                        case .overview:
                            overviewSection(item)
                        case .files:
                            filesSection(item)
                        case .peers:
                            peersSection(item)
                        case .trackers:
                            trackersSection(item)
                        case .options:
                            InspectorOptionsSection(item: item)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(item.name)
            .toolbar(removing: .title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // Beside the list, the transfer's card has this button too, so it moves into the menu.
                    if horizontalSizeClass != .regular {
                        playPauseButton(item)
                            .tint(TransmissionTheme.glassTint)
                    }

                    Menu {
                        TransferMenu(
                            state: store.menuState(for: item),
                            rename: { pendingRename = RenameRequest($0) },
                            remove: { target in
                                if store.shouldPromptBeforeRemoving([target]) {
                                    removalTask?.cancel()
                                    removalTask = Task {
                                        let req = await store.removalRequest(for: [target])
                                        guard !Task.isCancelled else { return }
                                        pendingRemoval = req
                                    }
                                } else {
                                    withAnimation(.snappy) { store.removeTorrent(target.id, deleteLocalData: false) }
                                }
                            },
                            removeWithPrompt: { target in
                                removalTask?.cancel()
                                removalTask = Task {
                                    let req = await store.removalRequest(for: [target])
                                    guard !Task.isCancelled else { return }
                                    pendingRemoval = req
                                }
                            },
                            quickLook: { target in
                                Task { await previewTransfer(target) }
                            }
                        )
                        .equatable()
                    } label: {
                        Label("More Actions", systemImage: "ellipsis")
                    }
                    .tint(TransmissionTheme.glassTint)
                    .removalQuestion($pendingRemoval)
                }
            }
            .alert("Add Tracker", isPresented: $isShowingAddTracker) {
                TextField("https://tracker.example.com/announce", text: $newTrackerURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Add") {
                    Task {
                        if await store.addTracker(newTrackerURL, for: item.id) {
                            newTrackerURL = ""
                        } else if store.activeAlertMessage == nil {
                            // The address stays for the next try.
                            store.activeAlertMessage = String(localized: "That tracker was not added. Its address must start with http, https or udp.")
                        }
                    }
                }
                Button("Cancel", role: .cancel) { newTrackerURL = "" }
            } message: {
                Text("Paste the tracker's full address. A tracker helps Transmission find people who share this.")
            }
            .sheet(isPresented: $isShowingEditTrackers) {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("One tracker URL per line. Separate tiers with a blank line.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
                        if let trackerProblem {
                            Text(trackerProblem)
                                .font(.caption)
                                .foregroundStyle(TransmissionTheme.errorText)
                                .padding(.horizontal)
                        }
                        TextEditor(text: $editableTrackerText)
                            .font(.system(.callout, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(8)
                    }
                    .navigationTitle("Edit Trackers")
                    .sheetTitleBar()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel", systemImage: "xmark", role: .cancel) { isShowingEditTrackers = false }
                                .tint(TransmissionTheme.glassTint)
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save", systemImage: "checkmark", role: .confirm) {
                                Task {
                                    if await store.setTrackerList(editableTrackerText, for: item.id) {
                                        isShowingEditTrackers = false
                                    } else {
                                        // The message can't show above this sheet.
                                        trackerProblem = store.activeAlertMessage
                                            ?? String(localized: "The trackers were not changed. Every address must be complete and start with http, https or udp.")
                                        store.activeAlertMessage = nil
                                    }
                                }
                            }
                            .tint(TransmissionTheme.glassTint)
                        }
                    }
                }
            }
            .task(id: request) { await readDetails() }
            .onChange(of: fileFilter) {
                if let files = details.files { rebuildFileCache(from: files) }
            }
            .onChange(of: collapsedFolders) {
                cachedFileRows = cachedFileTree.rows(collapsed: collapsedFolders)
            }
            .onDisappear {
                removalTask?.cancel()
                removalTask = nil
                pendingRemoval = nil
            }
            .modifier(RenameAlert(request: $pendingRename))
            .fullScreenCover(item: $previewedFile, onDismiss: FilePreview.removeTextCopies) { file in
                FilePreview(url: file.url).ignoresSafeArea()
            }
            .alert("iOS Can't Show This File", item: $unshownFile) { file in
                Button("Share…") { sharedFile = file }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Share it to open it in another app.")
            }
            .alert("iOS Can't Play This File", item: $fileForOtherApp) { file in
                ForEach(OtherPlayer.installed) { player in
                    Button("Play in \(player.rawValue)") { play(file, of: item, in: player) }
                }
                if file.isFinished {
                    Button("Share…") { sharedFile = url(of: file, in: item).map(PreviewedFile.init) }
                }
                Button(OtherPlayer.installed.isEmpty && !file.isFinished ? "OK" : "Cancel", role: .cancel) {}
            } message: { _ in
                Text(OtherPlayer.installed.isEmpty
                    ? "VLC and Infuse, both in the App Store, can play it, even while it downloads."
                    : "Another app can play it from Transmission, even while it downloads. If iOS ends Transmission's time in the background, open Transmission again.")
            }
            .sheet(item: $sharedFile) { ShareFileView(url: $0.url).ignoresSafeArea() }
        } else {
            ContentUnavailableView("Transfer Removed", systemImage: "tray")
        }
    }

    private func playPauseButton(_ item: TorrentItem) -> some View {
        Button {
            withAnimation(.snappy) {
                store.togglePlayPause(item)
            }
        } label: {
            Label(item.status.isActive ? "Pause" : "Resume", systemImage: item.status.isActive ? "pause.fill" : "play.fill")
        }
    }

    // MARK: - Progress

    private func progressCard(_ item: TorrentItem) -> some View {
        let isUploading = item.isComplete

        return VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    percentText(item)
                    stateText(item)
                    Spacer(minLength: 8)
                    mainSpeed(item)
                }
                .lineLimit(1)

                VStack(alignment: .leading, spacing: 4) {
                    percentText(item)
                    stateText(item)
                    mainSpeed(item)
                }
            }

            TransmissionProgressBar(progress: item.displayProgress, color: item.barColor)

            if item.hasFileError {
                Text(item.statusLine)
                    .font(.subheadline)
                    .foregroundStyle(TransmissionTheme.errorText)
            } else {
                searchNote(item)
            }

            LazyVGrid(columns: metricColumns, alignment: .leading, spacing: 10) {
                if isUploading {
                    metric("Size", TRFormat.bytes(item.sizeWhenDone))
                    metric("Uploaded", TRFormat.bytes(item.uploadedEver))
                } else if !item.hasMetadata {
                    metric("Size", String(localized: "Not known yet"))
                    metric("Upload", TRFormat.compactSpeed(item.uploadSpeed))
                } else {
                    metric("Downloaded", String(localized: "\(TRFormat.bytes(item.sizeWhenDone - min(item.leftUntilDone, item.sizeWhenDone))) of \(TRFormat.bytes(item.sizeWhenDone))"))
                    metric("Upload", TRFormat.compactSpeed(item.uploadSpeed))
                }
                metric("Peers", item.peersSummary)
                metric("Ratio", TRFormat.ratio(item.uploadRatio))
            }

            locationRow(item)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// Says why nothing is arriving and what to try.
    @ViewBuilder
    private func searchNote(_ item: TorrentItem) -> some View {
        let advice: LocalizedStringKey? = switch item.phase {
        case .offline: "The download goes on when this device is online again."
        case .trackersUnreachable:
            item.isPrivate
                ? "Trackers tell Transmission who has the files. It keeps asking them, and a private torrent finds peers in no other way."
                : "Trackers tell Transmission who has the files. It keeps asking them, and also looks for peers in other ways."
        case .tryingPeers: "Transmission knows of other people, but none of them has answered yet."
        case .noPeersFound where store.isServer:
            "You can ask the tracker again, add another tracker, or find a link that more people share."
        case .noPeersFound:
            """
            Transmission keeps looking while it is open. You can also ask the tracker again, add another tracker, \
            or find a link that more people share.
            """
        case .nothingArriving:
            "The connected peers have nothing to send right now. This often changes after a few minutes."
        case .finishing:
            "The last pieces often take longest, because each one is asked of one person at a time."
        case .seeding where item.peersGettingFromUs == 0:
            store.isServer ? "People who already have everything don't ask for more." : "Others can download from you while Transmission is open. People who already have everything don't ask for more."
        case .findingPeers: "This can take a few minutes."
        case .gettingDetails: "The name, size and files arrive from other people who have this link."
        default: nil
        }
        if advice != nil || item.trackerMessage != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let advice {
                    Text(advice)
                        .foregroundStyle(.secondary)
                }
                if let message = item.trackerMessage {
                    Text("The tracker reported: \(message)")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    private func percentText(_ item: TorrentItem) -> some View {
        Text(TRFormat.percent(item.displayProgress))
            .font(.largeTitle.monospacedDigit().weight(.bold))
    }

    private func stateText(_ item: TorrentItem) -> some View {
        Text(item.phase == .downloading && item.eta > 0 ? String(localized: "\(TRFormat.eta(item.eta)) left") : item.phase.label)
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func mainSpeed(_ item: TorrentItem) -> some View {
        // A bare zero says nothing that the state beside it does not.
        if item.downloadSpeed > 0 || item.uploadSpeed > 0 {
            let speed = item.isComplete ? item.uploadSpeed : item.downloadSpeed
            Label(TRFormat.compactSpeed(speed), systemImage: item.isComplete ? "arrow.up" : "arrow.down")
                .labelStyle(CompactSpeedLabelStyle())
                .font(.headline.monospacedDigit())
                .foregroundStyle(item.isComplete ? TransmissionTheme.seedingText : TransmissionTheme.downloadingText)
                .accessibilityLabel(item.isComplete
                    ? "Upload speed \(TRFormat.compactSpeed(speed))"
                    : "Download speed \(TRFormat.compactSpeed(speed))")
        }
    }

    /// Where the files are, and the way there.
    private func locationRow(_ item: TorrentItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            if store.isServer {
                Label(item.currentDir, systemImage: "folder")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityLabel("Folder on the server: \(item.currentDir)")
            } else {
                Button {
                    if let url = store.filesAppURL(for: item) { openURL(url) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "folder")
                            .foregroundStyle(TransmissionTheme.actionTint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.shownFolder(item.currentDir))
                                .font(.subheadline.weight(.semibold))
                                .multilineTextAlignment(.leading)
                            Text("Show in Files")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.forward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!item.hasMetadata)

                if item.isComplete {
                    Button("Copy to Another Folder…", systemImage: "folder.badge.plus") { store.saveToFiles(item) }
                        .glassButton()
                }
            }
        }
    }

    private var metricColumns: [GridItem] {
        [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 220 : 130), spacing: 8, alignment: .topLeading)]
    }

    private func metric(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.monospacedDigit().weight(.semibold))
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var inspectorTabPicker: some View {
        @Bindable var store = store

        // The control gives way to a menu when its words would be cut off.
        if dynamicTypeSize.isAccessibilitySize {
            tabPicker.pickerStyle(.menu)
                .glassButton()
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ViewThatFits(in: .horizontal) {
                SegmentedChoice(
                    label: String(localized: "Section"),
                    options: InspectorTab.allCases,
                    title: \.title,
                    selection: $store.inspectorTab
                )
                tabPicker.pickerStyle(.menu)
                    .glassButton()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var tabPicker: some View {
        @Bindable var store = store
        return Picker("Section", selection: $store.inspectorTab) {
            ForEach(InspectorTab.allCases) { tab in
                Text(tab.title).tag(tab)
            }
        }
    }

    private func filesSummary(_ item: TorrentItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                store.inspectorTab = .files
            } label: {
                HStack {
                    Text("Files")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(item.fileCount) files")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.forward")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All Files")

            ForEach(details.firstFiles ?? []) { file in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(file.displayName)
                            .font(.callout)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(TRFormat.bytes(file.length))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    TransmissionProgressBar(
                        progress: file.progress,
                        color: file.progress >= 1 ? TransmissionTheme.seedingGreen : TransmissionTheme.downloadingBlue,
                        isCompact: true
                    )
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(TRFormat.percent(file.progress))
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func piecesCard(_ item: TorrentItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { showsPiecesMap.toggle() }
            } label: {
                VStack(spacing: 10) {
                    HStack {
                        Text("Pieces")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(item.pieceCount.formatted())
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(showsPiecesMap ? 180 : 0))
                    }
                    if !showsPiecesMap {
                        MiniPiecesBarView(
                            completeness: details.completeness,
                            tintColor: item.barColor
                        )
                        .frame(height: 16)
                    }
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pieces Map")
            .accessibilityValue(showsPiecesMap ? "Shown" : "Hidden")

            if showsPiecesMap {
                PiecesMapView(
                    torrentID: item.id,
                    pieceCount: Int(item.pieceCount),
                    completeness: details.completeness,
                    availability: details.availability,
                    mode: $piecesMode
                )
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 1. Overview Tab

    private func overviewSection(_ item: TorrentItem) -> some View {
        VStack(spacing: 14) {
            progressCard(item)

            if item.hasMetadata {
                filesSummary(item)
                piecesCard(item)
            }

            TransferSpeedChartCard(torrentID: item.id)

            infoCard(title: "Progress & Integrity") {
                InfoRow("State", item.status.label)
                Divider()
                InfoRow("Have", String(localized: "\(TRFormat.bytes(item.haveValid)) verified"))
                Divider()
                InfoRow("Remaining", TRFormat.bytes(item.leftUntilDone))
                Divider()
                InfoRow("Downloaded", TRFormat.bytes(item.downloadedEver))
                Divider()
                InfoRow("Uploaded", TRFormat.bytes(item.uploadedEver))
                Divider()
                InfoRow("Failed Hash", TRFormat.bytes(item.corruptEver))
            }

            infoCard(title: "Dates & Duration") {
                InfoRow("Added", item.addedDate?.formatted(date: .abbreviated, time: .shortened) ?? "-")
                Divider()
                InfoRow("Completed", item.doneDate?.formatted(date: .abbreviated, time: .shortened) ?? "-")
                Divider()
                InfoRow("Last Activity", item.activityDate?.formatted(date: .abbreviated, time: .shortened) ?? "-")
                Divider()
                InfoRow("Downloading Time", TRFormat.duration(item.secondsDownloading))
                Divider()
                InfoRow("Seeding Time", TRFormat.duration(item.secondsSeeding))
            }

            infoCard(title: "Torrent Info") {
                InfoRow("Pieces", item.hasMetadata ? "\(item.pieceCount.formatted()) × \(TRFormat.pieceSize(item.pieceSize))" : String(localized: "Pending metadata"))
                Divider()
                InfoRow("Total Size", TRFormat.bytes(item.totalSize))
                Divider()
                InfoRow("Selected Size", TRFormat.bytes(item.sizeWhenDone))
                Divider()
                InfoRow("Privacy", item.isPrivate ? String(localized: "Private (DHT/PEX disabled)") : String(localized: "Public torrent"))
                if !item.creator.isEmpty {
                    Divider()
                    InfoRow("Creator", item.creator)
                }
                if let created = item.dateCreated {
                    Divider()
                    InfoRow("Created On", created.formatted(date: .abbreviated, time: .shortened))
                }
                if !item.source.isEmpty {
                    Divider()
                    InfoRow("Source", item.source)
                }
            }

            infoCard(title: "Info Hash") {
                HStack(spacing: 10) {
                    Text(verbatim: item.hashString)
                        .font(.system(.caption2, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    Button {
                        UIPasteboard.general.string = item.hashString
                        withAnimation(.snappy) { copiedHash = true }
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            withAnimation(.snappy) { copiedHash = false }
                        }
                    } label: {
                        Image(systemName: copiedHash ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.semibold))
                    }
                    .glassButton()
                    .accessibilityLabel("Copy Info Hash")
                }
            }

            if !item.comment.isEmpty {
                infoCard(title: "Comment") {
                    Text(item.comment)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            GlassEffectContainer(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { dataButtons(item).lineLimit(1) }
                    VStack(spacing: 10) { dataButtons(item) }
                }
                .glassButton()
            }
        }
    }

    @ViewBuilder
    private func dataButtons(_ item: TorrentItem) -> some View {
        Button { Task { await store.copyMagnetLink(of: item.id) } } label: {
            Label("Copy Magnet Link", systemImage: "link")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
        }
        Button { store.verifyTorrent(item.id) } label: {
            Label("Verify Local Data", systemImage: "checkmark.shield")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: - 2. Files Tab (Hierarchical Tree + QuickLook + Priorities)

    private func filesTotal(_ size: UInt64, count: Int) -> some View {
        Text(verbatim: "\(String(localized: "\(count) files")) · \(TRFormat.bytes(size))")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func checkButtons(_ item: TorrentItem, files: [TorrentFileItem], areAll: Bool) -> some View {
        Group {
            Button(areAll ? "Check All" : "Check Shown") {
                store.setFilesWanted(files.map(\.id), wanted: true, for: item.id)
            }
            .disabled(files.allSatisfy(\.isChecked))
            Button(areAll ? "Uncheck All" : "Uncheck Shown") {
                store.setFilesWanted(files.map(\.id), wanted: false, for: item.id)
            }
            .disabled((areAll && files.count == 1) || files.allSatisfy { $0.isFinished || !$0.wanted })
        }
        .font(.caption.weight(.semibold))
    }

    @ViewBuilder
    private func filesSection(_ item: TorrentItem) -> some View {
        if let files = details.files { filesList(item, files) }
    }

    private func filesList(_ item: TorrentItem, _ details: TransferDetails.Files) -> some View {
        let files = details.all
        let shown = cachedShownFiles
        let rows = cachedFileRows
        let size = shown.count == files.count ? item.totalSize : shown.reduce(0) { $0 + $1.length }

        return VStack(spacing: 12) {
            if files.isEmpty {
                ContentUnavailableView(
                    item.hasMetadata ? "No Files" : "Getting Details",
                    systemImage: "doc.questionmark",
                    description: Text(item.hasMetadata ? "This torrent has no files." : "The files appear here as soon as someone sends the details of this link.")
                )
            } else {
                if files.count > FileFilterField.fewFiles {
                    FileFilterField(text: $fileFilter)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        filesTotal(size, count: shown.count)
                        Spacer()
                        checkButtons(item, files: shown, areAll: shown.count == files.count)
                    }
                    .lineLimit(1)
                    VStack(alignment: .leading, spacing: 10) {
                        filesTotal(size, count: shown.count)
                        checkButtons(item, files: shown, areAll: shown.count == files.count)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 4)

                LazyVStack(spacing: 8) {
                    ForEach(rows) { row in
                        FileNodeRow(
                            torrentID: item.id,
                            node: row.node,
                            isOnlyFile: files.count == 1,
                            depth: row.depth,
                            isExpanded: !collapsedFolders.contains(row.id),
                            onToggle: { collapsedFolders.formSymmetricDifference([row.id]) },
                            onPreview: { fileIndex in
                                Task { await preview(fileIndex, of: item, files: files) }
                            },
                            onShare: { fileIndex in
                                if let file = files.first(where: { $0.id == fileIndex }), let url = url(of: file, in: item) {
                                    sharedFile = PreviewedFile(url: url)
                                }
                            },
                            onCheckOnly: { indexes in
                                let others = Set(files.map(\.id)).subtracting(indexes)
                                store.setFilesWanted(Array(others), wanted: false, for: item.id)
                                store.setFilesWanted(indexes, wanted: true, for: item.id)
                            },
                            onRename: { path, isFolder in
                                pendingRename = RenameRequest(transferID: item.id, path: path, isFolder: isFolder)
                            }
                        )
                    }
                }
            }
        }
    }

    /// Where a file is now, or `nil` after saying why it is nowhere.
    private func url(of file: TorrentFileItem, in item: TorrentItem) -> URL? {
        if let url = store.fileURL(for: item.id, fileIndex: file.id) { return url }
        store.activeAlertMessage = file.progress >= 1
            ? String(localized: "\"\(file.displayName)\" was renamed, moved or deleted outside Transmission.")
            : String(localized: "Nothing of this file has arrived yet.")
        return nil
    }

    private func play(_ file: TorrentFileItem, of item: TorrentItem, in player: OtherPlayer) {
        guard let arriving = store.fileToPlay(file, of: item) else { return }
        Task {
            if await !FileServer.shared.open(arriving, in: player) {
                store.activeAlertMessage = String(localized: "\(player.rawValue) could not open this file.")
            }
        }
    }

    private func preview(_ index: Int, of item: TorrentItem, files: [TorrentFileItem]) async {
        guard !store.isServer, let file = files.first(where: { $0.id == index }) else { return }
        switch ArrivingFile.playback(ofFileNamed: file.name) {
        case .here where !file.isFinished:
            if let arriving = store.fileToPlay(file, of: item) { return FilePlayer.shared.play(arriving) }
        case .elsewhere:
            fileForOtherApp = file
            return
        default: break
        }
        guard let url = url(of: file, in: item) else { return }
        if QLPreviewController.canPreview(url as NSURL) {
            previewedFile = PreviewedFile(url: url)
        } else if file.progress < 1 {
            store.activeAlertMessage = String(localized: "This file can be opened when it has finished downloading.")
        } else if let text = await FilePreview.textCopy(of: url) {
            previewedFile = PreviewedFile(url: text)
        } else {
            unshownFile = PreviewedFile(url: url)
        }
    }

    private func previewTransfer(_ item: TorrentItem) async {
        guard let url = store.quickLookURL(for: item) else {
            store.activeAlertMessage = String(localized: "Nothing of this transfer is ready to preview yet.")
            return
        }
        if QLPreviewController.canPreview(url as NSURL) {
            previewedFile = PreviewedFile(url: url)
        } else if let text = await FilePreview.textCopy(of: url) {
            previewedFile = PreviewedFile(url: text)
        } else {
            unshownFile = PreviewedFile(url: url)
        }
    }

    // MARK: - 3. Peers Tab

    private func sortedPeers(_ peers: [TorrentPeerItem]) -> [TorrentPeerItem] {
        peers.sorted { lhs, rhs in
            let asc = store.peerSortAscending
            func cmp<T: Comparable>(_ a: T, _ b: T) -> Bool {
                if a == b { return lhs.address.localizedStandardCompare(rhs.address) == .orderedAscending }
                return asc ? a < b : a > b
            }
            func cmpStr(_ a: String, _ b: String) -> Bool {
                let order = a.localizedStandardCompare(b)
                if order == .orderedSame { return lhs.address.localizedStandardCompare(rhs.address) == .orderedAscending }
                return asc ? order == .orderedAscending : order == .orderedDescending
            }
            switch store.peerSortOption {
            case .downloadSpeed: return cmp(lhs.rateToClient, rhs.rateToClient)
            case .uploadSpeed: return cmp(lhs.rateToPeer, rhs.rateToPeer)
            case .progress: return cmp(lhs.progress, rhs.progress)
            case .address: return cmpStr(lhs.address, rhs.address)
            case .client: return cmpStr(lhs.clientName, rhs.clientName)
            case .flags: return cmpStr(lhs.flagString, rhs.flagString)
            }
        }
    }

    private func peersSection(_ item: TorrentItem) -> some View {
        let webSeeds = details.webSeeds

        return VStack(spacing: 14) {
            infoCard(title: "Peer Discovery Sources") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 220 : 90), spacing: 8)], spacing: 8) {
                    peerSourceChip("Tracker", count: item.peersFromTracker)
                    peerSourceChip("PEX", count: item.peersFromPEX)
                    peerSourceChip("DHT", count: item.peersFromDHT)
                    peerSourceChip("Incoming", count: item.peersFromIncoming)
                    peerSourceChip("Cache", count: item.peersFromResume)
                }
            }

            if !webSeeds.isEmpty {
                infoCard(title: "Web Seeds (\(webSeeds.count))") {
                    ForEach(webSeeds) { ws in
                        HStack {
                            Text(ws.url)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            if ws.downloadBytesPerSec > 0 {
                                Text(TRFormat.compactSpeed(ws.downloadBytesPerSec))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(TransmissionTheme.downloadingText)
                            }
                        }
                    }
                }
            }

            if let rawPeers = details.peers {
                let peers = sortedPeers(rawPeers)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text("Connected Peers (\(peers.count))")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button {
                            withAnimation(.snappy) { showsPeerFlagLegend.toggle() }
                        } label: {
                            Image(systemName: showsPeerFlagLegend ? "info.circle.fill" : "info.circle")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Peer Flags Legend")

                        Menu {
                            ForEach(PeerSortOption.allCases) { option in
                                MenuChoice(
                                    option.title,
                                    subtitle: store.peerSortOption == option
                                        ? (store.peerSortAscending ? String(localized: "Ascending") : String(localized: "Descending"))
                                        : nil,
                                    isSelected: store.peerSortOption == option
                                ) {
                                    if store.peerSortOption == option {
                                        store.peerSortAscending.toggle()
                                    } else {
                                        store.peerSortOption = option
                                        store.peerSortAscending = [.address, .client, .flags].contains(option)
                                    }
                                }
                            }
                        } label: {
                            Label(store.peerSortOption.title, systemImage: "arrow.up.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if showsPeerFlagLegend {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(PeerFlagDescription.all) { flag in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(flag.code)
                                        .font(.system(.caption2, design: .monospaced).weight(.bold))
                                        .frame(width: 18, alignment: .leading)
                                    Text(flag.meaning)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if peers.isEmpty {
                        Text("No connected peers right now.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(peers) { peer in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Text(verbatim: "\(peer.address):\(peer.port)")
                                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                                        if peer.isEncrypted {
                                            Image(systemName: "lock.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        if peer.isUTP {
                                            Text("µTP")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.primary.opacity(0.08), in: Capsule())
                                        }
                                        Spacer()
                                        Text(TRFormat.percent(peer.progress))
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                    }

                                    HStack {
                                        Text(peer.clientName)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        if !peer.flagString.isEmpty {
                                            Text(peer.flagString)
                                                .font(.system(.caption2, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if peer.rateToClient > 0 {
                                            Text(verbatim: "↓ \(TRFormat.compactSpeed(peer.rateToClient))")
                                                .font(.caption2.monospacedDigit().weight(.semibold))
                                                .foregroundStyle(TransmissionTheme.downloadingText)
                                        }
                                        if peer.rateToPeer > 0 {
                                            Text(verbatim: "↑ \(TRFormat.compactSpeed(peer.rateToPeer))")
                                                .font(.caption2.monospacedDigit().weight(.semibold))
                                                .foregroundStyle(TransmissionTheme.seedingText)
                                        }
                                    }

                                    TransmissionProgressBar(
                                        progress: peer.progress,
                                        color: peer.isSeed ? TransmissionTheme.seedingGreen : TransmissionTheme.downloadingBlue,
                                        isCompact: true
                                    )
                                }
                                .padding(.vertical, 6)
                                if peer.id != peers.last?.id {
                                    Divider()
                                }
                            }
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private func peerSourceChip(_ title: LocalizedStringKey, count: Int) -> some View {
        VStack(spacing: 2) {
            Text(count, format: .number)
                .font(.headline.monospacedDigit())
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 4. Trackers Tab

    private func trackersSection(_ item: TorrentItem) -> some View {
        let grouped = Dictionary(grouping: details.trackers ?? [], by: \.tier)
        let sortedTiers = grouped.keys.sorted()

        return VStack(spacing: 12) {
            GlassEffectContainer(spacing: 8) {
                let buttonLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 8))
                buttonLayout {
                    Button {
                        isShowingAddTracker = true
                    } label: {
                        Label("Add", systemImage: "plus")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .glassButton()
                    .disabled(!store.canEditTrackers)

                    Button {
                        Task {
                            guard let list = await store.trackerListString(for: item.id) else { return }
                            editableTrackerText = list
                            trackerProblem = nil
                            isShowingEditTrackers = true
                        }
                    } label: {
                        Label("Edit", systemImage: "pencil")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .glassButton()
                    .disabled(!store.canEditTrackers)

                    Button {
                        store.reannounceTorrent(item.id)
                    } label: {
                        Label("Update", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .glassButton()
                    .disabled(!item.canManualAnnounce)
                }
            }

            if details.trackers?.isEmpty == true {
                ContentUnavailableView("No Trackers", systemImage: "antenna.radiowaves.left.and.right.slash")
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(sortedTiers, id: \.self) { tier in
                        infoCard(title: "Tier \(tier + 1)") {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(grouped[tier] ?? []) { tracker in
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text(tracker.announceURL)
                                                .font(.subheadline.weight(.semibold))
                                                .lineLimit(3)
                                            Spacer()
                                            if tracker.isBackup {
                                                Text("Backup")
                                                    .font(.caption2)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.primary.opacity(0.08), in: Capsule())
                                            }
                                        }

                                        Text(tracker.statusText)
                                            .font(.caption)
                                            .foregroundStyle(tracker.hasAnnounced && !tracker.lastAnnounceSucceeded ? TransmissionTheme.errorText : .secondary)

                                        HStack(spacing: 14) {
                                            if tracker.seederCount >= 0 {
                                                Text("Seeders: \(tracker.seederCount)")
                                            }
                                            if tracker.leecherCount >= 0 {
                                                Text("Leechers: \(tracker.leecherCount)")
                                            }
                                            if tracker.downloadCount >= 0 {
                                                Text("Downloads: \(tracker.downloadCount)")
                                            }
                                        }
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)

                                        if let next = tracker.nextAnnounceTime, next > .now {
                                            Text("Next announce \(next, style: .relative)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 6)
                                    if tracker.id != grouped[tier]?.last?.id {
                                        Divider()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func infoCard<Content: View>(title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct TransferSpeedChartCard: View {
    let torrentID: Int
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        let samples = store.torrentSpeedHistory[torrentID] ?? []
        VStack(alignment: .leading, spacing: 10) {
            SpeedChartHeader(title: "Transfer Speed")

            if samples.count >= 2 {
                SpeedChart(samples: samples)
                    .equatable()
                    .frame(height: 150)
            } else {
                Text("The graph starts when data moves.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - File Row

private struct FileNodeRow: View {
    let torrentID: Int
    let node: FileTreeNode
    let isOnlyFile: Bool
    let depth: Int
    let isExpanded: Bool
    let onToggle: () -> Void
    let onPreview: (Int) -> Void
    let onShare: (Int) -> Void
    let onCheckOnly: ([Int]) -> Void
    let onRename: (String, Bool) -> Void

    @Environment(TransmissionStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption2) private var arrowWidth = 10.0
    @ScaledMetric(relativeTo: .body) private var iconWidth = 22.0

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // Beside the controls, the largest text has no room for a whole word.
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        controls
                        Spacer(minLength: 4)
                        FileMenu(commands: commands).equatable()
                    }
                    details
                }
            } else {
                HStack(spacing: 10) {
                    controls
                    details
                    Spacer(minLength: 4)
                    FileMenu(commands: commands).equatable()
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 14))
        .contextMenu { commands.equatable() }
    }

    /// As on the Mac, there is nothing to choose for a finished file or the only one.
    private var canChoose: Bool { !isOnlyFile && !node.isFinished }

    @ViewBuilder
    private var controls: some View {
        if depth > 0 {
            Spacer().frame(width: CGFloat(depth) * 14)
        }

        Button {
            let targetWanted = !node.allWanted
            store.setFilesWanted(node.fileIndexes, wanted: targetWanted, for: torrentID)
        } label: {
            Image(systemName: checkSymbol)
                .font(.title3)
                .foregroundStyle(node.noneWanted || !canChoose ? Color.secondary : TransmissionTheme.actionTint)
                .contentShape(Rectangle().inset(by: -10))
        }
        .buttonStyle(.plain)
        .disabled(!canChoose)
        .accessibilityLabel("Download \(node.name)")
        .accessibilityValue(node.allWanted ? "On" : (node.noneWanted ? "Off" : "Some files"))

        if node.isFolder {
            Button {
                withAnimation(.snappy, onToggle)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.forward")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: arrowWidth)
                    Image(systemName: isExpanded ? "folder.fill" : "folder")
                        .foregroundStyle(.blue)
                }
                .contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Collapse \(node.name)" : "Expand \(node.name)")
        } else {
            Image(systemName: Self.symbol(for: node.name))
                .foregroundStyle(.secondary)
                .frame(width: iconWidth)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(node.name)
                .font(.subheadline.weight(node.isFolder ? .semibold : .regular))
                .lineLimit(2)
                .truncationMode(.middle)
            HStack(spacing: 8) {
                Text(TRFormat.bytes(node.totalSize))
                Text(verbatim: "•")
                Text(TRFormat.percent(node.progress))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            TransmissionProgressBar(
                progress: node.progress,
                color: node.progress >= 1.0 ? TransmissionTheme.seedingGreen : TransmissionTheme.downloadingBlue,
                isCompact: true
            )
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let index = node.fileIndex {
                onPreview(index)
            } else {
                withAnimation(.snappy, onToggle)
            }
        }
        .accessibilityElement(children: .combine)
        // A file on a server can't be opened here.
        .accessibilityAddTraits(node.isFolder || !store.isServer ? .isButton : [])
    }

    private var commands: FileCommands {
        FileCommands(
            name: node.name,
            path: node.fullPath,
            fileIndexes: node.fileIndexes,
            isFolder: node.isFolder,
            canChoose: canChoose,
            priority: node.priority,
            isFinished: node.progress >= 1,
            isOnServer: store.isServer,
            preview: node.fileIndex.map { index in { onPreview(index) } },
            prioritizePreview: { if let index = node.fileIndex { store.prioritizePreview(ofFile: index, for: torrentID) } },
            share: { if let index = node.fileIndex { onShare(index) } },
            showInFiles: {
                if let url = store.filesAppURL(forFile: node.fileIndexes.first, inTorrent: torrentID) { openURL(url) }
            },
            checkOnly: { onCheckOnly(node.fileIndexes) },
            rename: { onRename(node.fullPath, node.isFolder) },
            setPriority: { store.setFilesPriority(node.fileIndexes, priority: $0, for: torrentID) }
        )
    }

    /// The Mac app shows the Finder's icon for each type.
    private static func symbol(for name: String) -> String {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return "doc.fill" }
        // iOS doesn't know that an .mkv is a film.
        if type.isDynamic, ArrivingFile.playback(ofFileNamed: name) != nil { return "film.fill" }
        let symbols: [(UTType, String)] = [
            (.movie, "film.fill"), (.audio, "music.note"), (.image, "photo.fill"), (.pdf, "doc.richtext.fill"),
            (.diskImage, "opticaldisc.fill"), (.archive, "doc.zipper"), (.epub, "book.fill"), (.text, "doc.text.fill"),
        ]
        return symbols.first { type.conforms(to: $0.0) }?.1 ?? "doc.fill"
    }

    private var checkSymbol: String {
        if node.allWanted { return "checkmark.circle.fill" }
        if node.noneWanted { return "circle" }
        return "minus.circle.fill"
    }
}

/// The same commands for the button and for touching and holding the file.
private struct FileMenu: View, Equatable {
    let commands: FileCommands

    var body: some View {
        Menu {
            commands
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(.secondary)
                .frame(minWidth: 32, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Options for \(commands.name)")
    }
}

/// A view of its own, so a file's progress doesn't build an open menu again.
private struct FileCommands: View, Equatable {
    let name: String
    /// Changes when a folder above the file is renamed, and the commands need the new one.
    let path: String
    let fileIndexes: [Int]
    let isFolder: Bool
    let canChoose: Bool
    let priority: TorrentPriorityLevel?
    let isFinished: Bool
    let isOnServer: Bool
    /// `nil` for a folder.
    let preview: (() -> Void)?
    let prioritizePreview: () -> Void
    let share: () -> Void
    let showInFiles: () -> Void
    let checkOnly: () -> Void
    let rename: () -> Void
    let setPriority: (TorrentPriorityLevel) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.path == rhs.path
            && lhs.fileIndexes == rhs.fileIndexes
            && lhs.isFolder == rhs.isFolder
            && lhs.canChoose == rhs.canChoose
            && lhs.priority == rhs.priority
            && lhs.isFinished == rhs.isFinished
            && lhs.isOnServer == rhs.isOnServer
    }

    var body: some View {
        if let preview, !isOnServer {
            if !isFinished && ArrivingFile.playback(ofFileNamed: name) != nil {
                Button("Play", systemImage: "play.fill", action: preview)
            } else {
                Button("Quick Look", systemImage: "eye", action: preview)
            }
            if !isFinished {
                Button("Prioritize Preview", systemImage: "play.rectangle", action: prioritizePreview)
            }
            Button("Share…", systemImage: "square.and.arrow.up", action: share)
                .disabled(!isFinished)
        }
        Divider()
        Button("Only Check This", systemImage: "checkmark.circle", action: checkOnly)
            .disabled(!canChoose)
        Menu("Priority", systemImage: "arrow.up.arrow.down") {
            ForEach(TorrentPriorityLevel.allCases) { level in
                // iOS ignores this on the submenu itself.
                MenuChoice(level.label, isSelected: priority == level) { setPriority(level) }
                    .disabled(!canChoose)
            }
        }
        Divider()
        if !isOnServer { Button("Show in Files", systemImage: "folder", action: showInFiles) }
        Button("Rename File…", systemImage: "pencil", action: rename)
    }
}

// MARK: - 5. Per-Torrent Options Section (Mac InfoOptionsViewController parity)

private struct InspectorOptionsSection: View {
    let item: TorrentItem
    @Environment(TransmissionStore.self) private var store

    /// What the engine has now. A change made elsewhere, such as through Remote Access, replaces what is shown.
    private struct Options: Equatable {
        var usesDownloadLimit: Bool
        var downloadLimitKBps: Int
        var usesUploadLimit: Bool
        var uploadLimitKBps: Int
        var usesSessionLimits: Bool
        var ratioMode: Int
        var ratioLimit: Double
        var idleMode: Int
        var idleMinutes: Int
        var priority: TorrentPriorityLevel
        var sequentialDownload: Bool
        var peerLimit: Int

        init(_ item: TorrentItem) {
            usesDownloadLimit = item.usesDownloadLimit
            downloadLimitKBps = max(1, item.downloadLimitKBps)
            usesUploadLimit = item.usesUploadLimit
            uploadLimitKBps = max(1, item.uploadLimitKBps)
            usesSessionLimits = item.usesSessionLimits
            ratioMode = item.ratioMode
            ratioLimit = item.ratioLimit
            idleMode = item.idleMode
            idleMinutes = max(1, item.idleLimitMinutes)
            priority = item.priority
            sequentialDownload = item.isSequentialDownload
            peerLimit = max(1, item.peerLimit)
        }
    }

    @State private var options: Options

    init(item: TorrentItem) {
        self.item = item
        _options = State(initialValue: Options(item))
    }

    /// Gives the engine only what is new to it.
    private func apply(_ new: Options, id: Int) {
        let old = Options(item)
        if new.usesSessionLimits != old.usesSessionLimits { store.setUsesSessionLimits(new.usesSessionLimits, for: id) }
        if (new.usesDownloadLimit, new.downloadLimitKBps) != (old.usesDownloadLimit, old.downloadLimitKBps) {
            store.setDownloadLimit(kbps: new.downloadLimitKBps, enabled: new.usesDownloadLimit, for: id)
        }
        if (new.usesUploadLimit, new.uploadLimitKBps) != (old.usesUploadLimit, old.uploadLimitKBps) {
            store.setUploadLimit(kbps: new.uploadLimitKBps, enabled: new.usesUploadLimit, for: id)
        }
        if (new.ratioMode, new.ratioLimit) != (old.ratioMode, old.ratioLimit) {
            store.setRatioLimit(mode: new.ratioMode, limit: new.ratioLimit, for: id)
        }
        if (new.idleMode, new.idleMinutes) != (old.idleMode, old.idleMinutes) {
            store.setIdleLimit(mode: new.idleMode, minutes: new.idleMinutes, for: id)
        }
        if new.priority != old.priority { store.setPriority(new.priority, for: id) }
        if new.sequentialDownload != old.sequentialDownload { store.setSequentialDownload(new.sequentialDownload, for: id) }
        if new.peerLimit != old.peerLimit { store.setPeerLimit(new.peerLimit, for: id) }
    }

    var body: some View {
        VStack(spacing: 14) {
            optionCard("Transfer Bandwidth") {
                Toggle("Stay Within Global Limits", isOn: $options.usesSessionLimits)

                Divider()

                Toggle("Limit Download Speed", isOn: $options.usesDownloadLimit)
                if options.usesDownloadLimit {
                    SpeedField("Download", speed: $options.downloadLimitKBps, in: 10...500_000, step: 100)
                }

                Divider()

                Toggle("Limit Upload Speed", isOn: $options.usesUploadLimit)
                if options.usesUploadLimit {
                    SpeedField("Upload", speed: $options.uploadLimitKBps, in: 10...500_000, step: 50)
                }
            }

            optionCard("Seeding Limits") {
                LabeledContent {
                    Picker("Seed Ratio Limit", selection: $options.ratioMode) {
                        Text("Global Setting").tag(0)
                        Text("Stop at Ratio").tag(1)
                        Text("Unlimited").tag(2)
                    }
                    .cardMenu()
                } label: {
                    // VoiceOver reads the picker's own title.
                    Text("Seed Ratio Limit").accessibilityHidden(true)
                }

                if options.ratioMode == 1 {
                    Stepper("Ratio: \(TRFormat.ratio(options.ratioLimit))", value: $options.ratioLimit, in: 0.1...50.0, step: 0.25)
                }

                Divider()

                LabeledContent {
                    Picker("Inactivity Limit", selection: $options.idleMode) {
                        Text("Global Setting").tag(0)
                        Text("Stop if Idle").tag(1)
                        Text("Unlimited").tag(2)
                    }
                    .cardMenu()
                } label: {
                    // VoiceOver reads the picker's own title.
                    Text("Inactivity Limit").accessibilityHidden(true)
                }

                if options.idleMode == 1 {
                    Stepper("\(options.idleMinutes) minutes", value: $options.idleMinutes, in: 1...10_080, step: 5)
                }

                if !store.isServer {
                    Divider()

                    Toggle("Remove When Finished Seeding", isOn: Binding(
                        get: { store.shouldRemoveWhenFinishedSeeding(for: item) },
                        set: { store.setRemoveWhenFinishedSeeding($0, for: item) }
                    ))
                }
            }

            optionCard("Priority, Queue & Peers") {
                Picker("Transfer Priority", selection: $options.priority) {
                    ForEach(TorrentPriorityLevel.allCases) { p in
                        Text(p.label).tag(p)
                    }
                }
                .pickerStyle(.segmented)

                Divider()

                Toggle("Download Pieces Sequentially", isOn: $options.sequentialDownload)
                    .disabled(!store.canDownloadInOrder)

                Divider()

                Stepper("Max Peers: \(options.peerLimit)", value: $options.peerLimit, in: 1...500, step: 5)

                Divider()

                HStack {
                    Text("Queue Position")
                    Spacer()
                    Text("#\(item.queuePosition + 1)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button {
                        store.setQueuePosition(max(0, item.queuePosition - 1), for: item.id)
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .disabled(item.queuePosition == 0)
                    .accessibilityLabel("Move Up in Queue")
                    Button {
                        store.setQueuePosition(item.queuePosition + 1, for: item.id)
                    } label: {
                        Image(systemName: "arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .disabled(item.queuePosition >= store.torrents.count - 1)
                    .accessibilityLabel("Move Down in Queue")
                }

                if !store.groups.isEmpty {
                    Divider()
                    LabeledContent {
                        Picker("Transfer Group", selection: Binding(
                            get: { store.torrentGroupAssignments[item.hashString] },
                            set: { store.setGroup($0, for: item) }
                        )) {
                            Text("None").tag(UUID?.none)
                            ForEach(store.groups) { group in
                                Text(group.name).tag(Optional(group.id))
                            }
                        }
                        .cardMenu()
                    } label: {
                        // VoiceOver reads the picker's own title.
                        Text("Transfer Group").accessibilityHidden(true)
                    }
                }
            }

            optionCard("Labels") {
                LabelEditor(item: item)
            }

            if !store.isServer, !item.isComplete || store.finishedCopies.folder(for: item.hashString) != nil {
                optionCard("When Finished") {
                    TransferCopyOptions(hash: item.hashString)
                }
            }
        }
        .onChange(of: options) { _, new in apply(new, id: item.id) }
        .onChange(of: Options(item)) { _, new in options = new }
    }

    private func optionCard<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct LabelEditor: View {
    let item: TorrentItem
    @Environment(TransmissionStore.self) private var store
    @State private var newLabel = ""

    /// Labels of other transfers that this one doesn't have.
    private var suggestions: [String] { store.labels.filter { !item.labels.contains($0) } }

    var body: some View {
        ForEach(item.labels, id: \.self) { label in
            HStack {
                Label(label, systemImage: "tag")
                Spacer()
                Button("Remove Label “\(label)”", systemImage: "xmark.circle.fill") {
                    store.setLabels(item.labels.filter { $0 != label }, for: item)
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .buttonStyle(.borderless)
            }
            Divider()
        }
        HStack {
            TextField("Add Label", text: $newLabel)
                .submitLabel(.done)
                .onSubmit(add)
            if !newLabel.isEmpty {
                Button("Add", action: add)
            } else if !suggestions.isEmpty {
                Menu("Choose Label", systemImage: "tag") {
                    ForEach(suggestions, id: \.self) { label in
                        Button(label) { store.setLabels(item.labels + [label], for: item) }
                    }
                }
                .labelStyle(.iconOnly)
            }
        }
    }

    private func add() {
        store.addLabels(newLabel, to: item)
        newLabel = ""
    }
}

private extension View {
    /// A menu in a card. The system pads it like a button of its own, which would end it short of the switches.
    func cardMenu() -> some View {
        labelsHidden()
            .padding(.trailing, -12)
            .padding(.vertical, -6)
    }
}
