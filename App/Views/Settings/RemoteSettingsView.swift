import SwiftUI

struct RemoteSettingsView: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var isAddingIP = false
    @State private var newIPText = ""
    @State private var ipValidationError: String?
    @State private var lanAddress: String?

    private var whitelistEntries: [String] {
        Self.parseWhitelist(store.settings.rpcWhitelist)
    }

    var body: some View {
        @Bindable var store = store

        Form {
            Section {
                Toggle("Enable Remote Access", isOn: $store.editableSettings.rpcEnabled)
                if store.settings.rpcEnabled {
                    LabeledContent("Listening Port") {
                        CommittedPortField("9091", port: $store.editableSettings.rpcPort)
                    }
                }
            } footer: {
                Text("Controls Transmission on this device from a web browser or Transmission Remote on your local network.")
            }

            if store.settings.rpcEnabled {
                Section {
                    Toggle("Require Authentication", isOn: $store.editableSettings.rpcAuthEnabled)
                    if store.settings.rpcAuthEnabled {
                        CommittedTextField(String(localized: "Username"), text: $store.editableSettings.rpcUsername)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        CommittedTextField(String(localized: "New Password (leave blank to keep)"), text: $store.editableSettings.rpcPassword, isSecure: true)
                    } else {
                        Label(
                            store.settings.rpcWhitelistEnabled
                                ? "The addresses allowed below can control Transmission without a password."
                                : "Anyone on your network can control Transmission, because it asks for no password.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                    }
                }

                Section {
                    if let ip = lanAddress {
                        let address = "http://\(ip):\(store.settings.rpcPort)/transmission/web/"
                        HStack {
                            Text(address)
                                .font(.system(.callout, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Copy Web Interface Address", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = address
                            }
                            .labelStyle(.iconOnly)
                        }
                    } else {
                        Text("Connect to Wi-Fi to see the network address.")
                            .foregroundStyle(.secondary)
                    }

                    Button("Launch Web Interface", systemImage: "safari") {
                        let prefersLoopback = !store.settings.rpcWhitelistEnabled
                            || allowsOnlyThisDevice
                            || whitelistEntries.contains("127.0.0.1")
                        let host = prefersLoopback ? "127.0.0.1" : (lanAddress ?? store.localLANAddress() ?? "127.0.0.1")
                        if let url = URL(string: "http://\(host):\(store.settings.rpcPort)/transmission/web/") {
                            openURL(url)
                        }
                    }

                    Toggle("Announce With Bonjour", isOn: $store.announcesWebInterface)
                } header: {
                    Text("Web Interface")
                } footer: {
                    Text("Bonjour lets other devices on your network find the web interface by name.")
                }

                Section {
                    Toggle("Only Allow Whitelisted IPs", isOn: $store.editableSettings.rpcWhitelistEnabled)
                    if store.settings.rpcWhitelistEnabled {
                        ForEach(whitelistEntries, id: \.self) { entry in
                            Text(entry)
                                .font(.system(.callout, design: .monospaced))
                        }
                        .onDelete { offsets in
                            var updated = whitelistEntries
                            updated.remove(atOffsets: offsets)
                            store.editableSettings.rpcWhitelist = updated.joined(separator: ",")
                        }

                        Button("Add IP Address…", systemImage: "plus.circle") {
                            newIPText = ""
                            ipValidationError = nil
                            isAddingIP = true
                        }
                    }
                } header: {
                    Text("Allowed IP Addresses")
                } footer: {
                    if store.settings.rpcWhitelistEnabled && whitelistEntries.isEmpty {
                        Text("No IP addresses are allowed, so all remote connections are blocked.")
                    } else if store.settings.rpcWhitelistEnabled && allowsOnlyThisDevice {
                        Text("Only this device is allowed now. Add the addresses of your other devices, such as 192.168.1.*.")
                    } else if store.settings.rpcWhitelistEnabled {
                        Text("IPv4 addresses may include * wildcards (for example 192.168.*.*). Swipe to remove an entry.")
                    }
                }
            }
        }
        .settingsPageTitle(.remote)
        .task(id: store.settings.rpcEnabled) {
            lanAddress = store.localLANAddress()
        }
        .alert("Add IP Address", isPresented: $isAddingIP) {
            TextField("192.168.1.*", text: $newIPText)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Add") {
                addWhitelistEntry()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter an IPv4 address (may include * wildcards) or ::1.")
        }
        .alert("Invalid IP Address", item: $ipValidationError) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
    }

    private func addWhitelistEntry() {
        guard let normalized = Self.validatedWhitelistEntry(newIPText) else {
            ipValidationError = String(localized: "Enter four dot-separated numbers from 0 to 255 or * wildcards (for example 192.168.*.*), or ::1.")
            return
        }
        var entries = whitelistEntries
        guard !entries.contains(normalized) else { return }
        entries.append(normalized)
        entries.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        store.editableSettings.rpcWhitelist = entries.joined(separator: ",")
    }

    nonisolated static func parseWhitelist(_ raw: String) -> [String] {
        var seen: Set<String> = []
        return raw.split { $0 == "," || $0 == ";" || $0.isWhitespace }
            .map(String.init)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Normalizes and validates an IPv4 wildcard entry (matching Mac PrefsController) or IPv6 loopback `::1`.
    nonisolated static func validatedWhitelistEntry(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "::1" { return "::1" }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var normalized: [String] = []
        for part in parts {
            if part == "*" {
                normalized.append("*")
            } else if let value = Int(part), (0...255).contains(value), part.allSatisfy(\.isNumber) {
                normalized.append(String(value))
            } else {
                return nil
            }
        }
        return normalized.joined(separator: ".")
    }

    /// The Mac app's default, and this app's until build 7. On iOS there is nothing on the device to connect from.
    private var allowsOnlyThisDevice: Bool {
        !whitelistEntries.isEmpty && whitelistEntries.allSatisfy { $0.hasPrefix("127.") || $0 == "::1" }
    }
}
