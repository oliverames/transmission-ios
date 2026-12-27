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
                if let ip = store.localLANAddress() {
                    let address = "http://\(ip):\(store.settings.rpcPort)/transmission/web/"
                    Section("Web Interface") {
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
                    }
                }

                Section {
                    Toggle("Require Authentication", isOn: $store.editableSettings.rpcAuthEnabled)
                    if store.settings.rpcAuthEnabled {
                        CommittedTextField("Username", text: $store.editableSettings.rpcUsername)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        CommittedTextField("New Password (leave blank to keep)", text: $store.editableSettings.rpcPassword, isSecure: true)
                    }
                }

                Section {
                    Toggle("Only Allow Whitelisted IPs", isOn: $store.editableSettings.rpcWhitelistEnabled)
                    if store.settings.rpcWhitelistEnabled {
                        CommittedTextField("127.0.0.1,192.168.*.*", text: $store.editableSettings.rpcWhitelist)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
            }
        }
        .settingsPageTitle(.remote)
    }
}
