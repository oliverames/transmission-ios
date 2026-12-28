import SwiftUI

/// The categories of the Mac app's settings window, in its order, with Feeds, Storage and About added.
enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, transfers, groups, feeds, bandwidth, storage, peers, network, remote, servers, about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .transfers: String(localized: "Transfers")
        case .groups: String(localized: "Groups")
        case .feeds: String(localized: "Feeds")
        case .bandwidth: String(localized: "Bandwidth")
        case .storage: String(localized: "Storage")
        case .peers: String(localized: "Peers")
        case .network: String(localized: "Network")
        case .remote: String(localized: "Remote")
        case .servers: String(localized: "Servers")
        case .about: String(localized: "About")
        }
    }

    /// The Mac toolbar's symbols, filled to read well on a colored tile.
    var symbolName: String {
        switch self {
        case .general: "gearshape.fill"
        case .transfers: "arrow.up.arrow.down"
        case .groups: "pin.fill"
        case .feeds: "dot.radiowaves.up.forward"
        case .bandwidth: "speedometer"
        case .storage: "internaldrive.fill"
        case .peers: "person.2.fill"
        case .network: "network"
        case .remote: "antenna.radiowaves.left.and.right"
        case .servers: "server.rack"
        case .about: "info"
        }
    }

    var color: Color {
        switch self {
        case .general, .about: .gray
        case .transfers: .blue
        case .groups: .orange
        case .feeds: .pink
        case .bandwidth: .teal
        case .storage: .brown
        case .peers: .green
        case .network: .indigo
        case .remote: .purple
        case .servers: .cyan
        }
    }
}

/// A list of categories. Where there is room, such as an open iPhone Duo, the chosen page shows beside it.
struct SettingsView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(TransmissionStore.self) private var store
    @State private var selection: SettingsCategory? = Self.initialSelection
    /// Outlives the selection, so going back doesn't swap the page while it slides away.
    @State private var page: SettingsCategory = Self.initialSelection ?? .general
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: compactColumn) {
            SettingsCategoryList(selection: listSelection)
                .navigationTitle("Settings")
                .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 400)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            // A new identity per category, so a page opened from one never stays above another.
            NavigationStack {
                SettingsPage(category: page)
            }
            .id(page)
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: store.requestedSettings, initial: true) { _, category in
            guard let category else { return }
            store.requestedSettings = nil
            listSelection.wrappedValue = category
        }
        // iOS hides the list when it resizes the window, and there is no button here to bring it back.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { columnVisibility = .all }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { _ in
            if scenePhase == .active { columnVisibility = .all }
        }
    }

    /// Side by side, a page always shows, so its category is always highlighted.
    private var listSelection: Binding<SettingsCategory?> {
        Binding(
            get: { selection ?? (horizontalSizeClass == .regular ? page : nil) },
            set: {
                selection = $0
                if let category = $0 { page = category }
            }
        )
    }

    /// Follows the selection: going back in a single column clears it.
    private var compactColumn: Binding<NavigationSplitViewColumn> {
        Binding(
            get: { selection == nil ? .sidebar : .detail },
            set: { if $0 == .sidebar { selection = nil } }
        )
    }

    private static var initialSelection: SettingsCategory? {
        #if DEBUG
        let prefix = "--review-screen=settings-"
        return ProcessInfo.processInfo.arguments.first { $0.hasPrefix(prefix) }
            .flatMap { SettingsCategory(rawValue: String($0.dropFirst(prefix.count))) }
        #else
        return nil
        #endif
    }
}

private struct SettingsCategoryList: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(Servers.self) private var servers
    @Binding var selection: SettingsCategory?

    var body: some View {
        List(selection: $selection) {
            if let server = store.server { serverSections(server) } else { deviceSections }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func serverSections(_ server: Server) -> some View {
        Section(server.name) {
            row(.transfers)
            row(.groups, value: store.groups.isEmpty ? nil : store.groups.count.formatted())
            row(.bandwidth, value: store.settings.altSpeedEnabled ? String(localized: "Limited") : nil)
            row(.peers)
            row(.network)
        }
        Section("App") {
            row(.general)
            row(.servers, value: server.name)
            row(.about)
        }
    }

    @ViewBuilder
    private var deviceSections: some View {
        Section("App") {
            row(.general)
        }
        Section("Downloads") {
            row(.transfers)
            row(.groups, value: store.groups.isEmpty ? nil : store.groups.count.formatted())
            row(.feeds, value: store.feeds.list.matches.isEmpty ? nil : store.feeds.list.matches.count.formatted())
            row(.bandwidth, value: store.settings.altSpeedEnabled ? String(localized: "Limited") : nil)
            row(.storage)
        }
        Section("Connections") {
            row(.peers)
            row(.network)
            row(.remote, value: store.settings.rpcEnabled ? String(localized: "On") : String(localized: "Off"))
            row(.servers, value: servers.list.isEmpty ? nil : servers.list.count.formatted())
        }
        Section("More") {
            row(.about)
        }
    }

    private func row(_ category: SettingsCategory, value: String? = nil) -> some View {
        NavigationLink(value: category) {
            SettingsCategoryLabel(category: category, value: value)
        }
    }
}

private struct SettingsCategoryLabel: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let category: SettingsCategory
    let value: String?

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 16))
        layout {
            SettingsIcon(symbolName: category.symbolName, color: category.color)
            Text(category.title)
            if let value {
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Text(value)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A white symbol on a colored tile, as in the Settings app.
private struct SettingsIcon: View {
    let symbolName: String
    let color: Color
    @ScaledMetric(relativeTo: .body) private var scaledSide: CGFloat = 30

    var body: some View {
        let side = min(scaledSide, 36)
        Image(systemName: symbolName)
            .font(.system(size: side * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(color.gradient, in: .rect(cornerRadius: side * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct SettingsPage: View {
    let category: SettingsCategory
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        page
            // Until the server says what its settings are, none can be changed.
            .disabled(store.isServer && !store.hasReachedServer && [.transfers, .bandwidth, .peers, .network].contains(category))
    }

    @ViewBuilder
    private var page: some View {
        switch category {
        case .general: GeneralSettingsView()
        case .transfers: TransfersSettingsView()
        case .groups: GroupsSettingsView()
        case .feeds: FeedsSettingsView()
        case .bandwidth: BandwidthSettingsView()
        case .storage: StorageSettingsView()
        case .peers: PeersSettingsView()
        case .network: NetworkSettingsView()
        case .remote: RemoteSettingsView()
        case .servers: ServersSettingsView()
        case .about: AboutSettingsView()
        }
    }
}

extension View {
    func settingsPageTitle(_ category: SettingsCategory) -> some View {
        navigationTitle(category.title)
            .navigationBarTitleDisplayMode(.inline)
    }
}
