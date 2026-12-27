import SwiftUI
import UniformTypeIdentifiers

struct TransfersView: View {
    /// Only a side-by-side layout marks the open transfer in the list.
    let highlightsSelection: Bool

    @Environment(TransmissionStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var emptyStateTextWidth = 250.0
    @ScaledMetric(relativeTo: .body) private var emptyStateIconWidth = 28.0
    @State private var isSelecting = false
    @State private var selectedIDs: Set<Int> = []
    @State private var pendingRemoval: RemovalRequest? = nil
    @State private var pendingRename: RenameRequest? = nil

    var body: some View {
        @Bindable var store = store

        ZStack(alignment: .bottom) {
            Group {
                if store.torrents.isEmpty {
                    emptyStateView
                } else {
                    transfersScrollView
                }
            }

            if isSelecting && !selectedIDs.isEmpty {
                multiSelectActionBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle("Transfers")
        // Beside the open transfer there is no room for it, and the speed bar has the count.
        .navigationSubtitle(highlightsSelection ? "" : subtitleText)
        .searchable(text: $store.searchText, prompt: "Search transfers, hashes, trackers")
        .searchToolbarBehavior(.minimize)
        .toolbar {
            if isSelecting {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { setSelecting(false) }
                }
            } else if highlightsSelection && !showsTitleInList {
                // As large as the name of the transfer beside it. The system's title is smaller here.
                ToolbarItem(placement: .title) {
                    Text("Transfers")
                        .font(.title3.weight(.bold))
                        .fixedSize()
                        .accessibilityAddTraits(.isHeader)
                }
            }

            // With nothing to sort, the room goes to the title. Beside a transfer there is just too little room, and the
            // button would come and go.
            if !store.torrents.isEmpty && !highlightsSelection {
                ToolbarItem(placement: .topBarTrailing) {
                    SortAndFilterMenu(counts: filterCounts)
                        .equatable()
                    .tint(.primary)
                }
                .visibilityPriority(.high)
            }

            ToolbarItem(placement: .topBarPinnedTrailing) {
                Menu {
                    Button {
                        store.requestedAdd = .magnet
                    } label: {
                        Label("Open Magnet Link…", systemImage: "link")
                    }

                    Button {
                        store.requestedAdd = .file
                    } label: {
                        Label("Open Torrent File…", systemImage: "doc.badge.plus")
                    }

                    Button {
                        store.requestedAdd = .url
                    } label: {
                        Label("Open Torrent Address…", systemImage: "globe")
                    }

                    Button {
                        store.addFromClipboard()
                    } label: {
                        Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
                    }

                    Divider()

                    Button {
                        store.requestedAdd = .create
                    } label: {
                        Label("Create Torrent File…", systemImage: "plus.square.on.square")
                    }
                } label: {
                    Label("Add Transfer", systemImage: "plus")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.glassProminent)
                .tint(TransmissionTheme.accentRed)
            }

            ToolbarOverflowMenu {
                if !store.torrents.isEmpty {
                    if highlightsSelection {
                        SortAndFilterMenu(counts: filterCounts)
                            .equatable()
                    }
                    Button {
                        setSelecting(true)
                    } label: {
                        Label("Select Transfers", systemImage: "checkmark.circle")
                    }

                    Divider()
                }

                Button {
                    store.startAll()
                } label: {
                    Label("Resume All", systemImage: "play.fill")
                }

                Button {
                    store.pauseAll()
                } label: {
                    Label("Pause All", systemImage: "pause.fill")
                }

                Button {
                    store.resumeWaiting()
                } label: {
                    Label("Resume All Waiting", systemImage: "forward.end.fill")
                }

                Button {
                    store.clearCompleted()
                } label: {
                    Label("Remove All Completed From List", systemImage: "checkmark.circle.badge.xmark")
                }

                Divider()

                Button {
                    store.rowStyle = store.rowStyle == .detailed ? .compact : .detailed
                } label: {
                    Label(
                        store.rowStyle == .detailed ? "Use Compact View" : "Use Detailed View",
                        systemImage: store.rowStyle == .detailed ? "rectangle.compress.vertical" : "rectangle.expand.vertical"
                    )
                }

                Button {
                    store.showPiecesBarInList.toggle()
                } label: {
                    Label(
                        store.showPiecesBarInList ? "Show Standard Progress Bar" : "Show Pieces Bar",
                        systemImage: "square.grid.3x1.below.line.grid.1x2"
                    )
                }
            }
        }
        .modifier(RenameAlert(request: $pendingRename))
        .onDrop(of: [.torrent, .fileURL, .url, .plainText], isTargeted: nil) { providers in
            handleDroppedProviders(providers)
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.torrent.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.torrent.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in store.prepareAddTorrentData(data) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                accepted = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in store.handleIncomingURL(url) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                accepted = true
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    guard let text, text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("magnet:") else { return }
                    Task { @MainActor in store.prepareAddMagnet(text) }
                }
            }
        }
        return accepted
    }

    private var subtitleText: String {
        if store.torrents.isEmpty {
            return "Ready"
        }
        var parts: [String] = []
        if store.downloadingTorrentCount > 0 { parts.append("\(store.downloadingTorrentCount) downloading") }
        if store.seedingTorrentCount > 0 { parts.append("\(store.seedingTorrentCount) seeding") }
        if parts.isEmpty {
            return "\(store.torrents.count) \(store.torrents.count == 1 ? "transfer" : "transfers")"
        }
        return parts.joined(separator: " • ")
    }

    private func setSelecting(_ selecting: Bool) {
        withAnimation(.snappy) {
            isSelecting = selecting
            if !selecting { selectedIDs.removeAll() }
        }
    }

    /// The most used filters. The filter menu has them all.
    private static let mainFilters: [TransferFilter] = [.all, .downloading, .seeding, .paused]

    @ViewBuilder
    private var filterBar: some View {
        @Bindable var store = store

        // The control gives way to a menu when its words would be cut off.
        if dynamicTypeSize.isAccessibilitySize || !Self.mainFilters.contains(store.selectedFilter) {
            filterMenu
        } else {
            ViewThatFits(in: .horizontal) {
                SegmentedChoice(
                    label: "Show",
                    options: Self.mainFilters,
                    title: \.rawValue,
                    selection: $store.selectedFilter.animation(.snappy)
                )

                filterMenu
            }
        }
    }

    private var filterMenu: some View {
        HStack {
            Menu {
                filterChoices
            } label: {
                Label(store.selectedFilter.rawValue, systemImage: store.selectedFilter.symbolName)
            }
            .buttonStyle(.glass)

            Spacer()

            if store.selectedFilter != .all {
                Button("Show All") {
                    withAnimation(.snappy) { store.selectedFilter = .all }
                }
            }
        }
    }

    private var filterChoices: some View { FilterChoices(counts: filterCounts) }

    private var filterCounts: [Int] { TransferFilter.allCases.map(filterCount) }

    private func filterCount(for filter: TransferFilter) -> Int {
        switch filter {
        case .all: store.torrents.count
        case .active: store.torrents.filter { $0.isTransmitting || $0.status == .checking }.count
        case .downloading: store.downloadingTorrentCount
        case .seeding: store.seedingTorrentCount
        case .paused: store.pausedTorrentCount
        case .completed: store.completedTorrentCount
        case .errors: store.errorTorrentCount
        }
    }

    /// Beside an open transfer, the toolbar's buttons leave no room for the title at accessibility text sizes.
    private var showsTitleInList: Bool {
        highlightsSelection && dynamicTypeSize.isAccessibilitySize
    }

    private var transfersScrollView: some View {
        let items = store.filteredTorrents
        let canReorder = store.sortOption == .queueOrder && store.sortAscending && store.selectedFilter == .all && store.searchText.isEmpty && store.selectedGroupFilter == nil && !isSelecting

        let added = items.first { $0.id == store.addedTorrentID }?.id

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    if showsTitleInList {
                        Text("Transfers")
                            .font(.title3.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                    }

                    filterBar
                        .padding(.horizontal, 16)
                        .padding(.top, 6)

                    if let pause = store.backgroundCoordinator.pause {
                        BackgroundPauseNote(pause: pause) {
                            withAnimation(.snappy) { store.backgroundCoordinator.dismissPause() }
                        }
                        .padding(.horizontal, 16)
                    }

                    if dynamicTypeSize.isAccessibilitySize && !isSelecting {
                        GlobalSpeedAccessoryBar(largestTextSize: .accessibility1)
                            .frame(minHeight: 56)
                            .padding(.horizontal, 16)
                    }

                    if let groupID = store.selectedGroupFilter,
                       let group = store.groups.first(where: { $0.id == groupID }) {
                        HStack {
                            Label("Group: \(group.name)", systemImage: "circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(group.colorPreset.color)
                            Spacer()
                            Button("Clear") {
                                store.selectedGroupFilter = nil
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 18)
                    }

                    if items.isEmpty {
                        Group {
                            if store.searchText.isEmpty {
                                ContentUnavailableView(
                                    store.selectedFilter == .errors ? "No Errors" : "No \(store.selectedFilter.rawValue) Transfers",
                                    systemImage: "line.3.horizontal.decrease.circle"
                                )
                            } else {
                                ContentUnavailableView.search(text: store.searchText)
                            }
                        }
                        .padding(.top, 48)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(items) { item in
                                rowContainer(for: item)
                                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                        Button {
                                            store.togglePlayPause(item)
                                        } label: {
                                            Label(
                                                item.status.isActive ? "Pause" : "Resume",
                                                systemImage: item.status.isActive ? "pause.fill" : "play.fill"
                                            )
                                        }
                                        .tint(item.status.isActive ? .orange : TransmissionTheme.downloadingBlue)

                                        Button {
                                            store.verifyTorrent(item.id)
                                        } label: {
                                            Label("Verify", systemImage: "checkmark.shield")
                                        }
                                        .tint(TransmissionTheme.checkingYellow)
                                    }
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button(role: .destructive) {
                                            pendingRemoval = RemovalRequest([item], in: store.downloadFolders, adopted: store.existingFiles.adopted)
                                        } label: {
                                            Label("Remove", systemImage: "trash")
                                        }

                                        Button {
                                            store.reannounceTorrent(item.id)
                                        } label: {
                                            Label("Update Tracker", systemImage: "antenna.radiowaves.left.and.right")
                                        }
                                        .tint(.indigo)
                                        .disabled(!item.canManualAnnounce)
                                    }
                                    .contextMenu { menu(for: item) }
                                    .overlay {
                                        if !isSelecting, pendingRemoval?.ids == [item.id] {
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .strokeBorder(TransmissionTheme.errorRed, lineWidth: 2)
                                        }
                                    }
                                    .removalQuestion(isSelecting ? .constant(nil) : removal(of: [item.id]))
                            }
                            .reorderable()
                        }
                        .reorderContainer(for: TorrentItem.self, isEnabled: canReorder) { difference in
                            var ordered = items
                            applyReorder(difference, to: &ordered)
                            store.reorderQueue(orderedIDs: ordered.map(\.id))
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, isSelecting ? 84 : 24)
                    }
                }
            }
            .onChange(of: added) {
                if let added { withAnimation { proxy.scrollTo(added, anchor: .center) } }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Beside an open transfer, the speeds belong to the list. The selection's actions take their place.
            if highlightsSelection && !isSelecting && !dynamicTypeSize.isAccessibilitySize {
                GlobalSpeedAccessoryBar()
                    .frame(height: 48)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    // Cards end above the bar, so their text never mixes with the speeds.
                    .background(Color(.systemGroupedBackground))
            }
        }
        .background(Color(.systemGroupedBackground))
        .swipeActionsContainer()
    }

    @ViewBuilder
    private func rowContainer(for item: TorrentItem) -> some View {
        let isHighlighted = highlightsSelection && store.selectedTorrentID == item.id
        let isMultiSelected = selectedIDs.contains(item.id)

        if isSelecting {
            Button {
                if isMultiSelected {
                    selectedIDs.remove(item.id)
                } else {
                    selectedIDs.insert(item.id)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isMultiSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isMultiSelected ? Color.primary : .secondary)
                    TransferRowView(item: item, isSelected: isMultiSelected)
                }
            }
            .buttonStyle(.plain)
            .accessibilityRemoveTraits(isMultiSelected ? [] : .isSelected)
            .accessibilityAddTraits(isMultiSelected ? .isSelected : [])
        } else {
            Button {
                store.selectedTorrentID = item.id
            } label: {
                TransferRowView(item: item, isSelected: isHighlighted)
            }
            .buttonStyle(.plain)
            .accessibilityRemoveTraits(isHighlighted ? [] : .isSelected)
            .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        }
    }

    private func menu(for item: TorrentItem) -> some View {
        TransferMenu(
            state: store.menuState(for: item),
            rename: { pendingRename = RenameRequest($0) },
            remove: { pendingRemoval = RemovalRequest([$0], in: store.downloadFolders, adopted: store.existingFiles.adopted) }
        )
        .equatable()
    }

    /// Only the row it is about shows the question.
    private func removal(of ids: [Int]) -> Binding<RemovalRequest?> {
        Binding(
            get: { pendingRemoval?.ids == ids ? pendingRemoval : nil },
            set: { if $0 == nil, pendingRemoval?.ids == ids { pendingRemoval = nil } }
        )
    }

    private var multiSelectActionBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 4) {
                Button {
                    for id in selectedIDs { store.startTorrent(id) }
                } label: {
                    Image(systemName: "play.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Resume Selected")

                Button {
                    for id in selectedIDs { store.stopTorrent(id) }
                } label: {
                    Image(systemName: "pause.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Pause Selected")

                Button {
                    for id in selectedIDs { store.verifyTorrent(id) }
                } label: {
                    Image(systemName: "checkmark.shield")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Verify Selected")

                Button {
                    store.requestMove(Array(selectedIDs))
                } label: {
                    Image(systemName: "folder")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Move Selected Data Files")

                Spacer()

                Text("\(selectedIDs.count) selected")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button(role: .destructive) {
                    pendingRemoval = RemovalRequest(store.torrents.filter { selectedIDs.contains($0.id) }, in: store.downloadFolders, adopted: store.existingFiles.adopted)
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Remove Selected")
                .removalQuestion($pendingRemoval) { setSelecting(false) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    private var emptyStateView: some View {
        // Scrolls where a half-open iPhone Duo or large text leaves too little height.
        ViewThatFits(in: .vertical) {
            emptyStateContent
            ScrollView {
                emptyStateContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    private var emptyStateContent: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(TransmissionTheme.accentRed.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .accessibilityHidden(true)

            Text("No Transfers")
                .font(.title2.bold())

            Text("Add a magnet link or open a .torrent file to start.")
                .foregroundStyle(.secondary)
                // Wide enough for two even lines, at any text size.
                .frame(maxWidth: emptyStateTextWidth)

            // As wide as the longest label, or the whole width when large text needs it.
            ViewThatFits(in: .horizontal) {
                emptyStateButtons.fixedSize(horizontal: true, vertical: false)
                emptyStateButtons
            }
            .controlSize(.large)
            .padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .padding(24)
    }

    private var emptyStateButtons: some View {
        VStack(spacing: 12) {
            Button { store.requestedAdd = .magnet } label: { emptyStateLabel("Add Magnet Link", icon: "link") }
                .buttonStyle(.glassProminent)
                .tint(TransmissionTheme.accentRed)
            Group {
                Button { store.requestedAdd = .file } label: { emptyStateLabel("Open File", icon: "folder") }
                Button { store.requestedAdd = .create } label: { emptyStateLabel("Create a Torrent", icon: "plus.square.on.square") }
            }
            .buttonStyle(.glass)
            .tint(.primary)
        }
    }

    private func emptyStateLabel(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .frame(width: emptyStateIconWidth)
            Text(title)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .fontWeight(.semibold)
    }

    private func applyReorder(
        _ difference: ReorderDifference<TorrentItem.ID, ReorderableSingleCollectionIdentifier>,
        to collection: inout [TorrentItem]
    ) {
        let moving = Set(difference.sources)
        guard !moving.isEmpty else { return }
        var moved: [TorrentItem] = []
        moved.reserveCapacity(moving.count)
        collection.removeAll { element in
            guard moving.contains(element.id) else { return false }
            moved.append(element)
            return true
        }
        switch difference.destination.position {
        case .before(let id):
            let index = collection.firstIndex { $0.id == id } ?? collection.endIndex
            collection.insert(contentsOf: moved, at: index)
        case .end:
            collection.append(contentsOf: moved)
        }
    }
}

private struct FilterChoices: View {
    let counts: [Int]
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        ForEach(Array(zip(TransferFilter.allCases, counts)), id: \.0) { filter, count in
            MenuChoice("\(filter.rawValue) (\(count))", isSelected: store.selectedFilter == filter) {
                store.selectedFilter = filter
            }
        }
    }
}

/// A view of its own, so the refresh every second doesn't build an open menu again.
private struct SortAndFilterMenu: View, Equatable {
    let counts: [Int]
    @Environment(TransmissionStore.self) private var store

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.counts == rhs.counts }

    var body: some View {
        Menu {
            Section("Show") {
                FilterChoices(counts: counts)
            }

            Section("Sort By") {
                ForEach(TransferSort.allCases) { option in
                    MenuChoice(
                        option.rawValue,
                        subtitle: store.sortOption == option ? (store.sortAscending ? "Ascending" : "Descending") : nil,
                        isSelected: store.sortOption == option
                    ) {
                        if store.sortOption == option {
                            store.sortAscending.toggle()
                        } else {
                            store.sortOption = option
                            store.sortAscending = true
                        }
                    }
                }
            }

            if !store.groups.isEmpty {
                Section("Group Filter") {
                    MenuChoice("All Groups", isSelected: store.selectedGroupFilter == nil) {
                        store.selectedGroupFilter = nil
                    }
                    ForEach(store.groups) { group in
                        MenuChoice(group.name, color: group.colorPreset.color, isSelected: store.selectedGroupFilter == group.id) {
                            store.selectedGroupFilter = group.id
                        }
                    }
                }
            }
        } label: {
            // The title shows when the menu moves into the overflow menu.
            Label("Sort and Filter", systemImage: "line.3.horizontal.decrease")
        }
    }
}

/// Explains why downloads stopped while the app was off the screen.
private struct BackgroundPauseNote: View {
    let pause: BackgroundPause
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "pause.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Paused in the background")
                    .font(.subheadline.weight(.semibold))
                Text(pause.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button("Close", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .padding(-10)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
    }
}
