import SwiftUI

struct RemoteSettingsView: View {
    @Environment(TransmissionStore.self) private var store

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
                    if let ip = store.localLANAddress() {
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
                        Text("Connect to Wi-Fi to see the address.")
                            .foregroundStyle(.secondary)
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
                        CommittedTextField("127.0.0.1,192.168.*.*", text: $store.editableSettings.rpcWhitelist)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } footer: {
                    if store.settings.rpcWhitelistEnabled && allowsOnlyThisDevice {
                        Text("Only this device is allowed now. Add the addresses of your other devices, such as 192.168.1.*.")
                    }
                }
            }
        }
        .settingsPageTitle(.remote)
    }

    /// The Mac app's default, and this app's until build 7. On iOS there is nothing on the device to connect from.
    private var allowsOnlyThisDevice: Bool {
        store.settings.rpcWhitelist
            .split { $0 == "," || $0 == ";" || $0.isWhitespace }
            .allSatisfy { $0.hasPrefix("127.") || $0 == "::1" }
    }
}
