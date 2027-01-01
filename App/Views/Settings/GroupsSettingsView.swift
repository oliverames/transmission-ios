import SwiftUI

struct GroupsSettingsView: View {
    @Environment(TransmissionStore.self) private var store
    @State private var pendingDeletion: TransferGroup?
    @State private var editingGroup: TransferGroup? = nil

    var body: some View {
        List {
            ForEach(store.groups) { group in
                Button {
                    editingGroup = group
                } label: {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(group.displayColor)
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
                        Image(systemName: "chevron.forward")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .onDelete { offsets in
                pendingDeletion = offsets.first.map { store.groups[$0] }
            }
            .onMove { from, to in
                store.groups.move(fromOffsets: from, toOffset: to)
            }
        }
        .overlay {
            if store.groups.isEmpty {
                ContentUnavailableView {
                    Label("No Groups", systemImage: "tag")
                } description: {
                    Text("Groups sort transfers by color. A group can have its own download folder and pick its transfers by itself.")
                } actions: {
                    Button("Add Group", action: addGroup)
                        .glassButton()
                }
            }
        }
        .settingsPageTitle(.groups)
        .alert("Delete This Group?", item: $pendingDeletion) { group in
            Button("Delete", role: .destructive) { withAnimation { store.deleteGroup(group.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { group in
            Text("“\(group.name)” and its rules are deleted. Its transfers and their files stay.")
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !store.groups.isEmpty { EditButton().tint(TransmissionTheme.glassTint) }
                Button("Add Group", systemImage: "plus", action: addGroup)
                    .tint(TransmissionTheme.glassTint)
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

    private func addGroup() {
        editingGroup = TransferGroup(name: String(localized: "New Group"), colorPreset: .blue)
    }

    private func groupSubtitle(_ group: TransferGroup) -> String {
        var parts: [String] = []
        if group.usesCustomSubfolder, !group.customSubfolder.isEmpty {
            parts.append(String(localized: "Folder: \(group.customSubfolder)"))
        }
        if group.usesAutoAssignRules, group.effectiveRuleCount > 0 {
            parts.append(String(localized: "\(group.effectiveRuleCount) auto-assign rules"))
        }
        return parts.joined(separator: " • ")
    }
}

private struct GroupEditorSheet: View {
    @State var group: TransferGroup
    let isNew: Bool
    let onSave: (TransferGroup) -> Void
    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private var folder: Binding<String?> {
        Binding(
            get: { DownloadFolders.cleaned(group.customSubfolder) ?? "" },
            set: { group.customSubfolder = $0 ?? "" }
        )
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: { group.displayColor },
            set: { newColor in
                group.customColor = GroupColorRGBA(color: newColor)
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Group") {
                    TextField("Group Name", text: $group.name)
                    Picker("Preset Color", selection: Binding(
                        get: { group.colorPreset },
                        set: { preset in
                            group.colorPreset = preset
                            group.customColor = nil
                        }
                    )) {
                        ForEach(GroupColorPreset.allCases) { preset in
                            Label(preset.title, systemImage: "circle.fill")
                                .foregroundStyle(preset.color)
                                .tag(preset)
                        }
                    }
                    .tint(group.displayColor)

                    ColorPicker("Custom Color", selection: colorBinding, supportsOpacity: false)
                }

                Section {
                    Toggle("Use Its Own Folder", isOn: $group.usesCustomSubfolder)
                    if group.usesCustomSubfolder {
                        if store.isServer {
                            TextField("Subfolder (e.g. Linux)", text: $group.customSubfolder)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            NavigationLink {
                                Form {
                                    FolderChoices(selection: folder)
                                }
                                .navigationTitle("Folder")
                            } label: {
                                LabeledContent("Folder", value: DownloadFolders.Folder(path: folder.wrappedValue ?? "").name)
                            }
                        }
                    }
                } header: {
                    Text("Download Location")
                } footer: {
                    Text(store.isServer
                        ? "New downloads in this group go inside this subfolder of the server's download folder."
                        : "New downloads in this group are kept in this folder inside Downloads.")
                }

                Section {
                    Toggle("Auto-Assign Matching Transfers", isOn: $group.usesAutoAssignRules)
                        .onChange(of: group.usesAutoAssignRules) { _, isOn in
                            if isOn, group.rules.isEmpty, group.subGroups.isEmpty {
                                group.rules = [GroupAutoAssignRule()]
                            }
                        }
                    if group.usesAutoAssignRules {
                        Picker("Match", selection: $group.matchMode) {
                            ForEach(GroupRuleMatchMode.allCases) { mode in
                                Text("\(mode.title) of the Following").tag(mode)
                            }
                        }

                        ForEach($group.rules) { $rule in
                            RuleRowEditor(rule: $rule)
                        }
                        .onDelete { offsets in
                            group.rules.remove(atOffsets: offsets)
                        }

                        Button {
                            group.rules.append(GroupAutoAssignRule())
                        } label: {
                            Label("Add Rule", systemImage: "plus.circle")
                        }

                        Button {
                            group.subGroups.append(GroupRuleGroup())
                        } label: {
                            Label("Add Nested Rule Group", systemImage: "folder.badge.plus")
                        }
                    }
                } header: {
                    Text("Auto-Assign Rules")
                } footer: {
                    if group.usesAutoAssignRules {
                        Text("Transfers are assigned to the first group whose rules match. “Matches” uses regular expressions.")
                    }
                }

                if group.usesAutoAssignRules {
                    ForEach($group.subGroups) { $subGroup in
                        Section {
                            Picker("Match", selection: $subGroup.matchMode) {
                                ForEach(GroupRuleMatchMode.allCases) { mode in
                                    Text("\(mode.title) of the Following").tag(mode)
                                }
                            }
                            ForEach($subGroup.rules) { $rule in
                                RuleRowEditor(rule: $rule)
                            }
                            .onDelete { offsets in
                                subGroup.rules.remove(atOffsets: offsets)
                            }
                            Button {
                                subGroup.rules.append(GroupAutoAssignRule())
                            } label: {
                                Label("Add Rule", systemImage: "plus.circle")
                            }
                            Button(role: .destructive) {
                                group.subGroups.removeAll { $0.id == subGroup.id }
                            } label: {
                                Label("Remove Rule Group", systemImage: "trash")
                            }
                        } header: {
                            Text("Nested Rule Group")
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New Group" : "Edit Group")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                        .tint(TransmissionTheme.glassTint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", role: .confirm) {
                        group.rules.removeAll { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        for idx in group.subGroups.indices {
                            group.subGroups[idx].rules.removeAll { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        }
                        group.subGroups.removeAll { $0.rules.isEmpty }
                        if group.rules.isEmpty && group.subGroups.isEmpty { group.usesAutoAssignRules = false }
                        group.matchAllRules = group.matchMode == .all
                        onSave(group)
                        dismiss()
                    }
                    .tint(TransmissionTheme.glassTint)
                    .disabled(group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct RuleRowEditor: View {
    @Binding var rule: GroupAutoAssignRule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Field", selection: $rule.field) {
                    ForEach(GroupRuleField.allCases) { f in Text(f.title).tag(f) }
                }
                .labelsHidden()
                Picker("Operator", selection: $rule.op) {
                    ForEach(GroupRuleOperator.allCases) { o in Text(o.title).tag(o) }
                }
                .labelsHidden()
            }
            TextField(placeholder, text: $rule.value)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    private var placeholder: LocalizedStringKey {
        switch rule.field {
        case .name: "Match name (e.g. ubuntu)"
        case .comment: "Match comment text"
        case .anyFile: "Match file path (e.g. .iso)"
        case .tracker: "Match tracker URL"
        }
    }
}
