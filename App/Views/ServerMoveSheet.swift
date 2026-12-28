import SwiftUI

/// Moves transfers to a folder of the server, which only the server can look into.
struct ServerMoveSheet: View {
    let request: MoveRequest

    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var problem: String?
    @State private var isMoving = false

    private var items: [TorrentItem] { store.torrents.filter { request.ids.contains($0.id) } }

    private var isInPlace: Bool { items.allSatisfy { $0.downloadDir == folder } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("/path/to/folder", text: $folder, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.callout, design: .monospaced))
                } header: {
                    Text("Folder on the Server")
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(TransmissionTheme.errorText)
                    } else {
                        Text("Enter its full path. The server makes the folder if there is none.")
                    }
                }

                Section("In Use") {
                    ForEach(store.foldersOnServer, id: \.self) { path in
                        Button { folder = path } label: {
                            HStack {
                                Text(path)
                                Spacer()
                                if folder == path {
                                    Image(systemName: "checkmark").foregroundStyle(TransmissionTheme.actionTint)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(folder == path ? .isSelected : [])
                    }
                }
            }
            .navigationTitle(items.count == 1 ? "Move Data File" : "Move \(items.count) Transfers")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                        .tint(TransmissionTheme.glassTint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move", systemImage: "checkmark", role: .confirm, action: move)
                        .tint(TransmissionTheme.glassTint)
                        .disabled(isMoving || !folder.hasPrefix("/") && !folder.contains(":") || isInPlace)
                }
            }
            .onAppear { folder = items.first?.downloadDir ?? "" }
            .onChange(of: folder) {
                problem = nil
                // Return ends typing, although the field has several lines.
                if folder.contains("\n") { folder.replace("\n", with: "") }
            }
        }
    }

    private func move() {
        isMoving = true
        Task {
            do {
                try await store.moveOnServer(request.ids, to: folder.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
            } catch {
                problem = error.localizedDescription
            }
            isMoving = false
        }
    }
}
