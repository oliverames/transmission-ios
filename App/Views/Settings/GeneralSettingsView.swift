import SafariServices
import SwiftUI
import UIKit

struct GeneralSettingsView: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var didResetAlerts = false

    private static let safariExtension = (Bundle.main.bundleIdentifier ?? "") + ".safari"

    var body: some View {
        @Bindable var store = store

        Form {
            if !store.isServer { deviceSections }

            Section {
                Picker("Confirm Removal", selection: $store.removalPromptMode) {
                    ForEach(RemovalPromptMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Button(didResetAlerts ? "Alerts Reset" : "Reset All Alerts") {
                    store.resetAllAlerts()
                    didResetAlerts = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        didResetAlerts = false
                    }
                }
                .disabled(!store.hasSuppressedAlerts && !didResetAlerts)
            } header: {
                Text("Prompts")
            } footer: {
                Text("Removing an inactive transfer without a prompt keeps its files on disk. Deleting files always asks first.")
            }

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
                Picker("Progress Bar", selection: $store.listBarStyle) {
                    ForEach(ListBarStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                Toggle("Group Transfers", isOn: $store.useGroupsInList)
                Picker("Status Metric", selection: $store.statusBarMetric) {
                    ForEach(StatusBarMetric.allCases) { metric in
                        Text(metric.title).tag(metric)
                    }
                }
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
            Toggle("Download Complete", isOn: $store.completionNotificationsEnabled)
            if store.completionNotificationsEnabled {
                Picker("Download Sound", selection: $store.downloadCompleteSound) {
                    ForEach(CompletionSound.allCases) { sound in
                        Text(sound.title).tag(sound)
                    }
                }
                .onChange(of: store.downloadCompleteSound) { _, sound in
                    SoundPreviewPlayer.shared.play(sound)
                }
            }
            Toggle("Seeding Complete", isOn: $store.seedingNotificationsEnabled)
            if store.seedingNotificationsEnabled {
                Picker("Seeding Sound", selection: $store.seedingCompleteSound) {
                    ForEach(CompletionSound.allCases) { sound in
                        Text(sound.title).tag(sound)
                    }
                }
                .onChange(of: store.seedingCompleteSound) { _, sound in
                    SoundPreviewPlayer.shared.play(sound)
                }
            }
            Toggle("Badge App Icon with Active Downloads", isOn: $store.badgeIconWithActiveCount)
            Button("Configure in Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    openURL(url)
                }
            }
        }
    }
}
