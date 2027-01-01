import Foundation
import UIKit
import UserNotifications

/// Feeds, the rules for them, and what matched. Kept across launches.
struct FeedList: Codable, Equatable {
    struct Feed: Codable, Equatable, Identifiable {
        var id = UUID()
        var address: String
        var title: String
        var checkedAt: Date?
        var problem: String?
        /// What was a match before, whatever became of it, newest last.
        var seen: [Seen] = []

        /// Without the rest of the address, which can hold a personal key.
        var host: String { FeedContent.url(for: address)?.host() ?? "" }
    }

    struct Seen: Codable, Equatable {
        let key: String
        let address: String
    }

    struct Rule: Codable, Equatable, Identifiable {
        var id = UUID()
        /// Every word has to be in the title. Without any, everything matches.
        var words = ""
        /// None of these may be in the title.
        var unwantedWords = ""
        /// `nil` for every feed.
        var feedID: UUID?
        var groupID: UUID?

        func matches(_ title: String, in feed: UUID) -> Bool {
            guard feedID == nil || feedID == feed, title.matchesFilter(words) else { return false }
            return !unwantedWords.split(whereSeparator: \.isWhitespace).contains { title.localizedStandardContains($0) }
        }
    }

    struct Match: Codable, Equatable, Identifiable {
        let feedID: UUID
        let key: String
        let title: String
        let address: String
        let date: Date?
        var groupID: UUID?
        var isUnseen = true
        var id: String { "\(feedID) \(key)" }
    }

    private(set) var feeds: [Feed] = []
    private(set) var rules: [Rule] = []
    private(set) var matches: [Match] = []

    /// How much to remember of what a feed no longer has. What it still has is always remembered.
    static let mostSeenBefore = 500
    static let mostMatches = 500

    /// Adds what matches a rule and wasn't there before.
    /// - Returns: Only the new matches.
    @discardableResult
    mutating func take(_ content: FeedContent, from id: UUID, at now: Date = .now) -> [Match] {
        guard let index = feeds.firstIndex(where: { $0.id == id }) else { return [] }
        feeds[index].checkedAt = now
        feeds[index].problem = nil
        if !content.title.isEmpty { feeds[index].title = content.title }
        return match(content, from: id)
    }

    /// Adds what matches a rule and wasn't there before, without a word on when the feed was checked.
    @discardableResult
    mutating func match(_ content: FeedContent, from id: UUID) -> [Match] {
        guard let index = feeds.firstIndex(where: { $0.id == id }) else { return [] }
        var seen = Set(feeds[index].seen.map(\.key))
        // Two feeds of one website often have the same item.
        var addresses = Set(feeds.flatMap(\.seen).map(\.address))
        var new: [Match] = []
        for item in content.items where !seen.contains(item.key) {
            guard let rule = rules.first(where: { $0.matches(item.title, in: id) }) else { continue }
            seen.insert(item.key)
            feeds[index].seen.append(Seen(key: item.key, address: item.address))
            guard addresses.insert(item.address).inserted else { continue }
            new.append(Match(feedID: id, key: item.key, title: item.title, address: item.address, date: item.date, groupID: rule.groupID))
        }
        let current = Set(content.items.map(\.key))
        feeds[index].seen = feeds[index].seen.filter { !current.contains($0.key) }.suffix(Self.mostSeenBefore)
            + feeds[index].seen.filter { current.contains($0.key) }
        matches = Array((new + matches).prefix(Self.mostMatches))
        return new
    }

    mutating func fail(_ id: UUID, _ problem: String, at now: Date = .now) {
        guard let index = feeds.firstIndex(where: { $0.id == id }) else { return }
        feeds[index].checkedAt = now
        feeds[index].problem = problem
    }

    mutating func add(_ feed: Feed) { feeds.append(feed) }

    mutating func remove(feed id: UUID) {
        feeds.removeAll { $0.id == id }
        rules.removeAll { $0.feedID == id }
        forget(matches.filter { $0.feedID == id })
    }

    mutating func save(_ rule: Rule) {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = rule } else { rules.append(rule) }
        applyRulesAgain()
    }

    mutating func remove(rule id: UUID) {
        rules.removeAll { $0.id == id }
        applyRulesAgain()
    }

    /// Added or dismissed, so it never comes back.
    mutating func finish(_ ids: Set<String>) {
        matches.removeAll { ids.contains($0.id) }
    }

    mutating func markSeen() {
        for index in matches.indices where matches[index].isUnseen { matches[index].isUnseen = false }
    }

    mutating func clearGroup(_ groupID: UUID) {
        for index in rules.indices where rules[index].groupID == groupID { rules[index].groupID = nil }
        for index in matches.indices where matches[index].groupID == groupID { matches[index].groupID = nil }
    }

    /// Nobody added or dismissed these, so another rule or feed can bring them back.
    private mutating func forget(_ gone: [Match]) {
        let ids = Set(gone.map(\.id))
        let addresses = Set(gone.map(\.address))
        matches.removeAll { ids.contains($0.id) }
        for index in feeds.indices { feeds[index].seen.removeAll { addresses.contains($0.address) } }
    }

    /// A match goes away with its rule.
    private mutating func applyRulesAgain() {
        forget(matches.filter { match in !rules.contains { $0.matches(match.title, in: match.feedID) } })
        for index in matches.indices {
            matches[index].groupID = rules.first { $0.matches(matches[index].title, in: matches[index].feedID) }?.groupID
        }
    }
}

/// Checks the feeds and tells about matches. Nothing is added without a tap.
@MainActor
@Observable
final class Feeds {
    private(set) var list = FeedList() {
        didSet {
            if list != oldValue, let data = try? JSONEncoder().encode(list) { defaults?.set(data, forKey: Self.key) }
        }
    }
    /// What the feeds had at the last check, to try a rule on.
    private(set) var contents: [UUID: FeedContent] = [:]
    private(set) var isChecking = false

    private static let key = "tr.ios.feeds"
    static let timeBetweenChecks: TimeInterval = 30 * 60

    private let defaults: UserDefaults?
    private let load: @Sendable (String) async throws -> FeedContent

    /// - Parameter defaults: `nil` to forget everything at the end, as in the demo.
    init(defaults: UserDefaults?, load: @escaping @Sendable (String) async throws -> FeedContent = FeedContent.load) {
        self.defaults = defaults
        self.load = load
        if let data = defaults?.data(forKey: Self.key), let saved = try? JSONDecoder().decode(FeedList.self, from: data) {
            list = saved
        }
    }

    /// Whether there is a reason to look at feeds by itself.
    var isInUse: Bool { !list.feeds.isEmpty && !list.rules.isEmpty }
    var unseenCount: Int { list.matches.count(where: \.isUnseen) }

    /// Reads a feed first, so a wrong address is noticed at once.
    func add(_ address: String) async throws {
        guard let url = FeedContent.url(for: address) else {
            throw AddProblem(errorDescription: String(localized: "Please enter a valid http or https address."))
        }
        let address = url.absoluteString
        guard !list.feeds.contains(where: { $0.address == address }) else {
            throw AddProblem(errorDescription: String(localized: "This feed is already in the list."))
        }
        let content = try await load(address)
        try Task.checkCancellation()
        guard !list.feeds.contains(where: { $0.address == address }) else {
            throw AddProblem(errorDescription: String(localized: "This feed is already in the list."))
        }
        let feed = FeedList.Feed(address: address, title: content.title.isEmpty ? url.host() ?? "" : content.title)
        contents[feed.id] = content
        var updated = list
        updated.add(feed)
        updated.take(content, from: feed.id)
        list = updated
    }

    func remove(feed id: UUID) {
        contents[id] = nil
        list.remove(feed: id)
    }

    func save(_ rule: FeedList.Rule) {
        var updated = list
        updated.save(rule)
        // What the feeds had a moment ago can match the new rule.
        for (id, content) in contents { updated.match(content, from: id) }
        list = updated
    }

    func clearGroup(_ groupID: UUID) {
        list.clearGroup(groupID)
    }

    func remove(rule id: UUID) { list.remove(rule: id) }
    func finish(_ ids: Set<String>) { list.finish(ids) }
    func markSeen() { list.markSeen() }

    /// The titles that a rule would match now.
    func titles(matching rule: FeedList.Rule) -> [String] {
        list.feeds.flatMap { feed in
            (contents[feed.id]?.items ?? []).map(\.title).filter { rule.matches($0, in: feed.id) }
        }
    }

    func checkIfDue(at now: Date = .now) async {
        guard isInUse, list.feeds.contains(where: { now.timeIntervalSince($0.checkedAt ?? .distantPast) >= Self.timeBetweenChecks }) else { return }
        await check()
    }

    func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let load = load
        var new: [FeedList.Match] = []
        await withTaskGroup(of: (UUID, Result<FeedContent, any Error>).self) { group in
            for feed in list.feeds {
                group.addTask {
                    do { return (feed.id, .success(try await load(feed.address))) } catch { return (feed.id, .failure(error)) }
                }
            }
            var results: [(UUID, Result<FeedContent, any Error>)] = []
            for await item in group { results.append(item) }
            var updated = list
            for (id, result) in results {
                guard updated.feeds.contains(where: { $0.id == id }) else { continue }
                switch result {
                case .success(let content):
                    contents[id] = content
                    new += updated.take(content, from: id)
                case .failure(let error):
                    // iOS ended the background time, which says nothing about the feed.
                    if !Task.isCancelled { updated.fail(id, error.localizedDescription) }
                }
            }
            list = updated
        }
        if !new.isEmpty { notify(about: new) }
    }

    private func notify(about matches: [FeedList.Match]) {
        // In the app, the badge on Settings says it.
        guard defaults != nil, UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = matches.count == 1
            ? String(localized: "New Match in a Feed")
            : String(localized: "\(matches.count) New Matches in Feeds")
        content.body = matches.prefix(3).map(\.title).joined(separator: "\n")
        content.sound = .default
        content.userInfo = ["feeds": true]
        content.threadIdentifier = "feeds"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
