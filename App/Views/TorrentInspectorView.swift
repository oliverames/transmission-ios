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
    @State private var copiedHash = false
    @State private var pendingRemoval: RemovalRequest? = nil
    @State private var isShowingAddTracker = false
    @State private var newTrackerURL = ""
    @State private var isShowingEditTrackers = false
    @State private var editableTrackerText = ""
    @State private var pendingRename: RenameRequest? = nil
    @State private var fileFilter = ""
    @State private var previewedFile: PreviewedFile?
    @State private var unshownFile: PreviewedFile?
    @State private var sharedFile: PreviewedFile?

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
                            .tint(.primary)
                    }

                    Menu {
                        TransferMenu(
                            state: store.menuState(for: item),
                            rename: { pendingRename = RenameRequest($0) },
                            remove: { item in Task { pendingRemoval = await store.removalRequest(for: [item]) } }
                        )
                        .equatable()
                    } label: {
                        Label("More Actions", systemImage: "ellipsis")
                    }
                    .tint(.primary)
                    .removalQuestion($pendingRemoval)
                }
            }
            .alert("Add Tracker", isPresented: $isShowingAddTracker) {
                TextField("https://tracker.example.com/announce", text: $newTrackerURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Add") {
                    if !store.addTracker(newTrackerURL, for: item.id) {
                        store.activeAlertMessage = String(localized: "That tracker was not added. Its address must start with http, https or udp.")
                    }
                    newTrackerURL = ""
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
                            Button("Cancel") { isShowingEditTrackers = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                store.setTrackerList(editableTrackerText, for: item.id)
                                isShowingEditTrackers = false
                            }
                            .fontWeight(.semibold)
                        }
                    }
                }
            }
            .modifier(RenameAlert(request: $pendingRename))
            .fullScreenCover(item: $previewedFile) { file in
                FilePreview(url: file.url).ignoresSafeArea()
            }
            .alert("iOS Can't Show This File", item: $unshownFile) { file in
                Button("Share…") { sharedFile = file }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Share it to open it in another app.")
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
                    .foregroundStyle(TransmissionTheme.errorRed)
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
            "Others can download from you while Transmission is open. People who already have everything don't ask for more."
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
                .foregroundStyle(item.isComplete ? TransmissionTheme.seedingGreen : TransmissionTheme.downloadingBlue)
                .accessibilityLabel(item.isComplete
                    ? "Upload speed \(TRFormat.compactSpeed(speed))"
                    : "Download speed \(TRFormat.compactSpeed(speed))")
        }
    }

    /// Where the files are, and the way there.
    private func locationRow(_ item: TorrentItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Button {
                if let url = store.filesAppURL(for: item) { openURL(url) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .foregroundStyle(TransmissionTheme.actionTint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.downloadFolders.path(of: item.currentDir).map(DownloadFolders.shown)
                            ?? (item.currentDir as NSString).lastPathComponent)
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
                    .buttonStyle(.glass)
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
                .buttonStyle(.glass)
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
                    .buttonStyle(.glass)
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
        let files = store.files(for: item.id)

        return VStack(alignment: .leading, spacing: 12) {
            Button {
                store.inspectorTab = .files
            } label: {
                HStack {
                    Text("Files")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(files.count) files")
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

            ForEach(files.prefix(3)) { file in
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
                            completeness: store.pieceCompleteness(for: item.id, cellCount: 90),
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
                    completeness: store.pieceCompleteness(for: item.id, cellCount: 324),
                    availability: store.pieceAvailability(for: item.id, cellCount: 324),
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

            let samples = store.torrentSpeedHistory[item.id] ?? []
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Transfer Speed")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    HStack(spacing: 12) {
                        HStack(spacing: 4) {
                            Circle().fill(TransmissionTheme.downloadingBlue).frame(width: 7, height: 7)
                            Text("Down")
                        }
                        HStack(spacing: 4) {
                            Circle().fill(TransmissionTheme.seedingGreen).frame(width: 7, height: 7)
                            Text("Up")
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                }

                if samples.count >= 2 {
                    Chart {
                        ForEach(samples) { s in
                            AreaMark(
                                x: .value("Time", s.timestamp),
                                y: .value("Download", Double(s.downloadBytesPerSec) / 1_000_000.0),
                                series: .value("Series", "DownloadArea"),
                                stacking: .unstacked
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [TransmissionTheme.downloadingBlue.opacity(0.24), TransmissionTheme.downloadingBlue.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.monotone)

                            LineMark(
                                x: .value("Time", s.timestamp),
                                y: .value("Download", Double(s.downloadBytesPerSec) / 1_000_000.0),
                                series: .value("Series", "Download")
                            )
                            .foregroundStyle(TransmissionTheme.downloadingBlue)
                            .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                            .interpolationMethod(.monotone)

                            AreaMark(
                                x: .value("Time", s.timestamp),
                                y: .value("Upload", Double(s.uploadBytesPerSec) / 1_000_000.0),
                                series: .value("Series", "UploadArea"),
                                stacking: .unstacked
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [TransmissionTheme.seedingGreen.opacity(0.20), TransmissionTheme.seedingGreen.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.monotone)

                            LineMark(
                                x: .value("Time", s.timestamp),
                                y: .value("Upload", Double(s.uploadBytesPerSec) / 1_000_000.0),
                                series: .value("Series", "Upload")
                            )
                            .foregroundStyle(TransmissionTheme.seedingGreen)
                            .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round))
                            .interpolationMethod(.monotone)
                        }
                    }
                    .chartYAxisLabel("MB/s")
                    .chartXAxis(.hidden)
                    .frame(height: 150)
                } else {
                    Text("Collecting live speed telemetry…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            infoCard(title: "Progress & Integrity") {
                infoRow("State", item.status.label)
                Divider()
                infoRow("Have", String(localized: "\(TRFormat.bytes(item.haveValid)) verified"))
                Divider()
                infoRow("Remaining", TRFormat.bytes(item.leftUntilDone))
                Divider()
                infoRow("Downloaded", TRFormat.bytes(item.downloadedEver))
                Divider()
                infoRow("Uploaded", TRFormat.bytes(item.uploadedEver))
                Divider()
                infoRow("Failed Hash", TRFormat.bytes(item.corruptEver))
            }

            infoCard(title: "Dates & Duration") {
                infoRow("Added", item.addedDate?.formatted(date: .abbreviated, time: .shortened) ?? "-")
                Divider()
                infoRow("Completed", item.doneDate?.formatted(date: .abbreviated, time: .shortened) ?? "-")
                Divider()
                infoRow("Last Activity", item.activityDate?.formatted(date: .abbreviated, time: .shortened) ?? "-")
                Divider()
                infoRow("Downloading Time", TRFormat.duration(item.secondsDownloading))
                Divider()
                infoRow("Seeding Time", TRFormat.duration(item.secondsSeeding))
            }

            infoCard(title: "Torrent Info") {
                infoRow("Pieces", item.hasMetadata ? "\(item.pieceCount.formatted()) × \(TRFormat.pieceSize(item.pieceSize))" : String(localized: "Pending metadata"))
                Divider()
                infoRow("Total Size", TRFormat.bytes(item.totalSize))
                Divider()
                infoRow("Selected Size", TRFormat.bytes(item.sizeWhenDone))
                Divider()
                infoRow("Privacy", item.isPrivate ? String(localized: "Private (DHT/PEX disabled)") : String(localized: "Public torrent"))
                if !item.creator.isEmpty {
                    Divider()
                    infoRow("Creator", item.creator)
                }
                if let created = item.dateCreated {
                    Divider()
                    infoRow("Created On", created.formatted(date: .abbreviated, time: .shortened))
                }
                if !item.source.isEmpty {
                    Divider()
                    infoRow("Source", item.source)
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
                    .buttonStyle(.glass)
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
                .buttonStyle(.glass)
            }
        }
    }

    @ViewBuilder
    private func dataButtons(_ item: TorrentItem) -> some View {
        Button { UIPasteboard.general.string = store.magnetLink(for: item.id) } label: {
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

    private func filesSection(_ item: TorrentItem) -> some View {
        let files = store.files(for: item.id)
        let shown = files.filter { $0.name.matchesFilter(fileFilter) }
        let nodes = FileTreeNode.buildTree(from: shown)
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
                    ForEach(nodes) { node in
                        FileNodeRow(
                            torrentID: item.id,
                            node: node,
                            isOnlyFile: files.count == 1,
                            depth: 0,
                            onPreview: { fileIndex in
                                preview(fileIndex, of: item, files: files)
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

    private func preview(_ index: Int, of item: TorrentItem, files: [TorrentFileItem]) {
        guard let file = files.first(where: { $0.id == index }) else { return }
        guard let url = store.fileURL(for: item.id, fileIndex: index) else {
            store.activeAlertMessage = file.progress >= 1
                ? String(localized: "\"\(file.displayName)\" was renamed, moved or deleted outside Transmission.")
                : String(localized: "Nothing of this file has arrived yet.")
            return
        }
        if QLPreviewController.canPreview(url as NSURL) {
            previewedFile = PreviewedFile(url: url)
        } else if file.progress < 1 {
            store.activeAlertMessage = String(localized: "This file can be opened when it has finished downloading.")
        } else if let text = FilePreview.textCopy(of: url) {
            previewedFile = PreviewedFile(url: text)
        } else {
            unshownFile = PreviewedFile(url: url)
        }
    }

    // MARK: - 3. Peers Tab

    private func peersSection(_ item: TorrentItem) -> some View {
        let peers = store.peers(for: item.id)
        let webSeeds = store.webSeeds(for: item.id)

        return VStack(spacing: 14) {
            infoCard(title: "Peer Discovery Sources") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 220 : 90), spacing: 8)], spacing: 8) {
                    peerSourceChip("Tracker", count: item.peersFromTracker)
                    peerSourceChip("PEX", count: item.peersFromPEX)
                    peerSourceChip("DHT", count: item.peersFromDHT)
                    peerSourceChip("Incoming", count: item.peersFromIncoming)
                    peerSourceChip("Local (LPD)", count: item.peersFromLPD)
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
                                    .foregroundStyle(TransmissionTheme.downloadingBlue)
                            }
                        }
                    }
                }
            }

            infoCard(title: "Connected Peers (\(peers.count))") {
                if peers.isEmpty {
                    Text("No connected peers right now.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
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
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                if peer.rateToClient > 0 {
                                    Text(verbatim: "↓ \(TRFormat.compactSpeed(peer.rateToClient))")
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(TransmissionTheme.downloadingBlue)
                                }
                                if peer.rateToPeer > 0 {
                                    Text(verbatim: "↑ \(TRFormat.compactSpeed(peer.rateToPeer))")
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(TransmissionTheme.seedingGreen)
                                }
                            }

                            TransmissionProgressBar(
                                progress: peer.progress,
                                color: peer.isSeed ? TransmissionTheme.seedingGreen : TransmissionTheme.downloadingBlue,
                                isCompact: true
                            )
                        }
                        .padding(.vertical, 4)
                        if peer.id != peers.last?.id {
                            Divider()
                        }
                    }
                }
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
        let trackers = store.trackers(for: item.id)
        let grouped = Dictionary(grouping: trackers, by: \.tier)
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
                    .buttonStyle(.glass)

                    Button {
                        editableTrackerText = store.trackerListString(for: item.id)
                        isShowingEditTrackers = true
                    } label: {
                        Label("Edit", systemImage: "pencil")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)

                    Button {
                        store.reannounceTorrent(item.id)
                    } label: {
                        Label("Update", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .disabled(!item.canManualAnnounce)
                }
            }

            if trackers.isEmpty {
                ContentUnavailableView("No Trackers", systemImage: "antenna.radiowaves.left.and.right.slash")
            } else {
                ForEach(sortedTiers, id: \.self) { tier in
                    infoCard(title: "Tier \(tier + 1)") {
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
                                    .foregroundStyle(tracker.hasAnnounced && !tracker.lastAnnounceSucceeded ? TransmissionTheme.errorRed : .secondary)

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
                            .padding(.vertical, 4)
                            if tracker.id != grouped[tier]?.last?.id {
                                Divider()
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

    private func infoRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline.monospacedDigit())
                .multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - Recursive File Tree Row

private struct FileNodeRow: View {
    let torrentID: Int
    let node: FileTreeNode
    let isOnlyFile: Bool
    let depth: Int
    let onPreview: (Int) -> Void
    let onCheckOnly: ([Int]) -> Void
    let onRename: (String, Bool) -> Void

    @Environment(TransmissionStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isExpanded = true
    @ScaledMetric(relativeTo: .caption2) private var arrowWidth = 10.0
    @ScaledMetric(relativeTo: .body) private var iconWidth = 22.0

    var body: some View {
        VStack(spacing: 6) {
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

            if node.isFolder && isExpanded {
                ForEach(node.children) { child in
                    FileNodeRow(
                        torrentID: torrentID,
                        node: child,
                        isOnlyFile: isOnlyFile,
                        depth: depth + 1,
                        onPreview: onPreview,
                        onCheckOnly: onCheckOnly,
                        onRename: onRename
                    )
                }
            }
        }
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
                withAnimation(.snappy) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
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
                withAnimation(.snappy) { isExpanded.toggle() }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var commands: FileCommands {
        FileCommands(
            name: node.name,
            path: node.fullPath,
            canChoose: canChoose,
            priority: node.priority,
            finishedFile: node.fileIndex.flatMap { node.progress >= 1 ? store.fileURL(for: torrentID, fileIndex: $0) : nil },
            preview: node.fileIndex.map { index in { onPreview(index) } },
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
    let canChoose: Bool
    let priority: TorrentPriorityLevel?
    let finishedFile: URL?
    /// `nil` for a folder.
    let preview: (() -> Void)?
    let showInFiles: () -> Void
    let checkOnly: () -> Void
    let rename: () -> Void
    let setPriority: (TorrentPriorityLevel) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.path == rhs.path && lhs.canChoose == rhs.canChoose && lhs.priority == rhs.priority && lhs.finishedFile == rhs.finishedFile
    }

    var body: some View {
        if let preview {
            Button("Quick Look", systemImage: "eye", action: preview)
            if let finishedFile {
                ShareLink(item: finishedFile) { Label("Share…", systemImage: "square.and.arrow.up") }
            } else {
                Button("Share…", systemImage: "square.and.arrow.up") {}
                    .disabled(true)
            }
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
        Button("Show in Files", systemImage: "folder", action: showInFiles)
        Button("Rename File…", systemImage: "pencil", action: rename)
    }
}

// MARK: - 5. Per-Torrent Options Section (Mac InfoOptionsViewController parity)

private struct InspectorOptionsSection: View {
    let item: TorrentItem
    @Environment(TransmissionStore.self) private var store

    @State private var usesDownloadLimit: Bool
    @State private var downloadLimitKBps: Int
    @State private var usesUploadLimit: Bool
    @State private var uploadLimitKBps: Int
    @State private var usesSessionLimits: Bool
    @State private var ratioMode: Int
    @State private var ratioLimit: Double
    @State private var idleMode: Int
    @State private var idleMinutes: Int
    @State private var priority: TorrentPriorityLevel
    @State private var sequentialDownload: Bool
    @State private var peerLimit: Int

    init(item: TorrentItem) {
        self.item = item
        _usesDownloadLimit = State(initialValue: item.usesDownloadLimit)
        _downloadLimitKBps = State(initialValue: max(1, item.downloadLimitKBps))
        _usesUploadLimit = State(initialValue: item.usesUploadLimit)
        _uploadLimitKBps = State(initialValue: max(1, item.uploadLimitKBps))
        _usesSessionLimits = State(initialValue: item.usesSessionLimits)
        _ratioMode = State(initialValue: item.ratioMode)
        _ratioLimit = State(initialValue: item.ratioLimit)
        _idleMode = State(initialValue: item.idleMode)
        _idleMinutes = State(initialValue: max(1, item.idleLimitMinutes))
        _priority = State(initialValue: item.priority)
        _sequentialDownload = State(initialValue: item.isSequentialDownload)
        _peerLimit = State(initialValue: max(1, item.peerLimit))
    }

    var body: some View {
        VStack(spacing: 14) {
            optionCard("Transfer Bandwidth") {
                Toggle("Stay within global bandwidth limits", isOn: $usesSessionLimits)
                    .onChange(of: usesSessionLimits) { _, val in
                        store.setUsesSessionLimits(val, for: item.id)
                    }

                Divider()

                Toggle("Limit Download", isOn: $usesDownloadLimit)
                    .onChange(of: usesDownloadLimit) { _, val in
                        store.setDownloadLimit(kbps: downloadLimitKBps, enabled: val, for: item.id)
                    }
                if usesDownloadLimit {
                    SpeedField("Download", speed: $downloadLimitKBps, in: 10...500_000, step: 100)
                        .onChange(of: downloadLimitKBps) { _, val in
                            store.setDownloadLimit(kbps: val, enabled: usesDownloadLimit, for: item.id)
                        }
                }

                Divider()

                Toggle("Limit Upload", isOn: $usesUploadLimit)
                    .onChange(of: usesUploadLimit) { _, val in
                        store.setUploadLimit(kbps: uploadLimitKBps, enabled: val, for: item.id)
                    }
                if usesUploadLimit {
                    SpeedField("Upload", speed: $uploadLimitKBps, in: 10...500_000, step: 50)
                        .onChange(of: uploadLimitKBps) { _, val in
                            store.setUploadLimit(kbps: val, enabled: usesUploadLimit, for: item.id)
                        }
                }
            }

            optionCard("Seeding Limits") {
                LabeledContent {
                    Picker("Seed Ratio Limit", selection: $ratioMode) {
                        Text("Global Setting").tag(0)
                        Text("Stop at Ratio").tag(1)
                        Text("Unlimited").tag(2)
                    }
                    .labelsHidden()
                    .onChange(of: ratioMode) { _, val in
                        store.setRatioLimit(mode: val, limit: ratioLimit, for: item.id)
                    }
                } label: {
                    // VoiceOver reads the picker's own title.
                    Text("Seed Ratio Limit").accessibilityHidden(true)
                }

                if ratioMode == 1 {
                    Stepper("Ratio: \(TRFormat.ratio(ratioLimit))", value: $ratioLimit, in: 0.1...50.0, step: 0.25)
                        .onChange(of: ratioLimit) { _, val in
                            store.setRatioLimit(mode: ratioMode, limit: val, for: item.id)
                        }
                }

                Divider()

                LabeledContent {
                    Picker("Inactivity Limit", selection: $idleMode) {
                        Text("Global Setting").tag(0)
                        Text("Stop if Idle").tag(1)
                        Text("Unlimited").tag(2)
                    }
                    .labelsHidden()
                    .onChange(of: idleMode) { _, val in
                        store.setIdleLimit(mode: val, minutes: idleMinutes, for: item.id)
                    }
                } label: {
                    // VoiceOver reads the picker's own title.
                    Text("Inactivity Limit").accessibilityHidden(true)
                }

                if idleMode == 1 {
                    Stepper("\(idleMinutes) minutes", value: $idleMinutes, in: 1...10_080, step: 5)
                        .onChange(of: idleMinutes) { _, val in
                            store.setIdleLimit(mode: idleMode, minutes: val, for: item.id)
                        }
                }

                Divider()

                Toggle("Remove when finished seeding", isOn: Binding(
                    get: { store.shouldRemoveWhenFinishedSeeding(for: item) },
                    set: { store.setRemoveWhenFinishedSeeding($0, for: item) }
                ))
            }

            optionCard("Priority, Queue & Peers") {
                Picker("Transfer Priority", selection: $priority) {
                    ForEach(TorrentPriorityLevel.allCases) { p in
                        Text(p.label).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: priority) { _, val in
                    store.setPriority(val, for: item.id)
                }

                Divider()

                Toggle("Download Pieces Sequentially", isOn: $sequentialDownload)
                    .onChange(of: sequentialDownload) { _, val in
                        store.setSequentialDownload(val, for: item.id)
                    }

                Divider()

                Stepper("Max Peers: \(peerLimit)", value: $peerLimit, in: 1...500, step: 5)
                    .onChange(of: peerLimit) { _, val in
                        store.setPeerLimit(val, for: item.id)
                    }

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
                        .labelsHidden()
                    } label: {
                        // VoiceOver reads the picker's own title.
                        Text("Transfer Group").accessibilityHidden(true)
                    }
                }
            }
        }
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
