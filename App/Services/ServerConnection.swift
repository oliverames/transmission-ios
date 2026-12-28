import Foundation

/// Talks to a Transmission server elsewhere over its RPC. Speaks JSON-RPC to version 4.1 and later, and the older protocol
/// to earlier ones.
actor ServerConnection {
    enum Problem: LocalizedError, Equatable {
        case wrongPassword
        case notAllowed
        case notTransmission
        case http(Int)
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .wrongPassword: String(localized: "The server didn't accept the user name or password.")
            case .notAllowed: String(localized: "The server doesn't allow this device. Add its address to the server's allowed addresses.")
            case .notTransmission: String(localized: "No Transmission server answers at this address.")
            case .http(let code): String(localized: "HTTP error \(String(code))")
            case .refused(let reason): String(localized: "The server refused: \(reason)")
            }
        }
    }

    enum Dialect: Sendable { case legacy, current }

    typealias Parameters = [String: any Sendable]

    private let address: URL
    private let authorization: String?
    private let network: URLSession
    private let onlyDialect: Dialect?
    private var dialect = Dialect.legacy
    private var sessionID = ""
    private var lastID = 0
    private var ids: [String: Int] = [:]
    private var hashes: [Int: String] = [:]

    /// - Parameter onlyDialect: Uses this protocol whatever the server says, for tests.
    init(address: URL, username: String, password: String, onlyDialect: Dialect? = nil) {
        self.address = address
        self.onlyDialect = onlyDialect
        authorization = username.isEmpty && password.isEmpty
            ? nil : "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
        let configuration = URLSessionConfiguration.ephemeral
        // Each request has its own, and the shorter one counts.
        configuration.timeoutIntervalForRequest = Self.longWait
        configuration.waitsForConnectivity = false
        network = URLSession(configuration: configuration, delegate: StaysOnServer(), delegateQueue: nil)
    }

    deinit { network.finishTasksAndInvalidate() }

    private static let longWait: TimeInterval = 300
    /// The server answers these once the work is done.
    private static let slowMethods: Set = ["torrent_set_location", "blocklist_update", "port_test"]

    /// Names are the current ones, and are translated for older servers.
    @discardableResult
    func call(_ method: String, _ parameters: Parameters = [:]) async throws -> RPCObject {
        // The first answer brings the ID that later requests need. A server can change it at any time.
        for _ in 0..<3 {
            let used = onlyDialect ?? dialect
            var request = URLRequest(url: address)
            request.httpMethod = "POST"
            request.timeoutInterval = Self.slowMethods.contains(method) ? Self.longWait : 20
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(sessionID, forHTTPHeaderField: "X-Transmission-Session-Id")
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
            request.httpBody = try body(method, parameters, in: used)
            let (data, response) = try await network.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw Problem.notTransmission }
            switch response.statusCode {
            case 200: return try Self.result(of: data)
            case 204: return RPCObject()
            case 409:
                guard let id = response.value(forHTTPHeaderField: "X-Transmission-Session-Id") else { throw Problem.notTransmission }
                sessionID = id
                let version = response.value(forHTTPHeaderField: "X-Transmission-Rpc-Version") ?? ""
                dialect = (Int(version.prefix { $0 != "." }) ?? 0) >= 6 ? .current : .legacy
            case 401: throw Problem.wrongPassword
            case 403, 421: throw Problem.notAllowed
            case 300..<400, 404, 405: throw Problem.notTransmission
            default: throw Problem.http(response.statusCode)
            }
        }
        throw Problem.notTransmission
    }

    /// The number that stands for a transfer here, as long as this connection exists.
    func id(for hash: String) -> Int {
        if let id = ids[hash] { return id }
        let id = ids.count + 1
        ids[hash] = id
        hashes[id] = hash
        return id
    }

    func hashes(_ ids: [Int]) -> [String] { ids.compactMap { hashes[$0] } }

    /// Runs a method on some transfers. Without any, a server would take it for all of them.
    func command(_ method: String, _ ids: [Int], _ parameters: Parameters = [:]) async throws {
        let hashes = hashes(ids)
        guard !hashes.isEmpty else { return }
        var parameters = parameters
        parameters["ids"] = hashes
        try await call(method, parameters)
    }

    private func body(_ method: String, _ parameters: Parameters, in dialect: Dialect) throws -> Data {
        lastID += 1
        let message: [String: Any]
        switch dialect {
        case .current:
            message = ["jsonrpc": "2.0", "method": method, "params": parameters, "id": lastID]
        case .legacy:
            var arguments = Dictionary(uniqueKeysWithValues: parameters.map { (LegacyName.parameter($0), $1) })
            if method == "torrent_get", let fields = parameters["fields"] as? [String] {
                arguments["fields"] = fields.map(LegacyName.field)
            }
            if arguments["encryption"] as? String == "allowed" { arguments["encryption"] = "tolerated" }
            message = ["method": LegacyName.kebab(method), "arguments": arguments, "tag": lastID]
        }
        return try JSONSerialization.data(withJSONObject: message)
    }

    static func result(of data: Data) throws -> RPCObject {
        guard let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem.notTransmission }
        if let error = answer["error"] as? [String: Any] {
            let details = (error["data"] as? [String: Any])?["error_string"] as? String
            throw Problem.refused(details ?? error["message"] as? String ?? "")
        }
        if let result = answer["result"] as? [String: Any] { return RPCObject(result) }
        guard let result = answer["result"] as? String else { throw Problem.notTransmission }
        guard result == "success" else { throw Problem.refused(result) }
        return RPCObject(answer["arguments"] as? [String: Any] ?? [:])
    }
}

/// A redirect to another host would hand it the password.
private final class StaysOnServer: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

/// How servers before 4.1 spell the current names.
enum LegacyName {
    private static let camelParameters: Set = [
        "bandwidth_priority", "download_limit", "download_limited", "honors_session_limits", "queue_position", "seed_idle_limit",
        "seed_idle_mode", "seed_ratio_limit", "seed_ratio_limited", "seed_ratio_mode", "tracker_list", "upload_limit", "upload_limited",
    ]
    private static let kebabFields: Set = ["file_count", "peer_limit", "primary_mime_type"]

    static func parameter(_ name: String) -> String {
        camelParameters.contains(name) ? camel(name) : name.hasPrefix("sequential_download") ? name : kebab(name)
    }

    static func field(_ name: String) -> String {
        kebabFields.contains(name) ? kebab(name) : name.hasPrefix("sequential_download") || name == "webseeds_ex" ? name : camel(name)
    }

    static func kebab(_ name: String) -> String { name.replacing("_", with: "-") }

    private static func camel(_ name: String) -> String {
        let words = name.split(separator: "_")
        // The only abbreviation in capitals.
        return words.dropFirst().reduce(String(words.first ?? "")) { $0 + ($1 == "utp" ? "UTP" : $1.capitalized) }
    }

    /// Turns either old spelling into the current one.
    static func current(_ name: String) -> String {
        var result = ""
        var lastWasLower = false
        for character in name {
            if character == "-" {
                result.append("_")
                lastWasLower = false
            } else {
                if character.isUppercase, lastWasLower { result.append("_") }
                result += character.lowercased()
                lastWasLower = !character.isUppercase && character != "_"
            }
        }
        return result
    }
}

/// An object from the server. Reads values under their current names, whatever the server calls them.
/// Safe to hand over, because what `JSONSerialization` reads never changes.
struct RPCObject: @unchecked Sendable {
    private let values: [String: Any]

    init(_ values: [String: Any] = [:]) {
        self.values = Dictionary(values.map { (LegacyName.current($0), $1) }) { first, _ in first }
    }

    subscript(object name: String) -> RPCObject? { (values[name] as? [String: Any]).map(RPCObject.init) }
    subscript(objects name: String) -> [RPCObject] { (values[name] as? [[String: Any]] ?? []).map(RPCObject.init) }
    subscript(numbers name: String) -> [Int]? { (values[name] as? [NSNumber])?.map(\.intValue) }
    subscript(texts name: String) -> [String] { values[name] as? [String] ?? [] }

    func has(_ name: String) -> Bool { values[name] != nil }
    func text(_ name: String) -> String { values[name] as? String ?? "" }
    func flag(_ name: String, _ standard: Bool = false) -> Bool { (values[name] as? NSNumber)?.boolValue ?? standard }
    func double(_ name: String, _ standard: Double = 0) -> Double { (values[name] as? NSNumber)?.doubleValue ?? standard }

    func int(_ name: String, _ standard: Int = 0) -> Int { (values[name] as? NSNumber)?.intValue ?? standard }
    func bytes(_ name: String) -> UInt64 { UInt64(max(0, (values[name] as? NSNumber)?.int64Value ?? 0)) }

    func date(_ name: String) -> Date? {
        let seconds = double(name)
        return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
    }
}
