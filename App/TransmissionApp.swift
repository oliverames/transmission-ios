import SwiftUI
import UIKit
import UserNotifications

final class TransmissionAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BackgroundTransferCoordinator.shared.registerBackgroundTasks()
        // iOS can launch the app without a window for background work, Siri and widget buttons,
        // so the engine must not wait for the first view.
        TransmissionStore.shared.connectToSystem()
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if let item = options.shortcutItem {
            QuickAction.perform(item)
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = QuickActionSceneDelegate.self
        return configuration
    }
}

extension TransmissionAppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let hash = response.notification.request.content.userInfo["hash"] as? String {
            Task { @MainActor in
                Servers.shared.show(nil)
                TransmissionStore.shared.openTransfer(hash: hash)
            }
        } else if response.notification.request.content.userInfo["feeds"] != nil {
            Task { @MainActor in
                Servers.shared.show(nil)
                TransmissionStore.shared.requestedSettings = .feeds
            }
        }
        completionHandler()
    }
}

/// Home Screen quick actions, listed in Info.plist.
enum QuickAction: String {
    case addMagnet = "add-magnet"
    case openFile = "open-file"
    case pauseAll = "pause-all"

    @MainActor
    @discardableResult
    static func perform(_ item: UIApplicationShortcutItem) -> Bool {
        guard let action = QuickAction(rawValue: item.type) else { return false }
        switch action {
        case .addMagnet: Servers.shared.store.requestedAdd = .magnet
        case .openFile: Servers.shared.store.requestedAdd = .file
        case .pauseAll: TransmissionStore.shared.pauseAll()
        }
        return true
    }
}

final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem
    ) async -> Bool {
        QuickAction.perform(shortcutItem)
    }
}

@main
struct TransmissionApp: App {
    @UIApplicationDelegateAdaptor(TransmissionAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    private let servers = Servers.shared
    private var store: TransmissionStore { servers.store }

    init() {
        #if DEBUG
        if TourSearchTint.variant == "E" { UINavigationBar.appearance().tintColor = UIColor(TransmissionTheme.glassTint) }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(servers)
                // Nothing that is open belongs to the other's transfers.
                .id(ObjectIdentifier(servers.store))
                .tint(TransmissionTheme.actionTint)
                .onOpenURL { url in
                    if url.scheme?.lowercased() == TransferLink.scheme { servers.show(nil) }
                    store.handleIncomingURL(url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if store.isServer { store.handleScenePhase(newPhase) }
                    TransmissionStore.shared.handleScenePhase(newPhase)
                }
        }
        .commands {
            TransferCommands(store: store)
        }
    }
}

extension FocusedValues {
    /// The transfers checked in the list while selecting several.
    @Entry var selectedTransferIDs: Set<Int>?
}

/// The iPad menu bar and hardware keyboard shortcuts, matching Transmission for Mac.
private struct TransferCommands: Commands {
    let store: TransmissionStore

    @FocusedValue(\.selectedTransferIDs) private var checkedIDs

    /// The checked transfers while selecting several, else the open one.
    private var selected: [TorrentItem] {
        let ids = checkedIDs ?? store.selectedTorrentID.map { [$0] } ?? []
        guard !ids.isEmpty else { return [] }
        return store.torrents.filter { ids.contains($0.id) }
    }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open Torrent File…", systemImage: "doc.badge.plus") { store.requestedAdd = .file }
                .keyboardShortcut("o")
            Button("Open Magnet Link…", systemImage: "link") { store.requestedAdd = .magnet }
                .keyboardShortcut("u")
            Button("Open Torrent Address…", systemImage: "globe") { store.requestedAdd = .url }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            Button("Create Torrent File…", systemImage: "plus.square.on.square") { store.requestedAdd = .create }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(store.isServer)
        }
        CommandMenu("Transfers") {
            let active = selected.filter(\.status.isActive)
            Button(active.isEmpty ? "Resume Selected" : "Pause Selected", systemImage: "playpause.fill") {
                store.together { for item in active.isEmpty ? selected : active { store.togglePlayPause(item) } }
            }
            .keyboardShortcut("p")
            .disabled(selected.isEmpty)
            Button("Verify Selected", systemImage: "checkmark.shield") {
                store.together { for item in selected { store.verifyTorrent(item.id) } }
            }
            .disabled(selected.isEmpty)
            Divider()
            Button("Pause All", systemImage: "pause.fill") { store.pauseAll() }
                .keyboardShortcut(".", modifiers: [.command, .option])
            Button("Resume All", systemImage: "play.fill") { store.startAll() }
                .keyboardShortcut("/", modifiers: [.command, .option])
            Divider()
            Toggle("Speed Limit Mode", systemImage: "tortoise", isOn: Binding(
                get: { store.settings.altSpeedEnabled },
                set: { store.setSpeedLimitMode($0) }
            ))
            .keyboardShortcut("t", modifiers: [.command, .option])
        }
        CommandGroup(after: .toolbar) {
            Toggle("Use Groups", isOn: Binding(
                get: { store.useGroupsInList },
                set: { store.useGroupsInList = $0 }
            ))
            Picker("Progress Bar", selection: Binding(
                get: { store.listBarStyle },
                set: { store.listBarStyle = $0 }
            )) {
                ForEach(ListBarStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
        }
    }
}
