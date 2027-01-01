import SwiftUI

struct StorageSettingsView: View {
    @Environment(TransmissionStore.self) private var store
    @State private var report: StorageReport?
    @State private var freeSpace: UInt64?
    @State private var asksAbout: [StorageReport.Leftover] = []
    @State private var isDeleting = false
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                size("Finished Transfers", report?.finished)
                size("Unfinished Transfers", report?.unfinished)
                size("Leftover Files", report?.leftoverSize)
                LabeledContent("Free Space", value: freeSpace.map(TRFormat.bytes) ?? "–")
            } header: {
                Text("On This Device")
            }

            if store.finishedCopies.totalSize > 0 {
                Section {
                    size("Copies in Other Folders", store.finishedCopies.totalSize)
                } footer: {
                    Text("Copies of finished downloads in the folders you chose. A copy on this device can share its space with the download.")
                }
            }

            if let leftovers = report?.leftovers, !leftovers.isEmpty {
                Section {
                    ForEach(leftovers) { leftover in
                        LeftoverRow(leftover: leftover) { asksAbout = [leftover] }
                    }
                    if leftovers.count > 1 {
                        Button("Delete All…", role: .destructive) { asksAbout = leftovers }
                    }
                } header: {
                    Text("Leftover Files")
                } footer: {
                    Text("Files in Downloads that no transfer uses, such as those of transfers you removed from the list, and files you put there yourself.")
                }
                .disabled(isDeleting)
            }
        }
        .settingsPageTitle(.storage)
        .task { await read() }
        .refreshable { await read() }
        .confirmationDialog(
            question,
            isPresented: Binding(get: { !asksAbout.isEmpty }, set: { if !$0 { asksAbout = [] } }),
            titleVisibility: .visible,
            presenting: asksAbout
        ) { leftovers in
            Button("Delete", role: .destructive) { delete(leftovers) }
        } message: { _ in
            Text("You can't undo this.")
        }
        .alert(
            "Some files are still there",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }),
            presenting: failure
        ) { _ in
            Button("OK") {}
        } message: { names in
            Text("A transfer uses them now, or iOS did not allow deleting them: \(names)")
        }
    }

    private var question: String {
        if let only = asksAbout.first, asksAbout.count == 1 { return String(localized: "Delete “\(only.name)”?") }
        let size = TRFormat.bytes(asksAbout.reduce(0) { $0 + $1.size })
        return String(localized: "Delete \(asksAbout.count) items (\(size))?")
    }

    private func size(_ title: LocalizedStringKey, _ bytes: UInt64?) -> some View {
        LabeledContent(title) {
            if let bytes {
                Text(TRFormat.bytes(bytes)).monospacedDigit()
            } else {
                ProgressView()
            }
        }
    }

    private func read() async {
        let folders = store.downloadFolders
        async let space = Task.detached(priority: .utility) { folders.freeSpace }.value
        let new = await store.storageReport()
        let currentSpace = await space
        if !Task.isCancelled {
            report = new
            freeSpace = currentSpace
        }
    }

    private func delete(_ leftovers: [StorageReport.Leftover]) {
        isDeleting = true
        Task {
            let remaining = await store.deleteLeftovers(leftovers)
            await read()
            isDeleting = false
            if !remaining.isEmpty { failure = remaining.prefix(5).formatted() }
        }
    }
}

private struct LeftoverRow: View {
    let leftover: StorageReport.Leftover
    let delete: () -> Void
    @ScaledMetric(relativeTo: .body) private var iconWidth = 26.0

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: leftover.isFolder ? "folder.fill" : "doc.fill")
                .foregroundStyle(.secondary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(leftover.name)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button("Delete “\(leftover.name)”", systemImage: "trash", role: .destructive, action: delete)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .tint(.red)
        }
    }

    private var detail: String {
        let size = TRFormat.bytes(leftover.size)
        guard let folder = leftover.folder, folder != StorageScan.incompleteFolder else { return size }
        return "\(size) · \(folder)"
    }
}
