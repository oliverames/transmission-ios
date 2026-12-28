import AppIntents
import CoreSpotlight

/// A transfer as Siri, Shortcuts and Spotlight see it. The info hash is the same on every launch and device.
struct TransferEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Transfer"
    static let defaultQuery = TransferEntityQuery()

    let id: String

    @Property(title: "Name", indexingKey: \.title)
    var name: String

    @Property(title: "Status")
    var status: String

    @Property(title: "Percent Complete")
    var percentComplete: Double

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(status)", image: .init(systemName: "arrow.up.arrow.down.circle"))
    }

    init(_ item: TorrentItem) {
        id = item.hashString
        name = item.name
        status = item.status.label
        percentComplete = item.displayProgress * 100
    }
}

struct TransferEntityQuery: EntityStringQuery, IndexedEntityQuery {
    @MainActor
    private func all() -> [TransferEntity] {
        TransmissionStore.shared.refreshSnapshot()
        return TransmissionStore.shared.torrents.map(TransferEntity.init)
    }

    func entities(for identifiers: [String]) async throws -> [TransferEntity] {
        let wanted = Set(identifiers)
        return await all().filter { wanted.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [TransferEntity] {
        await all().filter { $0.name.localizedStandardContains(string) }
    }

    func suggestedEntities() async throws -> [TransferEntity] {
        await all()
    }

    func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
        let found = try await entities(for: identifiers)
        let missing = Set(identifiers).subtracting(found.map(\.id))
        let index = CSSearchableIndex.default()
        try await index.deleteAppEntities(identifiedBy: Array(missing), ofType: TransferEntity.self)
        try await index.indexAppEntities(found)
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        try await CSSearchableIndex.default().indexAppEntities(all())
    }
}

/// Keeps Spotlight and the names Siri knows in step with the transfer list.
@MainActor
final class TransferSpotlightIndex {
    private var indexed: [String: String]?
    private var isUpdating = false
    /// Whether the last list it was given isn't in the index yet.
    private(set) var isBehind = false
    private var nextAttempt = Date.distantPast

    /// Called again while it is behind, so a change that arrives during an update, or a failed update, is picked up later.
    func sync(_ torrents: [TorrentItem]) {
        let current = Dictionary(torrents.map { ($0.hashString, $0.name) }, uniquingKeysWith: { first, _ in first })
        isBehind = current != indexed
        guard isBehind, !isUpdating, Date() >= nextAttempt else { return }
        isUpdating = true
        let removed = indexed.map { Set($0.keys).subtracting(current.keys) }
        let entities = torrents.map(TransferEntity.init)
        Task {
            defer { isUpdating = false }
            do {
                let index = CSSearchableIndex.default()
                if let removed {
                    if !removed.isEmpty {
                        try await index.deleteAppEntities(identifiedBy: Array(removed), ofType: TransferEntity.self)
                    }
                } else {
                    // Transfers may have been removed since the index was last written.
                    try await index.deleteAppEntities(ofType: TransferEntity.self)
                }
                if !entities.isEmpty {
                    try await index.indexAppEntities(entities)
                }
                indexed = current
                TransmissionShortcuts.updateAppShortcutParameters()
            } catch {
                nextAttempt = Date().addingTimeInterval(60)
            }
        }
    }
}
