import SwiftUI

/// Multi-transfer Inspector & batch options sheet (Mac multi-selection InfoWindow parity).
struct BatchInspectorSheet: View {
    let ids: [Int]

    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    // Tri-state values: nil means "leave unchanged (mixed or untouched)".
    @State private var groupChoice: GroupChoice = .unchanged
    @State private var priorityChoice: TorrentPriorityLevel? = nil
    @State private var sequentialChoice: Bool? = nil

    @State private var usesSessionLimits: Bool? = nil
    @State private var downloadLimited: Bool? = nil
    @State private var downloadLimitKBps: Int = 500
    @State private var uploadLimited: Bool? = nil
    @State private var uploadLimitKBps: Int = 200

    @State private var ratioMode: Int? = nil
    @State private var ratioLimit: Double = 2.0
    @State private var idleMode: Int? = nil
    @State private var idleMinutes: Int = 30
    @State private var changesPeerLimit = false
    @State private var peerLimit: Int = 50
    @State private var removeWhenFinishedSeeding: Bool? = nil

    private enum GroupChoice: Hashable {
        case unchanged
        case none
        case group(UUID)
    }

    private var items: [TorrentItem] {
        let idSet = Set(ids)
        return store.torrents.filter { idSet.contains($0.id) }
    }

    private var totalSize: UInt64 { items.reduce(0) { $0 + $1.sizeWhenDone } }
    private var totalDownloaded: UInt64 { items.reduce(0) { $0 + $1.downloadedEver } }
    private var totalUploaded: UInt64 { items.reduce(0) { $0 + $1.uploadedEver } }
    private var totalDownSpeed: UInt64 { items.reduce(0) { $0 + $1.downloadSpeed } }
    private var totalUpSpeed: UInt64 { items.reduce(0) { $0 + $1.uploadSpeed } }
    private var combinedRatio: Double {
        guard totalDownloaded > 0 else { return totalUploaded > 0 ? -2 : -1 }
        return Double(totalUploaded) / Double(totalDownloaded)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Summary") {
                    LabeledContent("Transfers", value: items.count.formatted())
                    LabeledContent("Selected Size", value: TRFormat.bytes(totalSize))
                    LabeledContent("Downloaded", value: TRFormat.bytes(totalDownloaded))
                    LabeledContent("Uploaded", value: TRFormat.bytes(totalUploaded))
                    LabeledContent("Combined Ratio", value: TRFormat.ratio(combinedRatio))
                    if totalDownSpeed > 0 || totalUpSpeed > 0 {
                        LabeledContent("Current Speed", value: "↓ \(TRFormat.compactSpeed(totalDownSpeed)) · ↑ \(TRFormat.compactSpeed(totalUpSpeed))")
                    }
                }

                Section("Group & Priority") {
                    if !store.groups.isEmpty {
                        Picker("Group", selection: $groupChoice) {
                            Text("Keep Current").tag(GroupChoice.unchanged)
                            Text("None").tag(GroupChoice.none)
                            ForEach(store.groups) { group in
                                Text(group.name).tag(GroupChoice.group(group.id))
                            }
                        }
                    }

                    Picker("Transfer Priority", selection: $priorityChoice) {
                        Text("Keep Current").tag(TorrentPriorityLevel?.none)
                        ForEach(TorrentPriorityLevel.allCases) { p in
                            Text(p.label).tag(Optional(p))
                        }
                    }

                    if store.canDownloadInOrder {
                        Picker("Sequential Download", selection: $sequentialChoice) {
                            Text("Keep Current").tag(Bool?.none)
                            Text("On").tag(Optional(true))
                            Text("Off").tag(Optional(false))
                        }
                    }
                }

                Section("Bandwidth Limits") {
                    Picker("Stay Within Global Limits", selection: $usesSessionLimits) {
                        Text("Keep Current").tag(Bool?.none)
                        Text("On").tag(Optional(true))
                        Text("Off").tag(Optional(false))
                    }

                    Picker("Limit Download Speed", selection: $downloadLimited) {
                        Text("Keep Current").tag(Bool?.none)
                        Text("On").tag(Optional(true))
                        Text("Off").tag(Optional(false))
                    }
                    if downloadLimited == true {
                        SpeedField("Download", speed: $downloadLimitKBps, in: 10...500_000, step: 100)
                    }

                    Picker("Limit Upload Speed", selection: $uploadLimited) {
                        Text("Keep Current").tag(Bool?.none)
                        Text("On").tag(Optional(true))
                        Text("Off").tag(Optional(false))
                    }
                    if uploadLimited == true {
                        SpeedField("Upload", speed: $uploadLimitKBps, in: 10...500_000, step: 50)
                    }
                }

                Section("Seeding Limits & Peers") {
                    Picker("Seed Ratio Limit", selection: $ratioMode) {
                        Text("Keep Current").tag(Int?.none)
                        Text("Global Setting").tag(Optional(0))
                        Text("Stop at Ratio").tag(Optional(1))
                        Text("Unlimited").tag(Optional(2))
                    }
                    if ratioMode == 1 {
                        Stepper("Ratio: \(TRFormat.ratio(ratioLimit))", value: $ratioLimit, in: 0.1...50.0, step: 0.25)
                    }

                    Picker("Inactivity Limit", selection: $idleMode) {
                        Text("Keep Current").tag(Int?.none)
                        Text("Global Setting").tag(Optional(0))
                        Text("Stop if Idle").tag(Optional(1))
                        Text("Unlimited").tag(Optional(2))
                    }
                    if idleMode == 1 {
                        Stepper("\(idleMinutes) minutes", value: $idleMinutes, in: 1...10_080, step: 5)
                    }

                    Toggle("Set Max Peers", isOn: $changesPeerLimit)
                    if changesPeerLimit {
                        Stepper("Max Peers: \(peerLimit)", value: $peerLimit, in: 1...500, step: 5)
                    }

                    if !store.isServer {
                        Picker("Remove When Finished Seeding", selection: $removeWhenFinishedSeeding) {
                            Text("Keep Current").tag(Bool?.none)
                            Text("On").tag(Optional(true))
                            Text("Off").tag(Optional(false))
                        }
                    }
                }
            }
            .navigationTitle("\(items.count) Transfers")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                        .tint(TransmissionTheme.glassTint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply", systemImage: "checkmark", role: .confirm) {
                        applyChanges()
                        dismiss()
                    }
                    .tint(TransmissionTheme.glassTint)
                    .disabled(!hasChanges)
                }
            }
            .onAppear(perform: seedInitialValues)
        }
    }

    private var hasChanges: Bool {
        groupChoice != .unchanged
            || priorityChoice != nil
            || sequentialChoice != nil
            || usesSessionLimits != nil
            || downloadLimited != nil
            || uploadLimited != nil
            || ratioMode != nil
            || idleMode != nil
            || changesPeerLimit
            || removeWhenFinishedSeeding != nil
    }

    private func seedInitialValues() {
        guard let first = items.first else { return }
        downloadLimitKBps = min(500_000, max(10, first.downloadLimitKBps))
        uploadLimitKBps = min(500_000, max(10, first.uploadLimitKBps))
        ratioLimit = min(50.0, max(0.1, first.ratioLimit))
        idleMinutes = min(10_080, max(1, first.idleLimitMinutes))
        peerLimit = min(500, max(1, first.peerLimit))
    }

    private func applyChanges() {
        let targets = items
        store.together {
            for item in targets {
                switch groupChoice {
                case .unchanged: break
                case .none: store.setGroup(nil, for: item)
                case .group(let id): store.setGroup(id, for: item)
                }
                if let priorityChoice { store.setPriority(priorityChoice, for: item.id) }
                if let sequentialChoice { store.setSequentialDownload(sequentialChoice, for: item.id) }
                if let usesSessionLimits { store.setUsesSessionLimits(usesSessionLimits, for: item.id) }
                if let downloadLimited {
                    store.setDownloadLimit(
                        kbps: downloadLimited ? downloadLimitKBps : item.downloadLimitKBps,
                        enabled: downloadLimited,
                        for: item.id
                    )
                }
                if let uploadLimited {
                    store.setUploadLimit(
                        kbps: uploadLimited ? uploadLimitKBps : item.uploadLimitKBps,
                        enabled: uploadLimited,
                        for: item.id
                    )
                }
                if let ratioMode {
                    store.setRatioLimit(mode: ratioMode, limit: ratioMode == 1 ? ratioLimit : item.ratioLimit, for: item.id)
                }
                if let idleMode {
                    store.setIdleLimit(mode: idleMode, minutes: idleMode == 1 ? idleMinutes : item.idleLimitMinutes, for: item.id)
                }
                if changesPeerLimit { store.setPeerLimit(peerLimit, for: item.id) }
                if let removeWhenFinishedSeeding { store.setRemoveWhenFinishedSeeding(removeWhenFinishedSeeding, for: item) }
            }
        }
    }
}
