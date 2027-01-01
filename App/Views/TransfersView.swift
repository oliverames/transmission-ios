import QuickLook
import SwiftUI

struct TransfersView: View {
    /// Only a side-by-side layout marks the open transfer in the list.
    let highlightsSelection: Bool

    @Environment(TransmissionStore.self) private var store
    @Environment(Servers.self) private var servers
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var emptyStateTextWidth = 250.0
    @State private var isSelecting = false
    @State private var selectedIDs: Set<Int> = []
    @State private var pendingRemoval: RemovalRequest? = nil
    @State private var removalTask: Task<Void, Never>? = nil
    @State private var pendingRename: RenameRequest? = nil
    @State private var isConfirmingCleanup = false
    @State private var isShowingBatchInspector = false
    @State private var previewedURL: URL? = nil

    var body: some View {
        @Bindable var store = store

        ZStack(alignment: .bottom) {
            Group {
                if store.counts[.all] == 0 {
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
                    Button("Done", systemImage: "checkmark", role: .confirm) { setSelecting(false) }
                        .tint(TransmissionTheme.glassTint)
                }
            } else if highlightsSelection {
                // As large as the name of the transfer beside it. The system's title is smaller here.
                ToolbarItem(placement: .title) {
                    Text(store.server?.name ?? String(localized: "Transfers"))
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
            }

            // With nothing to sort, the room goes to the title. Beside a transfer there is just too little room, and the
            // button would come and go.
            if store.counts[.all] > 0 && !highlightsSelection {
                ToolbarItem(placement: .topBarTrailing) {
                    SortAndFilterMenu(counts: filterCounts)
                        .equatable()
                        .tint(TransmissionTheme.glassTint)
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

                    if !store.isServer {
                        Divider()

                        Button {
                            store.requestedAdd = .create
                        } label: {
                            Label("Create Torrent File…", systemImage: "plus.square.on.square")
                        }
                    }
                } label: {
                    Label("Add Transfer", systemImage: "plus")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.glassProminent)
                .tint(TransmissionTheme.glassTint)
            }

            // A menu of its own, because the color of the system's overflow button can't be set.
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if !servers.list.isEmpty {
                        ServerChoice()
                        Divider()
                    }
                    if store.counts[.all] > 0 {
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
                        if store.isAlertSuppressed(.removeCompleted) {
                            removeAllCompleted()
                        } else {
                            isConfirmingCleanup = true
                        }
                    } label: {
                        Label("Remove All Completed From List…", systemImage: "checkmark.circle.badge.xmark")
                    }
                    .disabled(store.counts.completedRemovable == 0)

                    Divider()

                    Button {
                        store.rowStyle = store.rowStyle == .detailed ? .compact : .detailed
                    } label: {
                        Label(
                            store.rowStyle == .detailed ? "Use Compact View" : "Use Detailed View",
                            systemImage: store.rowStyle == .detailed ? "rectangle.compress.vertical" : "rectangle.expand.vertical"
                        )
                    }

                    Menu {
                        ForEach(ListBarStyle.allCases) { style in
                            MenuChoice(style.title, isSelected: store.listBarStyle == style) {
                                store.listBarStyle = style
                            }
                        }
                    } label: {
                        Label("Progress Bar", systemImage: "square.grid.3x1.below.line.grid.1x2")
                    }

                    Button {
                        withAnimation(.snappy) {
                            store.useGroupsInList.toggle()
                        }
                    } label: {
                        Label(
                            store.useGroupsInList ? "Ungroup Transfers" : "Use Groups",
                            systemImage: "pin"
                        )
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .tint(TransmissionTheme.glassTint)
            }
            .visibilityPriority(.high)
        }
        .modifier(RenameAlert(request: $pendingRename))
        .focusedSceneValue(\.selectedTransferIDs, isSelecting ? selectedIDs : nil)
        .sheet(isPresented: $isShowingBatchInspector) {
            BatchInspectorSheet(ids: Array(selectedIDs))
        }
        .fullScreenCover(
            isPresented: Binding(get: { previewedURL != nil }, set: { if !$0 { previewedURL = nil } }),
            onDismiss: FilePreview.removeTextCopies
        ) {
            if let previewedURL {
                FilePreview(url: previewedURL).ignoresSafeArea()
            }
        }
        .alert("Remove \(store.counts.completedRemovable) completed transfers from the list?", isPresented: $isConfirmingCleanup) {
            Button("Remove From List") { removeAllCompleted() }
            Button("Remove and Don't Ask Again") {
                store.suppressAlert(.removeCompleted)
                removeAllCompleted()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their files stay where they are. Transfers that are still seeding stay in the list.")
        }
        .onChange(of: store.torrents.map(\.id)) { _, liveIDs in
            guard isSelecting else { return }
            let liveSet = Set(liveIDs)
            if liveSet.isEmpty {
                setSelecting(false)
            } else {
                selectedIDs.formIntersection(liveSet)
            }
        }
        .onDisappear {
            removalTask?.cancel()
            removalTask = nil
            pendingRemoval = nil
        }
    }

    private func removeAllCompleted() {
        let ids = store.completedTransfers.map(\.id)
        withAnimation(.snappy) {
            store.together { for id in ids { store.removeTorrent(id, deleteLocalData: false) } }
        }
    }

    private var subtitleText: String {
        [store.server?.name, statusText].compactMap(\.self).joined(separator: " • ")
    }

    private var statusText: String {
        if store.serverProblem != nil { return String(localized: "Not Connected") }
        if store.isServer && !store.hasReachedServer { return String(localized: "Connecting…") }
        if store.counts[.all] == 0 {
            return String(localized: "Ready")
        }
        var parts: [String] = []
        if store.downloadingTorrentCount > 0 { parts.append(String(localized: "\(store.downloadingTorrentCount) downloading")) }
        if store.seedingTorrentCount > 0 { parts.append(String(localized: "\(store.seedingTorrentCount) seeding")) }
        if parts.isEmpty {
            return String(localized: "\(store.counts[.all]) transfers")
        }
        return parts.joined(separator: " • ")
    }

    private func setSelecting(_ selecting: Bool) {
        removalTask?.cancel()
        removalTask = nil
        pendingRemoval = nil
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
                    label: String(localized: "Show"),
                    options: Self.mainFilters,
                    title: \.title,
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
                Label(store.selectedFilter.title, systemImage: store.selectedFilter.symbolName)
            }
            .glassButton()

            Spacer()

            if store.selectedFilter != .all {
                Button("Show All") {
                    withAnimation(.snappy) { store.selectedFilter = .all }
                }
            }
        }
    }

    private var filterChoices: some View { FilterChoices(counts: filterCounts) }

    private var filterCounts: [Int] { TransferFilter.allCases.map { store.counts[$0] } }

    private var transfersScrollView: some View {
        let items = store.filteredTorrents
        let canReorder = !store.useGroupsInList && store.sortOption == .queueOrder && store.sortAscending && !store.isFiltered && store.searchText.isEmpty && !isSelecting

        let added = items.first { $0.id == store.addedTorrentID }?.id

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    filterBar
                        .padding(.horizontal, 16)
                        .padding(.top, 6)

                    if let problem = store.serverProblem {
                        PauseNote(String(localized: "Not Connected"), message: problem)
                            .padding(.horizontal, 16)
                    }

                    if !store.isServer, let pause = store.backgroundCoordinator.pause {
                        PauseNote(String(localized: "Paused in the background"), message: pause.message) {
                            withAnimation(.snappy) { store.backgroundCoordinator.dismissPause() }
                        }
                        .padding(.horizontal, 16)
                    }

                    if let condition = store.holdReason, store.counts.hasHeld {
                        PauseNote(
                            condition.pausedTitle,
                            message: condition.pausedAdvice
                        )
                        .padding(.horizontal, 16)
                    }

                    if dynamicTypeSize.isAccessibilitySize && !isSelecting {
                        // In the list there is nothing behind it for glass to show.
                        GlobalSpeedAccessoryBar(largestTextSize: .accessibility1)
                            .frame(minHeight: 56)
                            .background(Color(.secondarySystemGroupedBackground), in: .capsule)
                            .padding(.horizontal, 16)
                    }

                    if case .group(let groupID) = store.groupFilter,
                       let group = store.groups.first(where: { $0.id == groupID }) {
                        HStack {
                            Label("Group: \(group.name)", systemImage: "circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(group.displayColor)
                            Spacer()
                            Button("Clear") {
                                store.groupFilter = .all
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 18)
                    } else if store.groupFilter == .none {
                        HStack {
                            Label("Group: None", systemImage: "circle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Clear") {
                                store.groupFilter = .all
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 18)
                    }

                    if let label = store.selectedLabelFilter {
                        HStack {
                            Label("Label: \(label)", systemImage: "tag.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Clear") {
                                store.selectedLabelFilter = nil
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 18)
                    }

                    if items.isEmpty {
                        Group {
                            if store.searchText.isEmpty {
                                ContentUnavailableView(
                                    store.selectedFilter.emptyTitle,
                                    systemImage: "line.3.horizontal.decrease.circle"
                                )
                            } else {
                                ContentUnavailableView {
                                    Label("No Results for “\(store.searchText)”", systemImage: "magnifyingglass")
                                } description: {
                                    Text(store.isFiltered ? "Only the transfers of the chosen filter were searched." : "Check the spelling or try a new search.")
                                } actions: {
                                    if store.isFiltered {
                                        Button("Search All Transfers") {
                                            withAnimation(.snappy) {
                                                store.clearFilters()
                                            }
                                        }
                                        .glassButton()
                                    }
                                }
                            }
                        }
                        .padding(.top, 48)
                    } else if store.useGroupsInList {
                        LazyVStack(spacing: 10) {
                            ForEach(store.grouped(items)) { section in
                                TransferGroupSectionHeader(
                                    section: section,
                                    isCollapsed: store.collapsedGroupSectionIDs.contains(section.id)
                                ) {
                                    withAnimation(.snappy) {
                                        store.collapsedGroupSectionIDs.formSymmetricDifference([section.id])
                                    }
                                }
                                if !store.collapsedGroupSectionIDs.contains(section.id) {
                                    ForEach(section.items) { item in
                                        transferRow(for: item)
                                    }
                                }
                            }
                        }
                        .dropsTransfers()
                        .padding(.horizontal, 16)
                        .padding(.bottom, isSelecting ? 84 : 24)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(items) { item in
                                transferRow(for: item)
                            }
                            .reorderable()
                        }
                        .reorderContainer(for: TorrentItem.self, isEnabled: canReorder) { difference in
                            var ordered = items
                            applyReorder(difference, to: &ordered)
                            store.reorderQueue(orderedIDs: ordered.map(\.id))
                        }
                        // The reorder container claims every drag over the list, also files from other apps.
                        .dropsTransfers()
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
                    .padding(.top, 20)
                    .padding(.bottom, 8)
                    // Cards fade out above the bar, so their text never mixes with the speeds.
                    .background {
                        let color = Color(.systemGroupedBackground)
                        LinearGradient(stops: [.init(color: color.opacity(0), location: 0), .init(color: color, location: 0.3)], startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea(edges: .bottom)
                            .allowsHitTesting(false)
                    }
            }
        }
        .background(Color(.systemGroupedBackground))
        .swipeActionsContainer()
    }

    @ViewBuilder
    private func rowContainer(for item: TorrentItem) -> some View {
        let isHighlighted = highlightsSelection && store.selectedTorrentID == item.id
        let isMultiSelected = selectedIDs.contains(item.id)
        let group = store.group(for: item)
        let pieces = store.listBarStyle == .pieces ? (store.listPieces[item.id]?.cells ?? []) : []
        let availability = store.listBarStyle == .availability ? (store.listAvailability[item.id]?.cells ?? []) : []
        let row = TransferRowView(
            item: item,
            isSelected: isSelecting ? isMultiSelected : isHighlighted,
            group: group,
            rowStyle: store.rowStyle,
            listBarStyle: store.listBarStyle,
            pieces: pieces,
            availability: availability,
            onTogglePlayPause: { store.togglePlayPause(item) }
        )
        .equatable()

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
                    row
                }
            }
            .buttonStyle(.plain)
            .modifier(SpokenTransfer(item: item, group: group?.name))
            .accessibilityRemoveTraits(isMultiSelected ? [] : .isSelected)
            .accessibilityAddTraits(isMultiSelected ? .isSelected : [])
        } else {
            Button {
                store.selectedTorrentID = item.id
            } label: {
                row
            }
            .buttonStyle(.plain)
            .modifier(SpokenTransfer(item: item, group: group?.name))
            .accessibilityAction(named: item.status.isActive ? "Pause" : "Resume") { store.togglePlayPause(item) }
            .accessibilityRemoveTraits(isHighlighted ? [] : .isSelected)
            .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        }
    }

    private func transferRow(for item: TorrentItem) -> some View {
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
                    askAboutRemoving([item])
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

    private func menu(for item: TorrentItem) -> some View {
        TransferMenu(
            state: store.menuState(for: item),
            rename: { pendingRename = RenameRequest($0) },
            remove: { askAboutRemoving([$0]) },
            removeWithPrompt: { askAboutRemoving([$0], forcePrompt: true) },
            quickLook: { previewTransfer($0) }
        )
        .equatable()
    }

    private func previewTransfer(_ item: TorrentItem) {
        guard let url = store.quickLookURL(for: item) else {
            store.activeAlertMessage = String(localized: "Nothing of this transfer is ready to preview yet.")
            return
        }
        Task {
            if QLPreviewController.canPreview(url as NSURL) {
                previewedURL = url
            } else if let copy = await FilePreview.textCopy(of: url) {
                previewedURL = copy
            } else {
                store.activeAlertMessage = String(localized: "iOS can't preview this file directly. Open the transfer's Files tab to share or play it.")
            }
        }
    }

    private func askAboutRemoving(_ items: [TorrentItem], forcePrompt: Bool = false) {
        guard !items.isEmpty else { return }
        guard forcePrompt || store.shouldPromptBeforeRemoving(items) else {
            withAnimation(.snappy) {
                store.together {
                    for item in items { store.removeTorrent(item.id, deleteLocalData: false) }
                }
                if isSelecting { setSelecting(false) }
            }
            return
        }
        let wasSelecting = isSelecting
        removalTask?.cancel()
        removalTask = Task {
            let request = await store.removalRequest(for: items)
            guard !Task.isCancelled, isSelecting == wasSelecting else { return }
            if let request {
                let liveIDs = Set(store.torrents.map(\.id))
                guard request.ids.contains(where: { liveIDs.contains($0) }) else { return }
                pendingRemoval = request
            }
        }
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
            HStack(spacing: 2) {
                Button {
                    store.startTorrents(Array(selectedIDs))
                } label: {
                    Image(systemName: "play.fill")
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Resume Selected")

                Button {
                    store.together { for id in selectedIDs { store.stopTorrent(id) } }
                } label: {
                    Image(systemName: "pause.fill")
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Pause Selected")

                Button {
                    store.together { for id in selectedIDs { store.verifyTorrent(id) } }
                } label: {
                    Image(systemName: "checkmark.shield")
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Verify Selected")

                Button {
                    store.requestMove(Array(selectedIDs))
                } label: {
                    Image(systemName: "arrow.right.doc.on.clipboard")
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Move Selected Data Files")

                Button {
                    isShowingBatchInspector = true
                } label: {
                    Image(systemName: "info.circle")
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Inspect Selected Transfers")

                Spacer(minLength: 4)

                ViewThatFits(in: .horizontal) {
                    Text("\(selectedIDs.count) selected")
                        .fixedSize()
                    Text(selectedIDs.count.formatted())
                        .fixedSize()
                }
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(selectedIDs.count) selected")

                Spacer(minLength: 4)

                Button(role: .destructive) {
                    askAboutRemoving(store.torrents.filter { selectedIDs.contains($0.id) })
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Remove Selected")
                .removalQuestion($pendingRemoval) { setSelecting(false) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .tint(TransmissionTheme.glassTint)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    private var emptyStateView: some View {
        // Scrolls where a half-open iPhone Duo or large text leaves too little height.
        ViewThatFits(in: .vertical) {
            emptyState
            ScrollView {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    @ViewBuilder
    private var emptyState: some View {
        if let problem = store.serverProblem {
            ContentUnavailableView {
                Label("Not Connected", systemImage: "server.rack")
            } description: {
                Text(problem)
            } actions: {
                Button("Try Again") { store.refreshSnapshot() }
                    .glassButton()
            }
        } else if store.isServer && !store.hasReachedServer {
            ProgressView("Connecting…")
        } else {
            emptyStateContent
        }
    }

    private var emptyStateContent: some View {
        VStack(spacing: 14) {
            // Exported from AppIcon.icon, because iOS gives an app no large enough image of its own icon.
            Image(decorative: "TransmissionIcon")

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
            Button { store.requestedAdd = .magnet } label: { emptyStateLabel("Open Magnet Link", icon: "link") }
                .buttonStyle(.glassProminent)
                .tint(TransmissionTheme.accentRed)
            Group {
                Button { store.requestedAdd = .file } label: { emptyStateLabel("Open Torrent File", icon: "doc.badge.plus") }
                if !store.isServer {
                    Button { store.requestedAdd = .create } label: { emptyStateLabel("Create Torrent File", icon: "plus.square.on.square") }
                }
            }
            .glassButton()
        }
    }

    private func emptyStateLabel(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
            Text(title)
        }
        .fontWeight(.semibold)
        .frame(maxWidth: .infinity)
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

/// The card as VoiceOver reads it: the name, then its state, instead of every piece of text on its own.
private struct SpokenTransfer: ViewModifier {
    let item: TorrentItem
    let group: String?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(item.name)
            .accessibilityValue(voiceOverEnabled ? details.formatted(.list(type: .and, width: .narrow)) : "")
    }

    private var details: [String] {
        let status = item.statusLine
        let progress = TRFormat.percent(item.displayProgress)
        var parts = status.contains(progress) ? [status] : [status, progress]
        if item.downloadSpeed > 0 { parts.append(String(localized: "Download speed \(TRFormat.compactSpeed(item.downloadSpeed))")) }
        if item.uploadSpeed > 0 { parts.append(String(localized: "Upload speed \(TRFormat.compactSpeed(item.uploadSpeed))")) }
        if let group { parts.append(String(localized: "Group: \(group)")) }
        if item.priority == .high { parts.append(String(localized: "High priority")) }
        if item.priority == .low { parts.append(String(localized: "Low priority")) }
        if item.isPrivate { parts.append(String(localized: "Private")) }
        return parts
    }
}

private struct FilterChoices: View {
    let counts: [Int]
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        ForEach(Array(zip(TransferFilter.allCases, counts)), id: \.0) { filter, count in
            MenuChoice("\(filter.title) (\(count))", isSelected: store.selectedFilter == filter) {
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
                        option.title,
                        subtitle: store.sortOption == option ? (store.sortAscending ? String(localized: "Ascending") : String(localized: "Descending")) : nil,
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
                    MenuChoice(String(localized: "All Groups"), isSelected: store.groupFilter == .all) {
                        store.groupFilter = .all
                    }
                    MenuChoice(String(localized: "None", comment: "Ungrouped transfers."), isSelected: store.groupFilter == .none) {
                        store.groupFilter = .none
                    }
                    ForEach(store.groups) { group in
                        MenuChoice(group.name, color: group.displayColor, isSelected: store.groupFilter == .group(group.id)) {
                            store.groupFilter = .group(group.id)
                        }
                    }
                }
            }

            if !store.labels.isEmpty {
                Section("Label Filter") {
                    MenuChoice(String(localized: "All Labels"), isSelected: store.selectedLabelFilter == nil) {
                        store.selectedLabelFilter = nil
                    }
                    ForEach(store.labels, id: \.self) { label in
                        MenuChoice(label, isSelected: store.selectedLabelFilter == label) {
                            store.selectedLabelFilter = label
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

/// Explains why transfers stopped when nobody paused them.
private struct PauseNote: View {
    let title: String
    let message: String
    let dismiss: (() -> Void)?

    init(_ title: String, message: String, dismiss: (() -> Void)? = nil) {
        self.title = title
        self.message = message
        self.dismiss = dismiss
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "pause.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let dismiss {
                Button("Close", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .padding(-10)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
    }
}

/// Collapsible section header for Mac-style "Use Groups" view in the transfer list.
private struct TransferGroupSectionHeader: View {
    let section: TransferGroupSection
    let isCollapsed: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Circle()
                    .fill(section.group?.displayColor ?? Color.secondary.opacity(0.45))
                    .frame(width: 9, height: 9)

                Text(section.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(section.items.count.formatted())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.07), in: Capsule())

                Spacer(minLength: 4)

                if section.downloadSpeed > 0 || section.uploadSpeed > 0 {
                    HStack(spacing: 6) {
                        if section.downloadSpeed > 0 {
                            Text("↓ \(TRFormat.compactSpeed(section.downloadSpeed))")
                                .foregroundStyle(TransmissionTheme.downloadingText)
                        }
                        if section.uploadSpeed > 0 {
                            Text("↑ \(TRFormat.compactSpeed(section.uploadSpeed))")
                                .foregroundStyle(TransmissionTheme.seedingText)
                        }
                    }
                    .font(.caption2.monospacedDigit().weight(.semibold))
                } else if section.ratio >= 0 {
                    Text("Ratio \(TRFormat.ratio(section.ratio))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(section.title), \(section.items.count) transfers")
        .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
    }
}
