import SwiftUI

struct TransfersSettingsView: View {
    @Environment(TransmissionStore.self) private var store
    @State private var isAddingTrackers = false
    @State private var isChoosingWatchFolder = false
    @State private var watchFolderError: String?

    private static let gigabyte: UInt64 = 1_000_000_000

    private var incompleteFolderBinding: Binding<String?> {
        Binding(
            get: { store.incompleteSubfolder },
            set: { store.setIncompleteSubfolder($0) }
        )
    }

    var body: some View {
        @Bindable var store = store

        Form {
            Section("Adding") {
                Toggle("Show Options for Torrent Files", isOn: $store.showAddOptionsSheet)
                if store.showAddOptionsSheet {
                    Toggle("Only With Several Files", isOn: $store.showAddOptionsOnlyForSeveralFiles)
                    Toggle("Only When Adding Manually", isOn: $store.showAddOptionsOnlyWhenManual)
                }
                Toggle("Show Options for Magnet Links", isOn: $store.showAddOptionsForMagnets)
                Toggle("Start Added Transfers Automatically", isOn: $store.editableSettings.startAddedTorrents)
                Toggle("Delete .torrent File After Adding", isOn: $store.trashSourceTorrentAfterAdd)
            }

            if !store.isServer {
                watchFolderSection
            }

            if store.isServer {
                Section("Where Downloads Go") {
                    CommittedTextField(String(localized: "Folder on the Server"), text: $store.editableSettings.downloadDir)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let free = store.serverFreeSpace { LabeledContent("Free Space", value: TRFormat.bytes(free)) }
                }
            } else {
                placeSections
            }

            Section {
                Toggle("Append .part to Incomplete Files", isOn: $store.editableSettings.renamePartialFiles)
                Toggle("Use Incomplete Folder", isOn: $store.editableSettings.incompleteDirEnabled)
                if store.settings.incompleteDirEnabled {
                    if store.isServer {
                        CommittedTextField(String(localized: "Incomplete Folder on the Server"), text: $store.editableSettings.incompleteDir)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        NavigationLink {
                            Form {
                                Section {
                                    Button {
                                        store.setIncompleteSubfolder(nil)
                                    } label: {
                                        HStack {
                                            Text("Default (.incomplete)")
                                            Spacer()
                                            if store.incompleteSubfolder == nil {
                                                Image(systemName: "checkmark")
                                                    .fontWeight(.semibold)
                                                    .foregroundStyle(.tint)
                                            }
                                        }
                                    }
                                    .foregroundStyle(.primary)
                                }
                                FolderChoices(selection: incompleteFolderBinding, includesRoot: false)
                            }
                            .navigationTitle("Incomplete Folder")
                            .navigationBarTitleDisplayMode(.inline)
                        } label: {
                            LabeledContent(
                                "Incomplete Folder",
                                value: store.incompleteSubfolder.map { DownloadFolders.Folder(path: $0).name }
                                    ?? String(localized: "Default (.incomplete)")
                            )
                        }
                    }
                }
                if !store.isServer { Toggle("Verify Data on Completion", isOn: $store.editableSettings.verifyOnCompletion) }
            } footer: {
                if !store.isServer { Text("Verifying checks each finished download on this device again before it seeds or is copied.") }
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
                    Stepper("Default Ratio: \(TRFormat.ratio(store.settings.ratioLimit))", value: $store.editableSettings.ratioLimit, in: 0.1...50.0, step: 0.25)
                }

                Toggle("Stop Seeding if Idle", isOn: $store.editableSettings.idleLimited)
                if store.settings.idleLimited {
                    Stepper("Idle Limit: \(store.settings.idleLimitMinutes) min", value: $store.editableSettings.idleLimitMinutes, in: 1...10_080, step: 5)
                }

                if !store.isServer { Toggle("Remove Transfer When Finished Seeding", isOn: $store.removeWhenFinishedSeedingDefault) }
            }

            Section {
                CommittedTextField(String(localized: "One tracker URL per line"), text: $store.editableSettings.defaultTrackers, axis: .vertical)
                    .lineLimit(2...5)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.callout, design: .monospaced))
                Button("Add Popular Trackers") {
                    isAddingTrackers = true
                    Task {
                        do { try await store.addKnownTrackers() } catch { store.activeAlertMessage = error.localizedDescription }
                        isAddingTrackers = false
                    }
                }
                .disabled(isAddingTrackers)
                if !store.isServer { Toggle("Update Popular Trackers Weekly", isOn: $store.updatesTrackersWeekly) }
            } header: {
                Text("Default Public Trackers")
            } footer: {
                Text("Added to every public transfer. Popular trackers come from the ngosang/trackerslist project on GitHub.")
            }
        }
        .settingsPageTitle(.transfers)
        .fileImporter(isPresented: $isChoosingWatchFolder, allowedContentTypes: [.folder]) { result in
            do {
                let url = try result.get()
                guard store.downloadFolders.path(of: url.path) == nil else {
                    watchFolderError = String(localized: "Choose a folder outside Transmission's Downloads folder, or use Transmission / Watch.")
                    return
                }
                store.watchFolderLocation = .external(try CopyFolder(url: url))
            } catch {
                watchFolderError = error.localizedDescription
            }
        }
        .alert("This Folder Can't Be Watched", item: $watchFolderError) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
    }

    @ViewBuilder
    private var watchFolderSection: some View {
        @Bindable var store = store

        Section {
            Toggle("Watch for Torrent Files", isOn: $store.watchFolderEnabled)
            if store.watchFolderEnabled {
                LabeledContent("Watched Folder") {
                    Menu {
                        Button("Transmission / Watch", systemImage: "folder") {
                            store.watchFolderLocation = .builtIn
                        }
                        Button("Choose Another Folder…", systemImage: "folder.badge.plus") {
                            isChoosingWatchFolder = true
                        }
                    } label: {
                        Text(store.watchFolderLocation.isExternal ? store.watchFolderLocation.name : "Transmission / Watch")
                    }
                }
                Button("Check Folder Now") {
                    store.scanWatchFolder()
                }
            }
        } header: {
            Text("Auto Add")
        } footer: {
            if store.watchFolderEnabled {
                if store.watchFolderLocation.isExternal {
                    Text("New .torrent files placed in \"\(store.watchFolderLocation.name)\" are added when Transmission is open.")
                } else {
                    Text("Drop .torrent files into Transmission / Watch in the Files app under On My \(UIDevice.current.model) to add them automatically.")
                }
            } else {
                Text("Automatically imports .torrent files dropped into a folder in the Files app.")
            }
        }
    }

    @ViewBuilder
    private var placeSections: some View {
        @Bindable var store = store

        Section {
            LabeledContent("Kept In", value: "Transmission / Downloads")
            CopyFolderMenu(folder: $store.defaultCopyFolder)
            StopAfterCopyToggle(folder: store.defaultCopyFolder, stops: $store.stopsSeedingAfterCopy)
        } header: {
            Text("Where Downloads Go")
        } footer: {
            if let folder = store.defaultCopyFolder {
                Text("""
                    Open this folder in the Files app under On My \(UIDevice.current.model). \
                    New downloads are also copied to "\(folder.name)" when they finish. \
                    \(StopAfterCopyToggle.explanation(stops: store.stopsSeedingAfterCopy)) \
                    You can change this for each download when you add it.
                    """, comment: "The variables are iPhone or iPad, a folder, and a sentence about seeding.")
            } else {
                Text("""
                    Open this folder in the Files app under On My \(UIDevice.current.model). \
                    If you choose another folder, new downloads are also copied there when they finish. \
                    You can change this for each download when you add it.
                    """, comment: "The variable is iPhone or iPad.")
            }
        }

        Section {
            Picker("Keep Free", selection: $store.minimumFreeSpace) {
                Text("Off").tag(UInt64(0))
                ForEach([1, 2, 5, 10, 20, 50] as [UInt64], id: \.self) { size in
                    Text(TRFormat.bytes(size * Self.gigabyte)).tag(size * Self.gigabyte)
                }
            }
        } footer: {
            Text("Pauses downloads before this device has less free space than this, and continues them when there is room again. Seeding goes on.")
        }
    }
}
