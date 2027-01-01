import SwiftUI
import UniformTypeIdentifiers

// MARK: - Add Torrent / Magnet Options Sheet (Mac AddWindowController parity)

struct AddTorrentOptionsSheet: View {
    let pending: PendingTorrentAdd

    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var unwantedIndexes: Set<Int> = []
    @State private var selectedGroupID: UUID? = nil
    @State private var priority: TorrentPriorityLevel = .normal
    @State private var startImmediately: Bool = true
    @State private var trashSource: Bool = false
    @State private var copyFolder: CopyFolder?
    @State private var stopsSeedingAfterCopy = false
    @State private var fileFilter = ""

    @State private var freeSpace: UInt64?
    @State private var isShortOfSpace = false
    @State private var usesExistingFiles = false
    @State private var nameUse = TRNameUse.free
    @State private var newFolder: String?
    @State private var hasInitialized = false

    /// The folder as the Files app shows it, with the group's own folder if it has one.
    private var keptIn: String {
        let folder = store.downloadDirectory(forGroupID: selectedGroupID)
        if store.isServer { return folder }
        let isApart = nameUse == .transfer || (nameUse == .files && !usesExistingFiles)
        return DownloadFolders.shown(store.downloadFolders.path(of: isApart ? newFolder ?? folder : folder) ?? "")
    }

    private func checkName() {
        usesExistingFiles = false
        nameUse = store.useOfName(of: pending, groupID: selectedGroupID)
        newFolder = nameUse == .free ? nil : store.newFolder(for: pending, groupID: selectedGroupID)
    }

    private var chosenSize: UInt64 {
        guard !pending.files.isEmpty else { return pending.totalSize }
        return pending.files.reduce(0) { unwantedIndexes.contains($1.id) ? $0 : $0 + $1.length }
    }

    private var lacksSpace: Bool { freeSpace.map { chosenSize > $0 } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section("Transfer") {
                    LabeledContent("Name", value: pending.name)
                    if pending.totalSize > 0 {
                        LabeledContent("Total Size", value: TRFormat.bytes(pending.totalSize))
                    }
                    if pending.pieceCount > 0 {
                        LabeledContent("Pieces", value: "\(pending.pieceCount.formatted()) × \(TRFormat.pieceSize(pending.pieceSize))")
                    }
                    if pending.magnetLink != nil {
                        LabeledContent("Type", value: String(localized: "Magnet Link"))
                    }
                    if pending.isPrivate {
                        LabeledContent("Privacy", value: String(localized: "Private Torrent"))
                    }
                    if !pending.hashString.isEmpty {
                        LabeledContent("Hash") {
                            Text(pending.hashString)
                                .font(.system(.caption2, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                    }
                }

                if nameUse == .files {
                    Section {
                        Picker("Existing Files", selection: $usesExistingFiles) {
                            Text("Download to a New Folder").tag(false)
                            Text("Use Existing Files").tag(true)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text("Name Already Used")
                    } footer: {
                        Text(usesExistingFiles
                            ? "Transmission checks \"\(pending.topName)\" first. If it doesn't match this download, the transfer pauses and asks before overwriting anything."
                            : "\"\(pending.topName)\" is already there and stays as it is.")
                    }
                } else if nameUse == .transfer {
                    Section("Name Already Used") {
                        Text("Another transfer has the name \"\(pending.topName)\", so this one goes to a new folder.")
                    }
                }

                Section {
                    Toggle("Start When Added", isOn: $startImmediately)

                    Picker("Priority", selection: $priority) {
                        ForEach(TorrentPriorityLevel.allCases) { p in
                            Text(p.label).tag(p)
                        }
                    }

                    if !store.groups.isEmpty {
                        Picker("Group", selection: $selectedGroupID) {
                            Text("None").tag(UUID?.none)
                            ForEach(store.groups) { group in
                                Text(group.name).tag(Optional(group.id))
                            }
                        }
                    }

                    if pending.sourceFileURL != nil {
                        Toggle("Delete .torrent File After Adding", isOn: $trashSource)
                    }
                } header: {
                    Text("Options")
                } footer: {
                    if let condition = store.pausingCondition, startImmediately {
                        if condition.allowsExceptions {
                            Text("Other transfers are paused now (\(condition.title)). This one starts anyway.", comment: "The variable is such as On Cellular Data.")
                        } else {
                            Text(condition.pausedAdvice)
                        }
                    }
                }

                Section {
                    LabeledContent("Kept In", value: keptIn)
                    if let freeSpace {
                        LabeledContent("Free Space") {
                            Text(chosenSize > 0
                                ? String(localized: "\(TRFormat.bytes(freeSpace)) · needs \(TRFormat.bytes(chosenSize))", comment: "The free space, then the size of the download.")
                                : TRFormat.bytes(freeSpace))
                                .foregroundStyle(lacksSpace ? AnyShapeStyle(TransmissionTheme.errorText) : AnyShapeStyle(.secondary))
                        }
                    }
                    if !store.isServer {
                        CopyFolderMenu(folder: $copyFolder)
                        StopAfterCopyToggle(folder: copyFolder, stops: $stopsSeedingAfterCopy)
                    }
                } header: {
                    Text("Where It Goes")
                } footer: {
                    if let server = store.server {
                        Text("Downloads to \(server.name).")
                    } else if let copyFolder {
                        Text("You can open Transmission's Downloads folder in the Files app. When the download finishes, it's also copied to \"\(copyFolder.name)\". \(StopAfterCopyToggle.explanation(stops: stopsSeedingAfterCopy))")
                    } else {
                        Text("You can open Transmission's Downloads folder in the Files app. Copying to another folder is optional.")
                    }
                }

                if !pending.files.isEmpty {
                    let shown = pending.files.filter { $0.path.matchesFilter(fileFilter) }
                    let shownIndexes = Set(shown.map(\.id))
                    let areAllChecked = unwantedIndexes.isDisjoint(with: shownIndexes)
                    Section {
                        if pending.files.count > FileFilterField.fewFiles {
                            FileFilterField(text: $fileFilter)
                        }
                        HStack {
                            Text("\(pending.files.count - unwantedIndexes.count) of \(pending.files.count) files checked")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(checkTitle(checks: !areAllChecked, all: shown.count == pending.files.count)) {
                                if areAllChecked {
                                    unwantedIndexes.formUnion(shownIndexes)
                                } else {
                                    unwantedIndexes.subtract(shownIndexes)
                                }
                            }
                            .disabled(shown.isEmpty)
                            .font(.caption.weight(.semibold))
                        }

                        ForEach(shown) { file in
                            let selected = !unwantedIndexes.contains(file.id)
                            Button {
                                if selected {
                                    unwantedIndexes.insert(file.id)
                                } else {
                                    unwantedIndexes.remove(file.id)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected ? TransmissionTheme.actionTint : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(file.path)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        Text(TRFormat.bytes(file.length))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(.isToggle)
                            .accessibilityValue(selected ? "On" : "Off")
                        }
                    } header: {
                        Text("Files")
                    }
                }
            }
            .navigationTitle(pending.magnetLink != nil ? "Add Magnet" : "Add Torrent")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) {
                        store.pendingAdd = nil
                        dismiss()
                    }
                    .tint(TransmissionTheme.glassTint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", systemImage: "checkmark", role: .confirm) {
                        if lacksSpace && !store.isAlertSuppressed(.remainingSpace) {
                            isShortOfSpace = true
                        } else {
                            add()
                        }
                    }
                    .tint(TransmissionTheme.glassTint)
                    .alert("Not enough remaining disk space to download \"\(pending.name)\" completely.", isPresented: $isShortOfSpace) {
                        Button("Download Anyway") { add() }
                        Button("Download Anyway and Don't Ask Again") {
                            store.suppressAlert(.remainingSpace)
                            add()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Free some space, or choose fewer files. The transfer stops when the space runs out.")
                    }
                }
            }
            .onAppear {
                guard !hasInitialized else { return }
                hasInitialized = true
                freeSpace = store.isServer ? store.serverFreeSpace : store.downloadFolders.freeSpace
                startImmediately = store.settings.startAddedTorrents
                trashSource = store.trashSourceTorrentAfterAdd
                copyFolder = store.defaultCopyFolder
                stopsSeedingAfterCopy = store.stopsSeedingAfterCopy
                selectedGroupID = store.suggestedGroup(for: pending)?.id
                checkName()
            }
            .onChange(of: selectedGroupID) { checkName() }
        }
    }

    private func checkTitle(checks: Bool, all: Bool) -> LocalizedStringKey {
        if checks { all ? "Check All" : "Check Shown" } else { all ? "Uncheck All" : "Uncheck Shown" }
    }

    private func add() {
        store.confirmAdd(
            pending,
            unwantedFileIndexes: unwantedIndexes,
            groupID: selectedGroupID,
            priority: priority,
            startImmediately: startImmediately,
            copyFolder: copyFolder,
            stopsSeedingAfterCopy: stopsSeedingAfterCopy,
            trashSourceFile: trashSource,
            usesExistingFiles: nameUse == .files && usesExistingFiles,
            byHand: true
        )
        dismiss()
    }
}

// MARK: - Open Magnet Link and Open Torrent Address

/// Stays open with what was typed until it works, and says here what is wrong.
struct AddLinkSheet: View {
    let isMagnet: Bool

    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var problem: String?
    @State private var loading: Task<Void, Never>?
    @State private var found: PendingTorrentAdd?
    @FocusState private var isEditing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($isEditing)
                        // `defaultFocus` does nothing in a form in a sheet.
                        .onAppear { isEditing = true }
                        .onSubmit(open)
                        .onChange(of: text) { problem = nil }
                } header: {
                    Text(isMagnet ? "Magnet URI" : "Torrent Address")
                } footer: {
                    if let problem {
                        Text(problem)
                            .foregroundStyle(TransmissionTheme.errorText)
                    } else {
                        Text(isMagnet
                            ? "Transmission also opens magnet: links directly when tapped in Safari, Mail, or Messages."
                            : "Enter an HTTP, HTTPS, or magnet URL.")
                    }
                }

                if loading != nil {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Downloading the torrent file…")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        PasteButton(payloadType: String.self) { strings in
                            text = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        }
                        .buttonBorderShape(.capsule)
                        .tint(TransmissionTheme.actionTint)

                        ScanCodeButton { address in
                            text = address
                            open()
                        } onRefused: {
                            problem = String(localized: "To scan codes, allow the camera for Transmission in the Settings app.")
                        }
                    }
                }
            }
            .navigationTitle(isMagnet ? "Open Magnet Link" : "Open Torrent Address")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) {
                        found = nil
                        loading?.cancel()
                        dismiss()
                    }
                        .tint(TransmissionTheme.glassTint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Open", systemImage: "checkmark", role: .confirm, action: open)
                        .tint(TransmissionTheme.glassTint)
                        .disabled(trimmed.isEmpty || loading != nil)
                }
            }
        }
        .onDisappear {
            loading?.cancel()
            // The options open as a sheet of their own, which has to wait for this one to close.
            if let found { store.offer(found) }
        }
    }

    @ViewBuilder
    private var field: some View {
        if isMagnet {
            TextField("magnet:?xt=urn:btih:…", text: $text, axis: .vertical)
                .lineLimit(3...6)
                .font(.system(.callout, design: .monospaced))
        } else {
            TextField("https://example.com/file.torrent", text: $text)
                .keyboardType(.URL)
                .submitLabel(.go)
        }
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func open() {
        guard !trimmed.isEmpty, loading == nil else { return }
        let address = trimmed
        // A scanned code can hold the other kind of link.
        let isMagnet = isMagnet && !address.lowercased().hasPrefix("http")
        problem = nil
        loading = Task {
            do {
                let pending = try await isMagnet ? PendingTorrentAdd(magnet: address) : PendingTorrentAdd(address: address)
                guard !Task.isCancelled else { return }
                found = pending
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
                AccessibilityNotification.Announcement(error.localizedDescription).post()
            }
            loading = nil
        }
    }
}

// MARK: - Create .torrent Sheet (Mac CreatorWindowController parity)

struct CreateTorrentSheet: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var sourceURL: URL? = nil
    @State private var isPickingSource = false
    @State private var trackersText = ""
    @State private var comment = ""
    @State private var sourceTag = ""
    @State private var isPrivate = false
    @State private var anonymize = false
    @State private var addAfterCreating = true
    @State private var pieceSizeBytes: UInt32 = 0 // 0 = Auto

    @State private var isCreating = false
    @State private var creationProgress: Double = 0
    @State private var creatorHandle: TRTorrentCreatorHandle? = nil
    @State private var creationTask: Task<Void, Never>?
    @State private var createdTorrentURL: URL? = nil
    @State private var isSeeding = false
    @State private var errorMessage: String? = nil

    private let pieceSizes: [UInt32] = [
        0, 32_768, 65_536, 131_072, 262_144, 524_288, 1_048_576, 2_097_152, 4_194_304, 8_388_608, 16_777_216
    ]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    // First, so that what happens after Create is in view.
                    if isCreating {
                        Section("Generating Piece Checksums") {
                            VStack(alignment: .leading, spacing: 8) {
                                ProgressView(value: creationProgress)
                                HStack {
                                    Text(TRFormat.percent(creationProgress))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Cancel", role: .destructive) {
                                        cancelCreation()
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                            }
                        }
                    }

                    if let createdTorrentURL {
                        Section {
                            ShareLink(item: createdTorrentURL) {
                                Label("Share \(createdTorrentURL.lastPathComponent)", systemImage: "square.and.arrow.up")
                            }
                        } header: {
                            Text("Created Torrent")
                        } footer: {
                            if isSeeding {
                                Text("It is in your transfers now. Others can download it while Transmission is open.")
                            }
                        }
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .foregroundStyle(TransmissionTheme.errorText)
                        }
                    }

                    Section("Source File or Folder") {
                        Button {
                            isPickingSource = true
                        } label: {
                            HStack {
                                Label(sourceURL?.lastPathComponent ?? String(localized: "Choose File or Folder…"), systemImage: "folder.badge.plus")
                                Spacer()
                                if sourceURL != nil {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                        .id("source")
                    }

                    Section {
                        TextField("https://tracker.example.com/announce", text: $trackersText, axis: .vertical)
                            .lineLimit(3...6)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.callout, design: .monospaced))
                    } header: {
                        Text("Trackers")
                    } footer: {
                        Text("One tracker URL per line. Leave a blank line between tracker tiers.")
                    }

                    Section("Metadata & Options") {
                        TextField("Comment (optional)", text: $comment)
                        TextField("Source Tag (optional)", text: $sourceTag)

                        Picker("Piece Size", selection: $pieceSizeBytes) {
                            ForEach(pieceSizes, id: \.self) { size in
                                Text(size == 0 ? String(localized: "Automatic") : TRFormat.pieceSize(size)).tag(size)
                            }
                        }

                        Toggle("Private Torrent", isOn: $isPrivate)
                        Toggle("Leave Out Creator and Date", isOn: $anonymize)
                        Toggle("Open and Seed Right Away", isOn: $addAfterCreating)
                    }
                }
                .onChange(of: isCreating) {
                    withAnimation { proxy.scrollTo("source", anchor: .center) }
                }
            }
            .navigationTitle("Create Torrent File")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(createdTorrentURL == nil ? "Close" : "Done", systemImage: "xmark", role: .cancel) {
                        cancelCreation()
                        dismiss()
                    }
                    .tint(TransmissionTheme.glassTint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", systemImage: "checkmark", role: .confirm) {
                        startCreation()
                    }
                    .tint(TransmissionTheme.glassTint)
                    .disabled(sourceURL == nil || isCreating || createdTorrentURL != nil)
                }
            }
            .interactiveDismissDisabled(isCreating)
            .fileImporter(
                isPresented: $isPickingSource,
                allowedContentTypes: [.item, .folder],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let picked = urls.first {
                        sourceURL = picked
                        createdTorrentURL = nil
                        errorMessage = nil
                    }
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .fileDialogDefaultDirectory(URL(fileURLWithPath: store.downloadDirectory(forGroupID: nil), isDirectory: true))
            .onDisappear { cancelCreation() }
        }
    }

    private func cancelCreation() {
        creationTask?.cancel()
        creatorHandle?.cancel()
    }

    private func startCreation() {
        guard let sourceURL else { return }
        errorMessage = nil
        createdTorrentURL = nil
        isSeeding = false
        isCreating = true
        creationProgress = 0
        creatorHandle = nil

        creationTask = Task {
            let accessed = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessed { sourceURL.stopAccessingSecurityScopedResource() }
                isCreating = false
            }

            // Seeding needs a lasting copy: access to a file picked elsewhere ends when the app closes.
            var workingURL = sourceURL
            if addAfterCreating {
                let downloads = URL(fileURLWithPath: store.downloadDirectory(forGroupID: nil), isDirectory: true)
                do {
                    workingURL = try await SeedSource.prepare(sourceURL, in: downloads)
                } catch is CancellationError {
                    return
                } catch {
                    errorMessage = error.localizedDescription
                    return
                }
            }
            let madeCopy = workingURL != sourceURL
            guard !Task.isCancelled else {
                if madeCopy { try? FileManager.default.removeItem(at: workingURL) }
                return
            }

            let outputURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(workingURL.lastPathComponent).torrent")
            try? FileManager.default.removeItem(at: outputURL)

            let failure = await createTorrent(from: workingURL, to: outputURL)
            if failure == nil, !Task.isCancelled {
                createdTorrentURL = outputURL
                if addAfterCreating {
                    isSeeding = seed(outputURL, dataAt: workingURL)
                }
            } else if !Task.isCancelled {
                errorMessage = failure
            }
            if madeCopy, !isSeeding {
                try? FileManager.default.removeItem(at: workingURL)
            }
        }
    }

    /// Returns an error message, or nil when the .torrent file was written.
    private func createTorrent(from source: URL, to output: URL) async -> String? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let handle = TRSessionBridge.createTorrent(
                    fromPath: source.path,
                    outputPath: output.path,
                    trackers: parseTrackerTiers(trackersText),
                    comment: comment.isEmpty ? nil : comment,
                    source: sourceTag.isEmpty ? nil : sourceTag,
                    pieceSize: pieceSizeBytes,
                    isPrivate: isPrivate,
                    anonymize: anonymize
                ) { progress in
                    creationProgress = progress
                } completion: { success, message in
                    continuation.resume(returning: success ? nil : (message ?? String(localized: "Could not create torrent file.")))
                }
                creatorHandle = handle
                if Task.isCancelled { handle.cancel() }
            }
        } onCancel: {
            Task { @MainActor in creatorHandle?.cancel() }
        }
    }

    private func seed(_ torrentURL: URL, dataAt workingURL: URL) -> Bool {
        do {
            let data = try Data(contentsOf: torrentURL)
            try store.seedCreatedTorrent(data, in: workingURL.deletingLastPathComponent())
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func parseTrackerTiers(_ text: String) -> [[String]] {
        var tiers: [[String]] = []
        var current: [String] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                if !current.isEmpty {
                    tiers.append(current)
                    current = []
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { tiers.append(current) }
        return tiers
    }
}

/// Puts the data for a new torrent where the engine can keep seeding it.
enum SeedSource {
    struct NameTaken: LocalizedError {
        let name: String
        var errorDescription: String? {
            String(localized: "Downloads already has an item named \"\(name)\". Rename or move one of them, then try again.")
        }
    }

    struct ContainsDownloads: LocalizedError {
        var errorDescription: String? {
            String(localized: "This folder contains the app's Downloads folder. Choose a file or folder inside it instead.")
        }
    }

    /// Returns `source` itself when it is already inside `downloads`, otherwise a new copy there.
    /// Never replaces an existing item.
    @concurrent
    static func prepare(_ source: URL, in downloads: URL) async throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: downloads, withIntermediateDirectories: true)

        // Files hands back /private/var paths for the same folder the app sees as /var.
        let sourcePath = source.resolvingSymlinksInPath().path
        let downloadsPath = downloads.resolvingSymlinksInPath().path
        if sourcePath.hasPrefix(downloadsPath + "/") {
            return source
        }
        // Copying a folder into itself would never finish.
        guard !(downloadsPath + "/").hasPrefix(sourcePath + "/") else { throw ContainsDownloads() }

        let destination = downloads.appendingPathComponent(source.lastPathComponent)
        guard !fileManager.fileExists(atPath: destination.path) else {
            throw NameTaken(name: source.lastPathComponent)
        }
        do {
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
        if Task.isCancelled {
            try? fileManager.removeItem(at: destination)
            throw CancellationError()
        }
        return destination
    }
}
