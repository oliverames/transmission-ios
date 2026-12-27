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
            } footer: {
                Text("Slows transfers down when other apps need the connection.")
            }

            Section {
                Toggle("Keep Screen Awake While Active", isOn: $store.keepScreenAwakeWhileActive)
            } footer: {
                Text("Stops the screen from locking while transfers are active and the app is open.")
            }
        }
        .settingsPageTitle(.network)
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
            Label("Port Open", systemImage: "checkmark.circle.fill")
                .foregroundStyle(TransmissionTheme.seedingGreen)
        case .closed:
            Label("Port Closed", systemImage: "xmark.circle.fill")
                .foregroundStyle(TransmissionTheme.errorRed)
        case .error:
            Label("Check Failed", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(TransmissionTheme.checkingYellow)
        case .unknown:
            EmptyView()
        }
    }
}
