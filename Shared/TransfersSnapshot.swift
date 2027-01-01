import Foundation

/// What the widgets and controls show. The app writes it to the shared app group container.
struct TransfersSnapshot: Codable, Equatable, Sendable {
    struct Transfer: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        let progress: Double
        let state: State

        enum State: String, Codable, Sendable {
            case downloading, seeding, verifying, paused
        }
    }

    var transfers: [Transfer] = []
    var downloadingCount = 0
    var seedingCount = 0
    var totalCount = 0
    /// Progress of the downloads together, or 1 when nothing is downloading.
    var overallProgress = 1.0
    var speedLimitsEnabled = false
    var updatedAt = Date.distantPast

    private static let fileURL: URL? = {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "TRAppGroupIdentifier") as? String else { return nil }
        return FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appending(path: "transfers.json")
    }()

    /// Nil until the app has run once, or when it was signed without its app group.
    static func load() -> TransfersSnapshot? {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(TransfersSnapshot.self, from: data)
    }

    func save() {
        guard let fileURL = Self.fileURL, let data = try? JSONEncoder().encode(self) else { return }
        // Readable while the phone is locked, because Lock Screen widgets are drawn then.
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static let sample = TransfersSnapshot(
        transfers: [
            .init(id: "1", name: "Ubuntu 26.04.1 LTS Desktop (ARM64)", progress: 0.69, state: .downloading),
            .init(id: "2", name: "Debian 13 Netinst", progress: 1, state: .seeding),
            .init(id: "3", name: "Blender Open Movie", progress: 0.32, state: .paused)
        ],
        downloadingCount: 1, seedingCount: 1, totalCount: 3, overallProgress: 0.69, updatedAt: .now
    )
}
