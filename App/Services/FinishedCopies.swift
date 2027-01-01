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

    /// A copy that was made, so its transfer can say where it is.
    struct Copy: Codable, Hashable, Sendable {
        let folder: CopyFolder
        /// The new file or folder, which has a number when the name was taken.
        let name: String
        /// The size of the transfer's wanted files when they were copied. Another size means that others are wanted now.
        let transferSize: UInt64

        /// Whether the copy still has all of these files in full. It may have been moved, changed or deleted since.
        /// - Parameters:
        ///   - files: Each file's path in the transfer, beginning with the transfer's own name.
        ///   - originals: The folder with the transfer's own files. Someone may have moved those to where the copy was.
        @concurrent
        func holds(_ files: [(path: String, length: UInt64)], apartFrom originals: URL) async -> Bool {
            guard !files.isEmpty else { return false }
            return (try? folder.withAccess { folder in
                files.allSatisfy { file in
                    let inside = file.path.split(separator: "/").dropFirst().joined(separator: "/")
                    let root = folder.appending(path: name)
                    let url = inside.isEmpty ? root : root.appending(path: inside)
                    guard let copy = Self.attributes(of: url), copy[.size] as? UInt64 == file.length else { return false }
                    guard let original = Self.attributes(of: originals.appending(path: file.path)) else { return true }
                    return copy[.systemFileNumber] as? UInt64 != original[.systemFileNumber] as? UInt64
                        || copy[.systemNumber] as? UInt64 != original[.systemNumber] as? UInt64
                }
            }) ?? false
        }

        private static func attributes(of url: URL) -> [FileAttributeKey: Any]? {
            try? FileManager.default.attributesOfItem(atPath: url.path)
        }
    }

    private var folders: [String: CopyFolder]
    private var copies: [String: Copy]
    /// Transfers that stop seeding once they are copied.
    private var stopping: Set<String>
    private var failures: [Failure]
    private var inProgress: Set<String> = []
    /// Failed copies wait here, so they are not tried again every second.
    @ObservationIgnored private var onHold: Set<String> = []
    @ObservationIgnored private let defaults: UserDefaults

    private enum Keys {
        static let folders = "tr.ios.pendingCopies"
        static let copies = "tr.ios.finishedCopies"
        static let stopping = "tr.ios.stopsSeedingAfterCopy"
        static let failures = "tr.ios.failedCopies"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folders = Self.load([String: CopyFolder].self, Keys.folders, from: defaults) ?? [:]
        copies = Self.load([String: Copy].self, Keys.copies, from: defaults) ?? [:]
        stopping = Set(defaults.stringArray(forKey: Keys.stopping) ?? [])
        failures = Self.load([Failure].self, Keys.failures, from: defaults) ?? []
    }

    /// The oldest failure that has not been seen, once no new attempt is running.
    var unseenFailure: Failure? { failures.first { !inProgress.contains($0.id) } }

    func markSeen(_ failure: Failure) {
        failures.removeAll { $0 == failure }
        save()
    }

    /// Sets where a transfer is copied when it finishes. `nil` also clears an earlier choice.
    func setFolder(_ folder: CopyFolder?, stopsSeeding: Bool = false, for hash: String) {
        folders[hash] = folder
        if folder != nil && stopsSeeding { stopping.insert(hash) } else { stopping.remove(hash) }
        failures.removeAll { $0.id == hash }
        onHold.remove(hash)
        save()
    }

    /// Sets another folder and keeps whether seeding ends after copying.
    func changeFolder(_ folder: CopyFolder?, stopsByDefault: Bool, for hash: String) {
        setFolder(folder, stopsSeeding: folders[hash] == nil ? stopsByDefault : stopsSeeding(hash), for: hash)
    }

    func setStopsSeeding(_ stops: Bool, for hash: String) {
        if stops && folders[hash] != nil { stopping.insert(hash) } else { stopping.remove(hash) }
        save()
    }

    func folder(for hash: String) -> CopyFolder? { folders[hash] }

    /// Every folder that a copy was made in or will be.
    var allFolders: [CopyFolder] { Array(folders.values) + copies.values.map(\.folder) }

    func stopsSeeding(_ hash: String) -> Bool { stopping.contains(hash) }

    func finishedCopy(of hash: String) -> Copy? { copies[hash] }

    /// The size of the copies made for transfers that are still in the list.
    var totalSize: UInt64 { copies.values.reduce(0) { $0 + $1.transferSize } }

    /// The transfer is gone. Its copy stays where it is.
    func forget(_ hash: String) {
        copies[hash] = nil
        setFolder(nil, for: hash)
    }

    func isWaiting(_ hash: String) -> Bool {
        folders[hash] != nil && !inProgress.contains(hash) && !onHold.contains(hash)
    }

    func retryFailedCopies() {
        onHold.removeAll()
    }

    /// - Parameters:
    ///   - files: Every wanted file and its path in the transfer, or `nil` when some are missing.
    ///   - size: The size of the transfer's wanted files.
    ///   - stopSeeding: Called after the copy is made, if that was chosen for this transfer.
    @discardableResult
    func copy(
        _ files: [(url: URL, path: String)]?, of name: String, hash: String, size: UInt64, stopSeeding: @escaping () -> Void = {}
    ) -> Task<Void, Never>? {
        guard isWaiting(hash), let folder = folders[hash] else { return nil }
        guard let files else {
            fail(hash, String(localized: """
                "\(name)" was not copied to "\(folder.name)", because some of its files were renamed, \
                moved or deleted. Put them back in the Files app.
                """))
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
                let copy = try await folder.copy(files, id: hash)
                // The transfer may have been removed or added again with another folder in the meantime.
                guard folders[hash] == folder else { return }
                copies[hash] = Copy(folder: folder, name: copy.lastPathComponent, transferSize: size)
                let stops = stopping.contains(hash)
                setFolder(nil, for: hash)
                if stops { stopSeeding() }
            } catch {
                if folders[hash] == folder {
                    fail(hash, String(localized: """
                        "\(name)" finished and is in Transmission's Downloads folder, \
                        but it could not be copied to "\(folder.name)". \(error.localizedDescription)
                        """, comment: "The last variable is a sentence from iOS about what went wrong."))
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
        defaults.set(try? JSONEncoder().encode(copies), forKey: Keys.copies)
        defaults.set(Array(stopping), forKey: Keys.stopping)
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
    /// iOS warns only about three seconds before the time runs out and ends the app if the answer is late,
    /// which happens on a busy device. Giving the time back first leaves the app suspended instead.
    private static let margin = 8.0

    private nonisolated(unsafe) var id = UIBackgroundTaskIdentifier.invalid
    private nonisolated(unsafe) var watch: Task<Void, Never>?
    private let whenOver: () -> Void
    private var isActive = false

    /// - Parameters:
    ///   - endsEarly: Whether to end before UIKit's final warning margin. Pass `false` for short finalization
    ///     assertions started after remaining time is already below the margin.
    ///   - whenOver: Called right before unfinished work loses its time.
    init(name: String, endsEarly: Bool = true, whenOver: @escaping () -> Void = {}) {
        self.whenOver = whenOver
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.runOut() }
        guard id != .invalid else { return }
        isActive = true
        guard endsEarly else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if UIApplication.shared.backgroundTimeRemaining < Self.margin {
                    self.runOut()
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    deinit {
        watch?.cancel()
        let taskID = id
        if taskID != .invalid {
            Task { @MainActor in UIApplication.shared.endBackgroundTask(taskID) }
        }
    }

    private func runOut() {
        guard isActive else { return }
        isActive = false
        whenOver()
        end()
    }

    func end() {
        isActive = false
        watch?.cancel()
        watch = nil
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
