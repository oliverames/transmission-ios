import SwiftUI

/// Chooses one of the folders inside Downloads, or names a new one.
struct FolderChoices: View {
    @Binding var selection: String?
    /// Where the files are now. It is marked, and shows no difference when chosen.
    var current: String?
    /// Whether the top-level `Downloads` folder itself is listed as a choice.
    var includesRoot: Bool = true

    @Environment(TransmissionStore.self) private var store
    @State private var folders: [DownloadFolders.Folder] = []
    /// Named here, but only made when something is kept in them.
    @State private var newPaths: [String] = []
    @State private var isNaming = false
    @State private var newName = ""
    @State private var problem: String?

    var body: some View {
        Section {
            ForEach(folders) { folder in
                Button {
                    selection = folder.path
                } label: {
                    row(folder)
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(selection == folder.path ? .isSelected : [])
            }
            Button("New Folder…", systemImage: "folder.badge.plus") {
                newName = ""
                isNaming = true
            }
        } header: {
            Text("Folder")
        } footer: {
            if let selection, !selection.isEmpty {
                Text("A new folder goes inside \"\(DownloadFolders.Folder(path: selection).name)\".")
            }
        }
        .task { reload() }
        .alert("New Folder", isPresented: $isNaming) {
            TextField("Name", text: $newName)
                .autocorrectionDisabled()
            Button("Add") { addFolder() }
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It goes inside \"\(DownloadFolders.Folder(path: selection ?? "").name)\".")
        }
        .alert("This Name Can't Be Used", item: $problem) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
    }

    private func row(_ folder: DownloadFolders.Folder) -> some View {
        HStack(spacing: 12) {
            Image(systemName: folder.path.isEmpty ? "arrow.down.circle" : "folder")
                .foregroundStyle(TransmissionTheme.downloadingBlue)
                .frame(minWidth: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                if folder.path == current {
                    Text("It is here now")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if selection == folder.path {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
            }
        }
        .padding(.leading, CGFloat(max(0, folder.depth - 1)) * 20)
        .contentShape(Rectangle())
    }

    private func reload() {
        var all = store.choosableFolders()
        let known = Set(all.map(\.path))
        // A folder that was chosen earlier but has no files yet still belongs in the list.
        for path in newPaths + [selection, current].compactMap({ $0 }) where !known.contains(path) && !all.contains(where: { $0.path == path }) {
            let parent = (path as NSString).deletingLastPathComponent
            let index = all.lastIndex { $0.path == parent || $0.path.hasPrefix(parent + "/") } ?? all.count - 1
            all.insert(DownloadFolders.Folder(path: path), at: index + 1)
        }
        folders = includesRoot ? all : all.filter { !$0.path.isEmpty }
    }

    private func addFolder() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), DownloadFolders.cleaned(name) == name else {
            problem = String(localized: "A folder name can't be empty, start with a period or contain a slash.")
            return
        }
        let parent = selection ?? ""
        let path = parent.isEmpty ? name : "\(parent)/\(name)"
        if let existing = folders.first(where: { $0.path.caseInsensitiveCompare(path) == .orderedSame }) {
            selection = existing.path
            return
        }
        guard let url = store.downloadFolders.url(for: path), !FileManager.default.fileExists(atPath: url.path) else {
            problem = String(localized: "\"\(name)\" is already used by a download.")
            return
        }
        newPaths.append(path)
        selection = path
        reload()
    }
}

struct MoveToFolderSheet: View {
    let request: MoveRequest

    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private struct MoveResult: Equatable {
        let path: String
        let count: Int
        let singleName: String?
    }

    @State private var selection: String?
    @State private var isMoving = false
    @State private var movedResult: MoveResult?
    @State private var freeSpace: UInt64?
    @State private var problem: String?

    private var items: [TorrentItem] { store.torrents.filter { request.ids.contains($0.id) } }

    /// The folder all of them are in, if it is the same one.
    private var current: String? {
        let paths = Set(items.map { store.downloadFolders.path(of: $0.downloadDir) })
        return paths.count == 1 ? paths.first ?? nil : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if let movedResult {
                    result(movedResult)
                } else {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(items.count == 1 ? items[0].name : String(localized: "\(items.count) transfers"))
                                .font(.headline)
                                .lineLimit(3)
                                .truncationMode(.middle)
                            Text(location)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    } footer: {
                        if items.contains(where: { !$0.isComplete }) {
                            Text(items.count == 1
                                ? "It has not finished. What has arrived moves now, and the rest downloads into the new folder."
                                : "Some have not finished. What has arrived moves now, and the rest downloads into the new folder.")
                        }
                    }

                    FolderChoices(selection: $selection, current: current)
                        .disabled(isMoving)

                    if items.count == 1 { copySection(items[0]) }
                }
            }
            .navigationTitle(movedResult == nil ? "Move Data File To" : "Moved")
            .sheetTitleBar()
            .interactiveDismissDisabled(isMoving)
            .toolbar {
                if movedResult == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                            .tint(TransmissionTheme.glassTint)
                            .disabled(isMoving)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if isMoving {
                            ProgressView()
                                .accessibilityLabel("Moving")
                        } else {
                            Button("Move", systemImage: "checkmark", role: .confirm, action: move)
                                .tint(TransmissionTheme.glassTint)
                                .disabled(items.isEmpty || selection == nil || selection == current)
                        }
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                            .tint(TransmissionTheme.glassTint)
                    }
                }
            }
            .alert("There Was an Error Moving the Data File", item: $problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
            .sensoryFeedback(.success, trigger: movedResult) { _, new in new != nil }
        }
        .onAppear { selection = current }
        .task {
            let folders = store.downloadFolders
            freeSpace = await Task.detached(priority: .utility) { folders.freeSpace }.value
        }
    }

    private var location: String {
        guard let current else { return items.count == 1 ? String(localized: "Not in Downloads") : String(localized: "In different folders") }
        return String(localized: "Now in \(described(current))")
    }

    private func described(_ path: String) -> String { DownloadFolders.shown(path) }

    @ViewBuilder
    private func result(_ moved: MoveResult) -> some View {
        Section {
            Label {
                if let singleName = moved.singleName {
                    Text("\"\(singleName)\" is now in \(described(moved.path)).")
                } else {
                    Text("\(moved.count) transfers are now in \(described(moved.path)).")
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(TransmissionTheme.seedingGreen)
            }
            if let item = items.first, let url = store.filesAppURL(for: item, inside: false) {
                Button("Show in Files", systemImage: "arrow.up.forward.app") { openURL(url) }
            }
        }
    }

    private func copySection(_ item: TorrentItem) -> some View {
        Section {
            if item.isComplete {
                Button("Copy to Another Folder…", systemImage: "folder.badge.plus") {
                    store.copyAfterMoving = item.id
                    dismiss()
                }
            } else {
                TransferCopyOptions(hash: item.hashString)
            }
        } header: {
            Text("Outside Transmission")
        } footer: {
            let size = TRFormat.bytes(item.sizeWhenDone)
            if store.finishedCopies.stopsSeeding(item.hashString) {
                Text(StopAfterCopyToggle.explanation(stops: true))
            } else if let free = freeSpace {
                Text("""
                    Use this for iCloud Drive or another app. The original stays where it is, so seeding continues. \
                    A copy on this device needs another \(size); \(TRFormat.bytes(free)) is free.
                    """)
            } else {
                Text("""
                    Use this for iCloud Drive or another app. The original stays where it is, so seeding continues. \
                    A copy on this device needs another \(size).
                    """)
            }
        }
        .disabled(isMoving)
    }

    private func move() {
        guard let selection else { return }
        let moving = items.filter { store.downloadFolders.path(of: $0.downloadDir) != selection }
        isMoving = true
        Task {
            var problems: [String] = []
            for item in moving {
                do {
                    try await store.moveTransfer(item.id, to: selection)
                } catch {
                    problems.append(moving.count == 1 ? error.localizedDescription : "\(item.name): \(error.localizedDescription)")
                }
            }
            isMoving = false
            if problems.isEmpty {
                let snapshot = items
                let result = MoveResult(
                    path: selection,
                    count: max(snapshot.count, moving.count),
                    singleName: snapshot.count == 1 ? snapshot[0].name : (moving.count == 1 ? moving[0].name : nil)
                )
                withAnimation { movedResult = result }
            } else {
                let done = moving.count - problems.count
                if done > 0 { problems.insert(String(localized: "\(done) of \(moving.count) moved."), at: 0) }
                problem = problems.joined(separator: "\n\n")
            }
        }
    }
}

/// Renames a transfer or one of its files, and keeps a file's ending.
struct RenameAlert: ViewModifier {
    @Binding var request: RenameRequest?
    @Environment(TransmissionStore.self) private var store
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, new in
                if let new { text = new.editableName }
            }
            .alert("Rename File", item: $request) { request in
                TextField("Name", text: $text)
                    .autocorrectionDisabled()
                Button("Rename") {
                    guard let name = request.newName(from: text) else {
                        store.activeAlertMessage = String(localized: "A name can't be empty, start with a period or contain a slash.")
                        return
                    }
                    guard name != request.fullName else { return }
                    Task {
                        if let error = await store.renameTorrent(request.transferID, oldPath: request.path, newName: name) {
                            store.activeAlertMessage = String(localized: "\"\(request.fullName)\" was not renamed. \(error)")
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { request in
                if store.isServer {
                    Text(request.ending.isEmpty ? "This also renames it on the server." : "This also renames it on the server. \".\(request.ending)\" stays at the end.")
                } else if request.ending.isEmpty {
                    Text("This also renames it in the Files app.")
                } else {
                    Text("This also renames it in the Files app. \".\(request.ending)\" stays at the end.")
                }
            }
    }
}

extension View {
    /// A small title and a bar that stays while scrolling, because the sheet's action is in it.
    func sheetTitleBar() -> some View {
        navigationBarTitleDisplayMode(.inline)
            .toolbarMinimizationBehavior(.never, for: .navigationBar)
    }
}
