import SwiftUI

struct SettingsView: View {
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        @Bindable var store = store

        Form {
            Section {
                Toggle("Show Add Options Sheet", isOn: $store.showAddOptionsSheet)
                Toggle("Start Added Transfers Automatically", isOn: $store.editableSettings.startAddedTorrents)
                Toggle("Delete .torrent File After Adding", isOn: $store.trashSourceTorrentAfterAdd)
                Toggle("Verify Data on Completion", isOn: $store.editableSettings.verifyOnCompletion)
                Toggle("Append .part to Incomplete Files", isOn: $store.editableSettings.renamePartialFiles)
                Toggle("Use Incomplete Folder", isOn: $store.editableSettings.incompleteDirEnabled)

                LabeledContent("Files Location") {
                    Text("Transmission / Downloads")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }

                CopyFolderMenu(folder: $store.defaultCopyFolder)

                NavigationLink {
                    TransferGroupsSettingsView()
                } label: {
                    LabeledContent("Transfer Groups", value: "\(store.groups.count)")
                }
            } header: {
                Text("Transfers")
            } footer: {
                Text("Find downloads in the Files app under On My iPhone → Transmission → Downloads. Transmission downloads to and seeds from that folder. If you choose another one, it gets a copy when a transfer finishes.")
            }

            Section("Queues & Seeding") {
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
                Text("Automatically appended to all newly added public torrents.")
            }

            Section("Bandwidth & Speed Limit Mode") {
                Toggle("Global Download Limit", isOn: $store.editableSettings.downloadSpeedLimited)
                if store.settings.downloadSpeedLimited {
                    Stepper("\(store.settings.downloadSpeedLimitKBps) KB/s", value: $store.editableSettings.downloadSpeedLimitKBps, in: 10...500_000, step: 100)
                }

                Toggle("Global Upload Limit", isOn: $store.editableSettings.uploadSpeedLimited)
                if store.settings.uploadSpeedLimited {
                    Stepper("\(store.settings.uploadSpeedLimitKBps) KB/s", value: $store.editableSettings.uploadSpeedLimitKBps, in: 10...500_000, step: 50)
                }

                Toggle(isOn: $store.editableSettings.altSpeedEnabled) {
                    Label("Speed Limit Mode", systemImage: "tortoise.fill")
                }
                Stepper("Limited Download: \(store.settings.altSpeedDownKBps) KB/s", value: $store.editableSettings.altSpeedDownKBps, in: 5...100_000, step: 25)
                Stepper("Limited Upload: \(store.settings.altSpeedUpKBps) KB/s", value: $store.editableSettings.altSpeedUpKBps, in: 5...100_000, step: 25)

                Toggle("Scheduled Speed Limit Mode", isOn: $store.editableSettings.altSpeedTimeEnabled)
                if store.settings.altSpeedTimeEnabled {
                    NavigationLink {
                        AltSpeedScheduleView(draft: $store.editableSettings)
                    } label: {
                        LabeledContent("Schedule") {
                            Text("\(TRFormat.minutesOfDay(store.settings.altSpeedTimeBeginMinutes)) – \(TRFormat.minutesOfDay(store.settings.altSpeedTimeEndMinutes))")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("Peers & Network") {
                HStack {
                    Text("Listening Port")
                    Spacer()
                    CommittedPortField("51413", port: $store.editableSettings.peerPort)
                }

                HStack {
                    Button("Randomize Port") {
                        store.randomizePeerPort()
                    }
                    Spacer()
                    Button {
                        Task { await store.checkPeerPortOpen() }
                    } label: {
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
                            Text("Test Port")
                        }
                    }
                }
                // Without a style, a tap anywhere in the row presses both buttons.
                .buttonStyle(.borderless)

                Toggle("Randomize Port on Launch", isOn: $store.editableSettings.peerPortRandomOnStart)
                Toggle("Automatic Port Mapping (UPnP / NAT-PMP)", isOn: $store.editableSettings.portForwardingEnabled)

                Picker("Encryption", selection: $store.editableSettings.encryptionMode) {
                    Text("Allow Unencrypted").tag(0)
                    Text("Prefer Encrypted").tag(1)
                    Text("Require Encrypted").tag(2)
                }

                Stepper("Global Peer Limit: \(store.settings.peerLimitGlobal)", value: $store.editableSettings.peerLimitGlobal, in: 10...2000, step: 10)
                Stepper("Per-Torrent Peer Limit: \(store.settings.peerLimitPerTorrent)", value: $store.editableSettings.peerLimitPerTorrent, in: 5...500, step: 5)

                Toggle("DHT (Distributed Hash Table)", isOn: $store.editableSettings.dhtEnabled)
                Toggle("PEX (Peer Exchange)", isOn: $store.editableSettings.pexEnabled)
                Toggle("LPD (Local Peer Discovery)", isOn: $store.editableSettings.lpdEnabled)
                Toggle("µTP (Micro Transport Protocol)", isOn: $store.editableSettings.utpEnabled)
            }

            Section {
                Toggle("Enable IP Blocklist", isOn: $store.editableSettings.blocklistEnabled)
                CommittedTextField("Blocklist URL (.gz or .txt)", text: $store.editableSettings.blocklistURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack {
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

                    Spacer()

                    Text("\(store.settings.blocklistRuleCount.formatted()) rules")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if let status = store.blocklistUpdateStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Blocklist")
            }

            Section {
                Toggle("Enable Remote Web / RPC Access", isOn: $store.editableSettings.rpcEnabled)
                if store.settings.rpcEnabled {
                    HStack {
                        Text("Listening Port")
                        Spacer()
                        CommittedPortField("9091", port: $store.editableSettings.rpcPort)
                    }

                    Toggle("Require Authentication", isOn: $store.editableSettings.rpcAuthEnabled)
                    if store.settings.rpcAuthEnabled {
                        CommittedTextField("Username", text: $store.editableSettings.rpcUsername)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        CommittedTextField("New Password (leave blank to keep)", text: $store.editableSettings.rpcPassword, isSecure: true)
                    }

                    Toggle("Only Allow Whitelisted IPs", isOn: $store.editableSettings.rpcWhitelistEnabled)
                    if store.settings.rpcWhitelistEnabled {
                        CommittedTextField("127.0.0.1,192.168.*.*", text: $store.editableSettings.rpcWhitelist)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    if let ip = store.localLANAddress() {
                        let urlStr = "http://\(ip):\(store.settings.rpcPort)/transmission/web/"
                        HStack {
                            Text(urlStr)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = urlStr
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .accessibilityLabel("Copy Web Interface Address")
                        }
                    }
                }
            } header: {
                Text("Remote Access")
            } footer: {
                Text("Allows controlling Transmission on this device from a web browser or Transmission Remote on your local network.")
            }

            Section("iOS Features & Appearance") {
                Toggle("Background Downloads", isOn: $store.backgroundDownloadsEnabled)
                Toggle("Live Activities (Dynamic Island & Lock Screen)", isOn: $store.liveActivitiesEnabled)
                Toggle("Download Complete Notifications", isOn: $store.completionNotificationsEnabled)
                Toggle("Badge App Icon with Active Downloads", isOn: $store.badgeIconWithActiveCount)
                Toggle("Keep Screen Awake While Active", isOn: $store.keepScreenAwakeWhileActive)

                Picker("Transfer Row Style", selection: $store.rowStyle) {
                    ForEach(TransferRowStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }

                Toggle("Show Pieces Bar in Transfer List", isOn: $store.showPiecesBarInList)
            }

            Section("About Transmission") {
                LabeledContent("Version", value: appVersion)
                LabeledContent("Engine", value: "libtransmission \(store.transmissionLongVersion)")
                LabeledContent("License", value: "GPLv2 / GPLv3 / MIT")
            }
        }
        .navigationTitle("Settings")
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? store.transmissionVersion
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }
}

// MARK: - Deferred Fields

/// Keeps edits local until typing pauses or the field loses focus, so a half-typed address or port
/// never reaches the running session.
private struct CommittedTextField: View {
    private let title: String
    @Binding private var text: String
    private let axis: Axis
    private let isSecure: Bool

    @State private var editedText = ""
    @FocusState private var isFocused: Bool

    init(_ title: String, text: Binding<String>, axis: Axis = .horizontal, isSecure: Bool = false) {
        self.title = title
        _text = text
        self.axis = axis
        self.isSecure = isSecure
    }

    var body: some View {
        Group {
            if isSecure {
                SecureField(title, text: $editedText)
            } else {
                TextField(title, text: $editedText, axis: axis)
            }
        }
        .focused($isFocused)
        .onSubmit(commit)
        .onAppear { editedText = text }
        .onDisappear(perform: commit)
        .onChange(of: text) { _, newValue in
            if !isFocused { editedText = newValue }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                commit()
                editedText = text
            }
        }
        .task(id: editedText) {
            // A password is stored only when the field is left, not each time typing pauses.
            guard isFocused, !isSecure else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { commit() }
        }
    }

    private func commit() {
        if editedText != text { text = editedText }
    }
}

private struct CommittedPortField: View {
    private let title: String
    @Binding private var port: Int

    init(_ title: String, port: Binding<Int>) {
        self.title = title
        _port = port
    }

    var body: some View {
        CommittedTextField(title, text: Binding(
            get: { String(port) },
            set: { newValue in
                if let value = Int(newValue), (1...65_535).contains(value) { port = value }
            }
        ))
        .keyboardType(.numberPad)
        .multilineTextAlignment(.trailing)
        .frame(minWidth: 80)
        .fixedSize()
    }
}

// MARK: - Alt-Speed Schedule Editor

private struct AltSpeedScheduleView: View {
    @Binding var draft: SessionSettingsModel

    private let days: [(String, Int)] = [
        ("Sunday", 1 << 0),
        ("Monday", 1 << 1),
        ("Tuesday", 1 << 2),
        ("Wednesday", 1 << 3),
        ("Thursday", 1 << 4),
        ("Friday", 1 << 5),
        ("Saturday", 1 << 6)
    ]

    var body: some View {
        Form {
            Section("Time Window") {
                DatePicker("From", selection: minutesBinding(for: \.altSpeedTimeBeginMinutes), displayedComponents: .hourAndMinute)
                DatePicker("To", selection: minutesBinding(for: \.altSpeedTimeEndMinutes), displayedComponents: .hourAndMinute)
            }

            Section("Active Days") {
                ForEach(days, id: \.1) { day in
                    let isOn = (draft.altSpeedTimeDayMask & day.1) != 0
                    Toggle(day.0, isOn: Binding(
                        get: { isOn },
                        set: { enabled in
                            if enabled {
                                draft.altSpeedTimeDayMask |= day.1
                            } else {
                                draft.altSpeedTimeDayMask &= ~day.1
                            }
                        }
                    ))
                }
            }
        }
        .navigationTitle("Speed Limit Schedule")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func minutesBinding(for keyPath: WritableKeyPath<SessionSettingsModel, Int>) -> Binding<Date> {
        Binding(
            get: {
                let mins = draft[keyPath: keyPath]
                var comps = DateComponents()
                comps.hour = mins / 60
                comps.minute = mins % 60
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { date in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                draft[keyPath: keyPath] = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            }
        )
    }
}

// MARK: - Transfer Groups Manager (Mac GroupsPrefsController parity)

struct TransferGroupsSettingsView: View {
    @Environment(TransmissionStore.self) private var store
    @State private var editingGroup: TransferGroup? = nil

    var body: some View {
        List {
            ForEach(store.groups) { group in
                Button {
                    editingGroup = group
                } label: {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(group.colorPreset.color)
                            .frame(width: 14, height: 14)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name)
                                .foregroundStyle(.primary)
                                .fontWeight(.medium)
                            let details = groupSubtitle(group)
                            if !details.isEmpty {
                                Text(details)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
            .onDelete { offsets in
                store.groups.remove(atOffsets: offsets)
            }
            .onMove { from, to in
                store.groups.move(fromOffsets: from, toOffset: to)
            }
        }
        .navigationTitle("Transfer Groups")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                Button {
                    editingGroup = TransferGroup(name: "New Group", colorPreset: .blue)
                } label: {
                    Label("Add Group", systemImage: "plus")
                }
            }
        }
        .sheet(item: $editingGroup) { group in
            GroupEditorSheet(group: group, isNew: !store.groups.contains { $0.id == group.id }) { saved in
                if let idx = store.groups.firstIndex(where: { $0.id == saved.id }) {
                    store.groups[idx] = saved
                } else {
                    store.groups.append(saved)
                }
            }
        }
    }

    private func groupSubtitle(_ group: TransferGroup) -> String {
        var parts: [String] = []
        if group.usesCustomSubfolder, !group.customSubfolder.isEmpty {
            parts.append("Folder: \(group.customSubfolder)")
        }
        if group.usesAutoAssignRules, !group.rules.isEmpty {
            parts.append("\(group.rules.count) auto-assign \(group.rules.count == 1 ? "rule" : "rules")")
        }
        return parts.joined(separator: " • ")
    }
}

private struct GroupEditorSheet: View {
    @State var group: TransferGroup
    let isNew: Bool
    let onSave: (TransferGroup) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Group") {
                    TextField("Group Name", text: $group.name)
                    Picker("Color", selection: $group.colorPreset) {
                        ForEach(GroupColorPreset.allCases) { preset in
                            Label(preset.title, systemImage: "circle.fill")
                                .foregroundStyle(preset.color)
                                .tag(preset)
                        }
                    }
                    // The menu button draws its label in the picker's tint.
                    .tint(group.colorPreset.color)
                }

                Section("Download Location") {
                    Toggle("Use Custom Subfolder", isOn: $group.usesCustomSubfolder)
                    if group.usesCustomSubfolder {
                        TextField("Subfolder name", text: $group.customSubfolder)
                            .autocorrectionDisabled()
                    }
                }

                Section {
                    Toggle("Auto-Assign Matching Transfers", isOn: $group.usesAutoAssignRules)
                    if group.usesAutoAssignRules {
                        Picker("Match", selection: $group.matchAllRules) {
                            Text("Any Rule").tag(false)
                            Text("All Rules").tag(true)
                        }

                        ForEach($group.rules) { $rule in
                            VStack(spacing: 8) {
                                HStack {
                                    Picker("Field", selection: $rule.field) {
                                        ForEach(GroupRuleField.allCases) { f in Text(f.rawValue).tag(f) }
                                    }
                                    .labelsHidden()
                                    Picker("Operator", selection: $rule.op) {
                                        ForEach(GroupRuleOperator.allCases) { o in Text(o.rawValue).tag(o) }
                                    }
                                    .labelsHidden()
                                }
                                TextField("Match text (e.g. ubuntu or .iso)", text: $rule.value)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                        }
                        .onDelete { offsets in
                            group.rules.remove(atOffsets: offsets)
                        }

                        Button {
                            group.rules.append(GroupAutoAssignRule())
                        } label: {
                            Label("Add Rule", systemImage: "plus.circle")
                        }
                    }
                } header: {
                    Text("Auto-Assign Rules")
                }
            }
            .navigationTitle(isNew ? "New Group" : "Edit Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(group)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
