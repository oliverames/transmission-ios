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
            Button("Delete", role: .destructive) { withAnimation { store.groups.removeAll { $0.id == group.id } } }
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
        if group.usesAutoAssignRules, !group.rules.isEmpty {
            parts.append(String(localized: "\(group.rules.count) auto-assign rules"))
        }
        return parts.joined(separator: " • ")
    }
}

private struct GroupEditorSheet: View {
    @State var group: TransferGroup
    let isNew: Bool
    let onSave: (TransferGroup) -> Void
    @Environment(\.dismiss) private var dismiss

    private var folder: Binding<String?> {
        Binding(
            get: { DownloadFolders.cleaned(group.customSubfolder) ?? "" },
            set: { group.customSubfolder = $0 ?? "" }
        )
    }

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

                Section {
                    Toggle("Use Its Own Folder", isOn: $group.usesCustomSubfolder)
                    if group.usesCustomSubfolder {
                        NavigationLink {
                            Form {
                                FolderChoices(selection: folder)
                            }
                            .navigationTitle("Folder")
                        } label: {
                            LabeledContent("Folder", value: DownloadFolders.Folder(path: folder.wrappedValue ?? "").name)
                        }
                    }
                } header: {
                    Text("Download Location")
                } footer: {
                    Text("New downloads in this group are kept in this folder inside Downloads.")
                }

                Section {
                    Toggle("Auto-Assign Matching Transfers", isOn: $group.usesAutoAssignRules)
                        .onChange(of: group.usesAutoAssignRules) { _, isOn in
                            if isOn, group.rules.isEmpty { group.rules = [GroupAutoAssignRule()] }
                        }
                    if group.usesAutoAssignRules {
                        Picker("Match", selection: $group.matchAllRules) {
                            Text("Any Rule").tag(false)
                            Text("All Rules").tag(true)
                        }

                        ForEach($group.rules) { $rule in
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
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                        .tint(TransmissionTheme.glassTint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", role: .confirm) {
                        // A rule without text matches nothing, so with "All Rules" it would block the others.
                        group.rules.removeAll { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        if group.rules.isEmpty { group.usesAutoAssignRules = false }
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
