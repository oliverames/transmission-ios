import SwiftUI

struct PeersSettingsView: View {
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        @Bindable var store = store

        Form {
            Section("Connections") {
                Stepper("Global Peer Limit: \(store.settings.peerLimitGlobal)", value: $store.editableSettings.peerLimitGlobal, in: 10...2000, step: 10)
                Stepper("Per-Torrent Peer Limit: \(store.settings.peerLimitPerTorrent)", value: $store.editableSettings.peerLimitPerTorrent, in: 5...500, step: 5)
            }

            Section {
                Toggle("Distributed Hash Table (DHT)", isOn: $store.editableSettings.dhtEnabled)
                Toggle("Peer Exchange (PEX)", isOn: $store.editableSettings.pexEnabled)
                if store.isServer {
                    Toggle("Local Peer Discovery (LPD)", isOn: $store.editableSettings.lpdEnabled)
                }
            } header: {
                Text("Finding Peers")
            } footer: {
                Text(store.isServer ? "Ways to find peers without a tracker. Private transfers never use them." : "Ways to find peers without a tracker. Private transfers never use them. Local Peer Discovery is not offered, because iOS lets only apps with Apple's permission search the network that way.")
            }

            Section {
                Picker("Encryption", selection: $store.editableSettings.encryptionMode) {
                    Text("Allow Unencrypted").tag(0)
                    Text("Prefer Encrypted").tag(1)
                    Text("Require Encrypted").tag(2)
                }
            }

            Section {
                Toggle("Enable IP Blocklist", isOn: $store.editableSettings.blocklistEnabled)
                CommittedTextField(String(localized: "Blocklist URL (.gz or .txt)"), text: $store.editableSettings.blocklistURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if store.settings.blocklistURL.isEmpty {
                    Button("Use a Free Public List") {
                        store.editableSettings.blocklistURL = TransmissionStore.knownBlocklist
                        store.editableSettings.blocklistEnabled = true
                        Task { await store.updateBlocklist() }
                    }
                }
                LabeledContent("Rules", value: store.settings.blocklistRuleCount.formatted())
                if !store.isServer {
                    Toggle("Update Weekly", isOn: $store.updatesBlocklistWeekly)
                        .disabled(!store.settings.blocklistEnabled)
                }
                if let date = store.blocklistUpdatedAt {
                    LabeledContent("Last Updated", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                Button {
                    Task { await store.updateBlocklist() }
                } label: {
                    if store.isUpdatingBlocklist {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Updating Blocklist…")
                        }
                    } else {
                        Text("Update Blocklist")
                    }
                }
                .disabled(store.isUpdatingBlocklist || store.settings.blocklistURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text("Blocklist")
            } footer: {
                if let status = store.blocklistUpdateStatus {
                    Text(status)
                }
            }
        }
        .settingsPageTitle(.peers)
    }
}
