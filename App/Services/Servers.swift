import Foundation
import Observation

/// A Transmission server elsewhere. Its password is in the keychain.
struct Server: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var address: URL
    var username = ""

    /// Makes the RPC's address from what people type, such as `nas.local`, or the web interface's address.
    static func address(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasScheme = text.contains("://")
        guard !text.isEmpty, !text.contains(where: \.isWhitespace),
              var parts = URLComponents(string: hasScheme ? text : "http://\(text)"),
              ["http", "https"].contains(parts.scheme?.lowercased()), parts.host?.isEmpty == false else { return nil }
        // A full address says its port, or means the usual one of the web.
        if !hasScheme, parts.port == nil { parts.port = 9091 }
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/web") { path.removeLast(4) }
        if path.isEmpty { path = "/transmission" }
        parts.path = path.hasSuffix("/rpc") ? path : path + "/rpc"
        return parts.url
    }

    /// Whether others on the way can read the password.
    var isUnencrypted: Bool { address.scheme?.lowercased() != "https" }

    var shownAddress: String {
        let host = address.host() ?? ""
        return address.port.map { "\(host):\($0)" } ?? host
    }

    fileprivate var defaultsName: String { "server-\(id.uuidString)" }
}

/// The servers this app knows, and whether it shows one of them or this device.
@MainActor
@Observable
final class Servers {
    static let shared = Servers()

    private(set) var list: [Server] = []
    /// What the screens show and change now.
    private(set) var store = TransmissionStore.shared

    @ObservationIgnored private let defaults: UserDefaults
    private static let listKey = "servers", shownKey = "shownServer"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        list = defaults.data(forKey: Self.listKey).flatMap { try? JSONDecoder().decode([Server].self, from: $0) } ?? []
        if let shown = defaults.string(forKey: Self.shownKey) { show(UUID(uuidString: shown)) }
    }

    var shownID: UUID? { store.server?.id }

    /// - Parameter id: A server, or `nil` for this device.
    func show(_ id: UUID?) {
        guard id != shownID else { return }
        store.stopWatchingServer()
        let server = list.first { $0.id == id }
        store = server.map(Self.store) ?? .shared
        defaults.set(server?.id.uuidString, forKey: Self.shownKey)
    }

    /// Adds a server, or changes the one with the same ID.
    func save(_ server: Server, password: String) throws {
        try Keychain.set(password, for: server.id.uuidString)
        if let index = list.firstIndex(where: { $0.id == server.id }) { list[index] = server } else { list.append(server) }
        saveList()
        if shownID == server.id {
            store.stopWatchingServer()
            store = Self.store(for: server)
        }
    }

    func remove(_ server: Server) {
        if shownID == server.id { show(nil) }
        list.removeAll { $0.id == server.id }
        saveList()
        Keychain.remove(server.id.uuidString)
        UserDefaults.standard.removePersistentDomain(forName: server.defaultsName)
    }

    func password(of server: Server) -> String { Keychain.value(for: server.id.uuidString) ?? "" }

    private func saveList() { defaults.set(try? JSONEncoder().encode(list), forKey: Self.listKey) }

    private static func store(for server: Server) -> TransmissionStore {
        TransmissionStore(
            server: server, password: Keychain.value(for: server.id.uuidString) ?? "",
            defaults: UserDefaults(suiteName: server.defaultsName) ?? .standard
        )
    }
}

/// The passwords of servers. They stay on this device.
enum Keychain {
    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "TransmissionServer", kSecAttrAccount: account]
    }

    static func value(for account: String) -> String? {
        var query = query(account)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, for account: String) throws {
        guard !value.isEmpty else {
            remove(account)
            return
        }
        let data = Data(value.utf8)
        let updateStatus = SecItemUpdate(
            query(account) as CFDictionary,
            [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        if updateStatus != errSecItemNotFound {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(updateStatus))
        }
        var item = query(account)
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func remove(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}
