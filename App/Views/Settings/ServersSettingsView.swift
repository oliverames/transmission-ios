import SwiftUI

struct ServersSettingsView: View {
    @Environment(Servers.self) private var servers
    @State private var edited: Server?
    @State private var removed: Server?

    var body: some View {
        Form {
            if !servers.list.isEmpty {
                Section("Show") {
                    ServerChoice()
                        .pickerStyle(.inline)
                        .labelsHidden()
                }

                Section("Servers") {
                    ForEach(servers.list) { server in
                        Button { edited = server } label: {
                            LabeledContent(server.name, value: server.shownAddress)
                        }
                        .foregroundStyle(.primary)
                        .swipeActions {
                            Button("Remove", systemImage: "trash") { removed = server }
                                .tint(.red)
                        }
                    }
                }
            }

            Section {
                Button("Add Server…") {
                    edited = Server(name: "", address: Server.address(from: "localhost")!)
                }
            } footer: {
                Text("Controls Transmission on a computer or NAS from here. Turn on remote access there first.")
            }
        }
        .sheet(item: $edited) { ServerForm(server: $0) }
        .confirmationDialog("Remove Server?", item: $removed, titleVisibility: .visible) { server in
            Button("Remove \"\(server.name)\"", role: .destructive) { withAnimation { servers.remove(server) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its transfers go on. This app forgets the address, the password, and the groups you made for it.")
        }
        .settingsPageTitle(.servers)
    }
}

/// This device, or one of the servers.
struct ServerChoice: View {
    @Environment(Servers.self) private var servers

    var body: some View {
        Picker("Show", selection: Binding(get: { servers.shownID }, set: { servers.show($0) })) {
            Label("This \(UIDevice.current.model)", systemImage: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone").tag(UUID?.none)
            ForEach(servers.list) { Label($0.name, systemImage: "server.rack").tag(Optional($0.id)) }
        }
    }
}

private struct ServerForm: View {
    let server: Server

    @Environment(Servers.self) private var servers
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var problem: String?
    @State private var connecting: Task<Void, Never>?

    private var isNew: Bool { !servers.list.contains { $0.id == server.id } }

    private var edited: Server? {
        guard let url = Server.address(from: address) else { return nil }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Server(id: server.id, name: name.isEmpty ? url.host() ?? "" : name, address: url, username: username)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("nas.local or https://example.com", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Address")
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(TransmissionTheme.errorText)
                    } else {
                        Text("Uses port 9091 unless you add another, such as nas.local:8080.")
                    }
                }

                Section {
                    TextField("Username", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                } header: {
                    Text("Sign In")
                } footer: {
                    if !password.isEmpty, edited?.isUnencrypted == true {
                        Text("This address doesn't use HTTPS, so others on the network could read the password.")
                    } else {
                        Text("Leave these empty if the server asks for no password.")
                    }
                }

                Section("Name") {
                    TextField(edited?.name ?? String(localized: "Optional"), text: $name)
                }
            }
            .disabled(connecting != nil)
            .navigationTitle(isNew ? "Add Server" : "Edit Server")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                        .tint(TransmissionTheme.glassTint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if connecting != nil {
                        ProgressView().accessibilityLabel("Connecting")
                    } else {
                        Button("Save", systemImage: "checkmark", role: .confirm, action: save)
                            .tint(TransmissionTheme.glassTint)
                            .disabled(edited == nil)
                    }
                }
            }
        }
        .onAppear {
            guard !isNew else { return }
            name = server.name
            address = server.address.absoluteString
            username = server.username
            password = servers.password(of: server)
        }
        .onDisappear { connecting?.cancel() }
        .onChange(of: [address, username, password]) { problem = nil }
    }

    /// Saves only what works, so a wrong address or password is noticed here.
    private func save() {
        guard let edited else { return }
        let isNew = isNew
        connecting = Task {
            do {
                try await ServerConnection(address: edited.address, username: edited.username, password: password).call("session_get")
                guard !Task.isCancelled else { return }
                try servers.save(edited, password: password)
                dismiss()
                if isNew { servers.show(edited.id) }
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
                AccessibilityNotification.Announcement(error.localizedDescription).post()
            }
            connecting = nil
        }
    }
}
