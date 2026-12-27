import SwiftUI

struct TransfersSettingsView: View {
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        @Bindable var store = store

        Form {
            Section("Adding") {
                Toggle("Show Add Options Sheet", isOn: $store.showAddOptionsSheet)
                Toggle("Start Added Transfers Automatically", isOn: $store.editableSettings.startAddedTorrents)
                Toggle("Delete .torrent File After Adding", isOn: $store.trashSourceTorrentAfterAdd)
            }

            Section {
                LabeledContent("Kept In", value: "Transmission / Downloads")
                CopyFolderMenu(folder: $store.defaultCopyFolder)
            } header: {
                Text("Where Downloads Go")
            } footer: {
                Text("Open this folder in the Files app under On My \(UIDevice.current.model). If you choose another folder, new downloads are also copied there when they finish. The original stays, so Transmission can keep seeding it. You can change the folder for each download when you add it.")
            }

            Section {
                Toggle("Append .part to Incomplete Files", isOn: $store.editableSettings.renamePartialFiles)
                Toggle("Use Incomplete Folder", isOn: $store.editableSettings.incompleteDirEnabled)
                Toggle("Verify Data on Completion", isOn: $store.editableSettings.verifyOnCompletion)
            }

            Section("Queues") {
                Toggle("Download Queue Limit", isOn: $store.editableSettings.downloadQueueEnabled)
                if store.settings.downloadQueueEnabled {
                    Stepper("Max Active Downloads: \(store.settings.downloadQueueSize)", value: $store.editableSettings.downloadQueueSize, in: 1...50)
                }

                Toggle("Seed Queue Limit", isOn: $store.editableSettings.seedQueueEnabled)
                if store.settings.seedQueueEnabled {
                    Stepper("Max Active Seeds: \(store.settings.seedQueueSize)", value: $store.editableSettings.seedQueueSize, in: 1...50)
                }

                Toggle("Ignore Stalled Transfers in Queue", isOn: $store.editableSettings.queueStalledEnabled)
                if store.settings.queueStalledEnabled {
                    Stepper("Stalled After: \(store.settings.queueStalledMinutes) min", value: $store.editableSettings.queueStalledMinutes, in: 1...240, step: 5)
                }
            }

            Section("Seeding") {
                Toggle("Stop Seeding at Ratio", isOn: $store.editableSettings.ratioLimited)
                if store.settings.ratioLimited {
                    Stepper(String(format: "Default Ratio: %.2f", store.settings.ratioLimit), value: $store.editableSettings.ratioLimit, in: 0.1...50.0, step: 0.25)
                }

                Toggle("Stop Seeding if Idle", isOn: $store.editableSettings.idleLimited)
                if store.settings.idleLimited {
                    Stepper("Idle Limit: \(store.settings.idleLimitMinutes) min", value: $store.editableSettings.idleLimitMinutes, in: 1...10_080, step: 5)
                }

                Toggle("Remove Transfer When Finished Seeding", isOn: $store.removeWhenFinishedSeedingDefault)
            }

            Section {
                CommittedTextField("One tracker URL per line", text: $store.editableSettings.defaultTrackers, axis: .vertical)
                    .lineLimit(2...5)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.callout, design: .monospaced))
            } header: {
                Text("Default Public Trackers")
            } footer: {
                Text("Added to every new public transfer.")
            }
        }
        .settingsPageTitle(.transfers)
    }
}
