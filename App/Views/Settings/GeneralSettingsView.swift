import SwiftUI

struct GeneralSettingsView: View {
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        @Bindable var store = store

        Form {
            Section {
                Toggle("Background Downloads", isOn: $store.backgroundDownloadsEnabled)
            } footer: {
                Text("Keeps downloading for a while after you leave the app.")
            }

            Section {
                Toggle("Live Activities", isOn: $store.liveActivitiesEnabled)
            } footer: {
                Text("Shows download progress on the Lock Screen and in the Dynamic Island.")
            }

            Section("Notifications") {
                Toggle("Download Complete Notifications", isOn: $store.completionNotificationsEnabled)
                Toggle("Badge App Icon with Active Downloads", isOn: $store.badgeIconWithActiveCount)
            }

            Section("Transfer List") {
                Picker("Row Style", selection: $store.rowStyle) {
                    ForEach(TransferRowStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                Toggle("Show Pieces Bar", isOn: $store.showPiecesBarInList)
            }
        }
        .settingsPageTitle(.general)
    }
}
