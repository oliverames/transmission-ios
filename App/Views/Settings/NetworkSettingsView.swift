import SwiftUI

struct NetworkSettingsView: View {
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        @Bindable var store = store

        Form {
            Section {
                LabeledContent("Listening Port") {
                    CommittedPortField("51413", port: $store.editableSettings.peerPort)
                }
                Button {
                    Task { await store.checkPeerPortOpen() }
                } label: {
                    LabeledContent("Test Port") { portStatus }
                }
                .disabled(store.portCheckStatus == .checking)
                Button("Randomize Port") { store.randomizePeerPort() }
                Toggle("Randomize Port on Launch", isOn: $store.editableSettings.peerPortRandomOnStart)
            } header: {
                Text("Port")
            }

            Section {
                Toggle("Automatic Port Mapping", isOn: $store.editableSettings.portForwardingEnabled)
            } footer: {
                Text("Asks your router to open the port, using UPnP or NAT-PMP.")
            }

            Section {
                Toggle("Micro Transport Protocol (µTP)", isOn: $store.editableSettings.utpEnabled)
                if store.settings.utpEnabled, !store.isServer {
                    Picker("Try First", selection: $store.editableSettings.prefersTCP) {
                        Text("µTP").tag(false)
                        Text("TCP").tag(true)
                    }
                }
            } footer: {
                Text(store.isServer ? "µTP slows transfers down when other apps need the connection." : "µTP slows transfers down when other apps need the connection. Try TCP first if transfers are slow on a network that holds µTP back.")
            }

            if !store.isServer { deviceSections }
        }
        .settingsPageTitle(.network)
        .task(id: "\(store.settings.peerPort)-\(store.settings.portForwardingEnabled)-\(store.hasReachedServer)") {
            guard !store.isServer || store.hasReachedServer else { return }
            // Brief settle delay when port or UPnP mapping changes, matching Mac PrefsController.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await store.checkPeerPortOpen()
        }
    }

    @ViewBuilder
    private var deviceSections: some View {
        @Bindable var store = store

        Section {
            ForEach(UsageRules.Condition.adjustable) { condition in
                Picker(condition.title, selection: $store.usageRules[condition]) {
                    ForEach(UsageRules.Action.allCases) { Text($0.title).tag($0) }
                }
            }
        } header: {
            Text("Saving Data and Battery")
        } footer: {
            Text("Slow Down uses the speeds of Speed Limit Mode. Transfers go back to normal by themselves, and you can always resume one by hand.")
        }

        Section {
            Toggle("Only Transfer With a VPN", isOn: $store.usageRules.requiresVPN)
        } header: {
            Text("VPN")
        } footer: {
            Text("Pauses every transfer while no VPN is connected. This is a safeguard and not a guarantee, because a little data can still be sent when a VPN stops, such as a last message to trackers. iCloud Private Relay is not a VPN.")
        }

        Section {
            Toggle("Keep Screen Awake While Active", isOn: $store.keepScreenAwakeWhileActive)
        } footer: {
            Text("Stops the screen from locking while transfers are active and the app is open.")
        }
    }

    @ViewBuilder
    private var portStatus: some View {
        switch store.portCheckStatus {
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking…")
            }
        case .open:
            portResult("Port Open", icon: "checkmark.circle.fill", color: TransmissionTheme.seedingText)
        case .closed:
            portResult("Port Closed", icon: "xmark.circle.fill", color: TransmissionTheme.errorText)
        case .error:
            portResult("Check Failed", icon: "exclamationmark.triangle.fill", color: TransmissionTheme.checkingText)
        case .unknown:
            EmptyView()
        }
    }

    /// Not a Label, which takes its size from a form's rows and stretches this one.
    private func portResult(_ text: LocalizedStringKey, icon: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).accessibilityHidden(true)
            Text(text)
        }
        .foregroundStyle(color)
    }
}
