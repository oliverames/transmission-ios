import SwiftUI

/// The commands for one transfer, in the order of the Mac app's menu. An open menu starts over whenever its content
/// is built again, so it depends only on what rarely changes, and a command that can't be used now is disabled
/// instead of missing.
struct TransferMenu: View, Equatable {
    struct State: Equatable {
        let id: Int
        let isActive: Bool
        let canResumeNow: Bool
        let canAskTracker: Bool
        let isComplete: Bool
        let hasMetadata: Bool
        let isChecking: Bool
        let priority: TorrentPriorityLevel
        let groupID: UUID?
        let groups: [TransferGroup]
    }

    let state: State
    let rename: (TorrentItem) -> Void
    let remove: (TorrentItem) -> Void

    @Environment(TransmissionStore.self) private var store
    @Environment(\.openURL) private var openURL

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.state == rhs.state }

    /// Looked up when a command is chosen, because the menu itself must not follow the transfer.
    private var item: TorrentItem? { store.torrents.first { $0.id == state.id } }

    var body: some View {
        Button(state.isActive ? "Pause" : "Resume", systemImage: state.isActive ? "pause.fill" : "play.fill") {
            if let item { withAnimation(.snappy) { store.togglePlayPause(item) } }
        }

        Button("Show in Files", systemImage: "folder") {
            if let item, let url = store.filesAppURL(for: item) { openURL(url) }
        }
        .disabled(!state.hasMetadata)

        Divider()

        Button("Move Data File To…", systemImage: "arrow.right.doc.on.clipboard") { store.requestMove([state.id]) }
            .disabled(state.isChecking)
        Button("Rename File…", systemImage: "pencil") { if let item { rename(item) } }

        if !state.groups.isEmpty {
            Menu("Group", systemImage: "tag") {
                MenuChoice("None", isSelected: state.groupID == nil) { setGroup(nil) }
                ForEach(state.groups) { group in
                    MenuChoice(group.name, color: group.colorPreset.color, isSelected: state.groupID == group.id) {
                        setGroup(group.id)
                    }
                }
            }
        }

        Menu("More", systemImage: "ellipsis") {
            Button("Resume Right Away", systemImage: "bolt.fill") { store.startTorrentNow(state.id) }
                .disabled(!state.canResumeNow)
            Button("Update Tracker", systemImage: "antenna.radiowaves.left.and.right") { store.reannounceTorrent(state.id) }
                .disabled(!state.canAskTracker)
            Button("Verify Local Data", systemImage: "checkmark.shield") { store.verifyTorrent(state.id) }
                .disabled(state.isChecking || !state.hasMetadata)

            Menu("Priority", systemImage: "arrow.up.arrow.down") {
                ForEach(TorrentPriorityLevel.allCases) { level in
                    MenuChoice(level.label, isSelected: state.priority == level) { store.setPriority(level, for: state.id) }
                }
            }

            Divider()

            Button("Copy to Another Folder…", systemImage: "folder.badge.plus") {
                if let item { store.saveToFiles(item) }
            }
            .disabled(!state.isComplete)
            if let url = store.torrentFileURL(for: state.id) {
                ShareLink(item: url) { Label("Share Torrent File", systemImage: "square.and.arrow.up") }
            }
            Button("Copy Magnet Link", systemImage: "link") {
                UIPasteboard.general.string = store.magnetLink(for: state.id)
            }
        }

        Divider()

        Button("Remove…", systemImage: "trash", role: .destructive) { if let item { remove(item) } }
    }

    private func setGroup(_ id: UUID?) {
        if let item { store.setGroup(id, for: item) }
    }
}

extension TransmissionStore {
    /// What to ask before removing these. It looks for their copies first, so it says only what is true now.
    func removalRequest(for items: [TorrentItem]) async -> RemovalRequest? {
        RemovalRequest(items, in: downloadFolders, adopted: existingFiles.adopted, copiedTo: await placeOfCopies(of: items))
    }

    func menuState(for item: TorrentItem) -> TransferMenu.State {
        let isChecking = item.status == .checking || item.status == .checkWait
        return .init(
            id: item.id, isActive: item.status.isActive,
            canResumeNow: [.downloadWait, .seedWait, .stopped].contains(item.status),
            canAskTracker: item.canManualAnnounce, isComplete: item.isComplete, hasMetadata: item.hasMetadata,
            isChecking: isChecking, priority: item.priority, groupID: group(for: item)?.id, groups: groups
        )
    }
}

/// What the Remove question is about. It keeps what was true when it opened, so its words don't change while it is read.
struct RemovalRequest: Identifiable, Equatable {
    let ids: [Int]
    let name: String
    let bytes: UInt64
    let isOneFile: Bool
    let needsLinkToContinue: Bool
    /// How many of them took over files that were there before.
    let adoptedCount: Int
    let folder: String
    /// Where a complete copy of all of them is, so Transmission's own files are not needed anymore.
    let copiedTo: String?
    var id: [Int] { ids }

    init?(_ items: [TorrentItem], in folders: DownloadFolders, adopted: Set<String> = [], copiedTo: String? = nil) {
        guard let first = items.first else { return nil }
        ids = items.map(\.id)
        name = items.count == 1 ? "\"\(first.name)\"" : "\(items.count) transfers"
        bytes = items.reduce(0) { $0 + $1.haveValid + $1.haveUnchecked }
        isOneFile = items.count == 1 && first.fileCount <= 1
        let places = Set(items.map { folders.path(of: $0.currentDir) ?? "" })
        folder = DownloadFolders.shown(places.count == 1 ? places.first ?? "" : "")
        needsLinkToContinue = items.contains { !$0.isComplete }
        adoptedCount = items.count { adopted.contains($0.hashString) }
        self.copiedTo = copiedTo
    }

    private var files: String { isOneFile ? "File" : "Files" }

    var deleteTitle: String {
        copiedTo == nil
            ? "Remove and Delete \(files) (\(TRFormat.bytes(bytes)))"
            : "Remove and Delete Transmission's \(files) (\(TRFormat.bytes(bytes)))"
    }

    var keepTitle: String { bytes > 0 ? "Remove From List, Keep \(files)" : "Remove From List" }

    var message: String {
        let isOne = ids.count == 1
        var text = ""
        if let copiedTo, bytes > 0 {
            text = "\(isOne ? "It was" : "They were") copied to \(copiedTo), and \(isOne ? "that copy stays" : "those copies stay"). "
                + "You can delete Transmission's own \(isOneFile ? "file" : "files") in \(folder) to free \(TRFormat.bytes(bytes))."
        } else if bytes > 0 {
            text = "The \(isOneFile ? "file stays" : "files stay") in \(folder) unless you delete \(isOneFile ? "it" : "them") too. Deleting can't be undone."
        }
        if adoptedCount > 0 {
            text += (text.isEmpty ? "" : "\n\n") + (adoptedCount == ids.count
                ? "These files were here before \(isOne ? "this transfer" : "these transfers")."
                : "Some of these files were here before their transfer.")
        }
        if needsLinkToContinue {
            text += (text.isEmpty ? "" : "\n\n") + "Once removed, continuing the transfer will require the torrent file or magnet link."
        }
        return text
    }
}

extension View {
    /// Asks from the row or button it is attached to, so iOS points at what will be removed.
    func removalQuestion(_ request: Binding<RemovalRequest?>, onRemove: @escaping () -> Void = {}) -> some View {
        modifier(RemovalQuestion(request: request, onRemove: onRemove))
    }
}

private struct RemovalQuestion: ViewModifier {
    @Binding var request: RemovalRequest?
    let onRemove: () -> Void
    @Environment(TransmissionStore.self) private var store

    func body(content: Content) -> some View {
        content.confirmationDialog("Remove \(request?.name ?? "Transfer")?", item: $request, titleVisibility: .visible) { request in
            // With a copy elsewhere, deleting is what most people want, so it comes first.
            if request.copiedTo != nil { deleteButton(request) }
            Button(request.keepTitle) { remove(request, deletingFiles: false) }
            if request.copiedTo == nil { deleteButton(request) }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
    }

    @ViewBuilder
    private func deleteButton(_ request: RemovalRequest) -> some View {
        if request.bytes > 0 {
            Button(request.deleteTitle, role: .destructive) { remove(request, deletingFiles: true) }
        }
    }

    private func remove(_ request: RemovalRequest, deletingFiles: Bool) {
        withAnimation(.snappy) {
            for id in request.ids { store.removeTorrent(id, deleteLocalData: deletingFiles) }
            onRemove()
        }
    }
}
