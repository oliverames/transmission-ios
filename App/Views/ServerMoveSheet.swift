import SwiftUI

/// Moves transfers to a folder of the server, which only the server can look into.
struct ServerMoveSheet: View {
    let request: MoveRequest

    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var problem: String?
    @State private var isMoving = false
    @State private var moveTask: Task<Void, Never>?

    private var items: [TorrentItem] { store.torrents.filter { request.ids.contains($0.id) } }

    private var trimmedFolder: String { folder.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var hasValidPath: Bool {
        trimmedFolder.hasPrefix("/")
            || (trimmedFolder.count >= 3 && trimmedFolder.first?.isLetter == true && trimmedFolder.dropFirst().hasPrefix(":"))
    }

    private var isInPlace: Bool { items.allSatisfy { $0.downloadDir == trimmedFolder } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("/path/to/folder", text: $folder, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.callout, design: .monospaced))
                        .disabled(isMoving)
                } header: {
                    Text("Folder on the Server")
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(TransmissionTheme.errorText)
                    } else {
                        Text("Enter its full path. The server makes the folder if there is none.")
                    }
                }

                if !store.foldersOnServer.isEmpty {
                    Section("In Use") {
                        ForEach(store.foldersOnServer, id: \.self) { path in
                            Button { folder = path } label: {
                                HStack {
                                    Text(path)
                                    Spacer()
                                    if trimmedFolder == path {
                                        Image(systemName: "checkmark").foregroundStyle(TransmissionTheme.actionTint)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                            .disabled(isMoving)
                            .accessibilityAddTraits(trimmedFolder == path ? .isSelected : [])
                        }
                    }
                }
            }
            .navigationTitle(items.count == 1 ? "Move Data File" : "Move \(items.count) Transfers")
            .sheetTitleBar()
            .interactiveDismissDisabled(isMoving)
            .toolbar {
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
                            .disabled(items.isEmpty || !hasValidPath || isInPlace)
                    }
                }
            }
            .onAppear { folder = items.first?.downloadDir ?? "" }
            .onDisappear { moveTask?.cancel() }
            .onChange(of: folder) {
                problem = nil
                // Return ends typing, although the field has several lines.
                if folder.contains("\n") { folder.replace("\n", with: "") }
            }
        }
    }

    private func move() {
        let target = trimmedFolder
        isMoving = true
        moveTask?.cancel()
        moveTask = Task {
            do {
                try await store.moveOnServer(request.ids, to: target)
                guard !Task.isCancelled else { return }
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
            }
            isMoving = false
        }
    }
}
