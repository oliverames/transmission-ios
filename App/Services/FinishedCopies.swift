import Foundation
import UIKit

/// Copies finished downloads to the folder chosen for them. The choice is kept until a copy has succeeded, and a
/// failure is kept until it has been seen, both across launches.
@MainActor
@Observable
final class FinishedCopies {
    struct Failure: Codable, Hashable, Identifiable {
        /// The transfer's info hash.
        let id: String
        let message: String
    }

    private var folders: [String: CopyFolder]
    private var failures: [Failure]
    private var inProgress: Set<String> = []
    /// Failed copies wait here, so they are not tried again every second.
    @ObservationIgnored private var onHold: Set<String> = []
    @ObservationIgnored private let defaults: UserDefaults

    private enum Keys {
        static let folders = "tr.ios.pendingCopies"
        static let failures = "tr.ios.failedCopies"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folders = Self.load([String: CopyFolder].self, Keys.folders, from: defaults) ?? [:]
        failures = Self.load([Failure].self, Keys.failures, from: defaults) ?? []
    }

    /// The oldest failure that has not been seen, once no new attempt is running.
    var unseenFailure: Failure? { failures.first { !inProgress.contains($0.id) } }

    func markSeen(_ failure: Failure) {
        failures.removeAll { $0 == failure }
        save()
    }

    /// Sets where a transfer is copied when it finishes. `nil` also clears an earlier choice.
    func setFolder(_ folder: CopyFolder?, for hash: String) {
        folders[hash] = folder
        failures.removeAll { $0.id == hash }
        onHold.remove(hash)
        save()
    }

    func folder(for hash: String) -> CopyFolder? { folders[hash] }

    func isWaiting(_ hash: String) -> Bool {
        folders[hash] != nil && !inProgress.contains(hash) && !onHold.contains(hash)
    }

    func retryFailedCopies() {
        onHold.removeAll()
    }

    /// - Parameter files: Every wanted file and its path in the transfer, or `nil` when some are missing.
    @discardableResult
    func copy(_ files: [(url: URL, path: String)]?, of name: String, hash: String) -> Task<Void, Never>? {
        guard isWaiting(hash), let folder = folders[hash] else { return nil }
        guard let files else {
            fail(hash, "\"\(name)\" was not copied to \"\(folder.name)\", because some of its files were renamed, "
                + "moved or deleted. Put them back in the Files app.")
            return nil
        }

        inProgress.insert(hash)
        let backgroundTime = BackgroundTime(name: "SaveCopy")
        return Task {
            defer {
                inProgress.remove(hash)
                backgroundTime.end()
            }
            do {
                _ = try await folder.copy(files, id: hash)
                // The transfer may have been removed or added again with another folder in the meantime.
                if folders[hash] == folder { setFolder(nil, for: hash) }
            } catch {
                if folders[hash] == folder {
                    fail(hash, "\"\(name)\" finished and is in Transmission's Downloads folder, "
                        + "but it could not be copied to \"\(folder.name)\". "
                        + error.localizedDescription)
                }
            }
        }
    }

    private func fail(_ hash: String, _ message: String) {
        onHold.insert(hash)
        failures.removeAll { $0.id == hash }
        failures.append(Failure(id: hash, message: message))
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(folders), forKey: Keys.folders)
        defaults.set(try? JSONEncoder().encode(failures), forKey: Keys.failures)
    }

    private static func load<Value: Decodable>(_ type: Value.Type, _ key: String, from defaults: UserDefaults) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}

/// Extra time to finish work after the app leaves the screen. iOS closes an app that does not hand it back in time.
/// Work that is not done by then pauses with the app.
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
