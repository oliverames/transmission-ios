import SafariServices
import SwiftUI

struct GeneralSettingsView: View {
    @Environment(TransmissionStore.self) private var store

    private static let safariExtension = (Bundle.main.bundleIdentifier ?? "") + ".safari"

    var body: some View {
        @Bindable var store = store

        Form {
            if !store.isServer { deviceSections }

            Section {
                Button("Set Up in Safari") {
                    Task {
                        do {
                            try await SFSafariSettings.openExtensionsSettings(forIdentifiers: [Self.safariExtension])
                        } catch {
                            store.activeAlertMessage = String(localized: "Open the Settings app, then go to Apps, Safari and Extensions.")
                        }
                    }
                }
            } header: {
                Text("Safari Extension")
            } footer: {
                Text("Opens links to torrent files in Transmission and lists the torrents on a page. It works on the websites you allow, and what it reads stays on this device.")
            }

            if UIApplication.shared.supportsAlternateIcons {
                Section {
                    NavigationLink("App Icon") { AppIconSettingsView() }
                }
            }

            Section("Transfer List") {
                Picker("Row Style", selection: $store.rowStyle) {
                    ForEach(TransferRowStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                Toggle("Show Pieces Bar", isOn: $store.showPiecesBarInList)
            }
        }
        .settingsPageTitle(.general)
    }

    @ViewBuilder
    private var deviceSections: some View {
        @Bindable var store = store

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
    }
}
