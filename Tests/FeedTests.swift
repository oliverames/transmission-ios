import XCTest
@testable import Transmission

final class FeedTests: XCTestCase {
    private let rss = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:torrent="http://xmlns.ezrss.it/0.1/"><channel><title>Linux &amp; More</title>
    <image><title>Logo</title></image>
    <item><title><![CDATA[Ubuntu 26.04 Desktop]]></title><guid>1</guid><link>https://a.example/page/1</link>
      <pubDate>Mon, 21 Dec 2026 10:00:00 GMT</pubDate>
      <enclosure url="https://a.example/get?id=1&amp;key=secret" type="application/x-bittorrent" length="1"/></item>
    <item><title>Debian 14 Server</title><guid>2</guid><link>https://a.example/page/2</link>
      <torrent:magnetURI>magnet:?xt=urn:btih:a8e19d44f60c321b5c9f11a084e19b31c4f0d921</torrent:magnetURI></item>
    <item><title>Fedora 44 Beta</title><link>https://a.example/Fedora.torrent?key=1</link></item>
    <item><title>Only a script</title><guid>4</guid><link>javascript:alert(1)</link></item>
    </channel></rss>
    """

    private func content(_ text: String) throws -> FeedContent { try XCTUnwrap(FeedContent(Data(text.utf8))) }

    func testReadsRSS() throws {
        let feed = try content(rss)
        XCTAssertEqual(feed.title, "Linux & More")
        XCTAssertEqual(feed.items.map(\.title), ["Ubuntu 26.04 Desktop", "Debian 14 Server", "Fedora 44 Beta"])
        XCTAssertEqual(feed.items.map(\.address), [
            "https://a.example/get?id=1&key=secret", "magnet:?xt=urn:btih:a8e19d44f60c321b5c9f11a084e19b31c4f0d921",
            "https://a.example/Fedora.torrent?key=1"
        ])
        XCTAssertEqual(feed.items[0].date, Date(timeIntervalSince1970: 1_797_847_200))
        XCTAssertEqual(feed.items[2].key, "https://a.example/Fedora.torrent?key=1")
    }

    func testReadsAtomAndWhatCameBeforeAMistake() throws {
        let atom = """
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Releases</title>
        <entry><title>One</title><id>urn:1</id><updated>2026-12-21T10:00:00Z</updated>
          <link href="https://a.example/1"/><link rel="enclosure" type="application/x-bittorrent" href="https://a.example/1/file"/></entry>
        <entry><title>Two</title><id>urn:2</id><link href="https://a.example/2"/></entry><entry><title>Broken & cut
        """
        let feed = try content(atom)
        XCTAssertEqual(feed.items.map(\.address), ["https://a.example/1/file", "https://a.example/2"])
        XCTAssertNotNil(feed.items[0].date)
        XCTAssertNil(FeedContent(Data("<html><body>Sign in</body></html>".utf8)))
        XCTAssertNil(FeedContent(Data("hello".utf8)))
    }

    func testReadsPastEntitiesOfHTMLAndTheOriginOfAnEntry() throws {
        let feed = try content("""
        <feed><title>Tom & Jerry</title>
        <entry><id>1</id><title>One&nbsp;A</title><link href="https://a.example/1"/>
          <source><id>origin</id><title>Origin</title><link href="https://b.example/"/></source></entry>
        <entry><id>2</id><title><![CDATA[Two & more]]></title><link href="https://a.example/2?a=1&amp;b=2"/></entry></feed>
        """)
        XCTAssertEqual(feed.title, "Tom & Jerry")
        XCTAssertEqual(feed.items.map(\.key), ["1", "2"])
        XCTAssertEqual(feed.items.map(\.address), ["https://a.example/1", "https://a.example/2?a=1&b=2"])
        XCTAssertEqual(feed.items[1].title, "Two & more")
    }

    private func numbered(_ numbers: Range<Int>, key: String = "") throws -> FeedContent {
        try content("<rss><channel><title>T</title>" + numbers.map {
            "<item><title>Item \($0)</title><guid>\(key)\($0)</guid><link>https://a.example/\($0).torrent</link></item>"
        }.joined() + "</channel></rss>")
    }

    func testALongFeedIsNewOnlyOnce() throws {
        let feed = FeedList.Feed(address: "https://a.example", title: "")
        var list = FeedList()
        list.add(feed)
        list.save(FeedList.Rule())
        let items = try numbered(0..<800)
        XCTAssertEqual(list.take(items, from: feed.id).count, 800)
        XCTAssertEqual(list.matches.count, FeedList.mostMatches)
        XCTAssertEqual(list.take(items, from: feed.id), [])
        list.finish(Set(list.matches.map(\.id)))
        XCTAssertEqual(list.take(items, from: feed.id), [])
        XCTAssertEqual(list.matches, [])
    }

    func testTheSameItemInAnotherFeedStaysDismissed() throws {
        let (first, second) = (FeedList.Feed(address: "https://a.example/1", title: ""), FeedList.Feed(address: "https://a.example/2", title: ""))
        var list = FeedList()
        list.add(first)
        list.add(second)
        list.save(FeedList.Rule())
        XCTAssertEqual(list.take(try numbered(0..<2), from: first.id).count, 2)
        list.finish([list.matches[0].id])
        XCTAssertEqual(list.take(try numbered(0..<2, key: "other"), from: second.id), [])

        // Without the first feed, the second one can show what nobody dismissed.
        list.remove(feed: first.id)
        XCTAssertEqual(list.take(try numbered(0..<2, key: "other"), from: second.id).map(\.title), ["Item 1"])
    }

    func testAddresses() {
        XCTAssertEqual(FeedContent.url(for: " feed://a.example/x ")?.absoluteString, "https://a.example/x")
        XCTAssertEqual(FeedContent.url(for: "feed:http://a.example/x")?.absoluteString, "http://a.example/x")
        XCTAssertEqual(FeedContent.url(for: "a.example/x")?.absoluteString, "https://a.example/x")
        XCTAssertNil(FeedContent.url(for: "file:///etc/hosts"))
        XCTAssertNil(FeedContent.url(for: ""))
    }

    func testAMatchIsNewOnceAndNeverComesBack() throws {
        let feed = FeedList.Feed(address: "https://a.example", title: "")
        var list = FeedList()
        list.add(feed)
        let items = try content(rss)
        XCTAssertEqual(list.take(items, from: feed.id), [], "There is no rule yet")

        let group = UUID()
        list.save(FeedList.Rule(words: "desktop UBUNTU", groupID: group))
        list.save(FeedList.Rule(words: "", unwantedWords: "beta desktop"))
        let new = list.take(items, from: feed.id)
        XCTAssertEqual(new.map(\.title), ["Ubuntu 26.04 Desktop", "Debian 14 Server"])
        XCTAssertEqual(new.map(\.groupID), [group, nil])
        XCTAssertEqual(list.take(items, from: feed.id), [])

        list.finish([new[0].id])
        XCTAssertEqual(list.take(items, from: feed.id), [])
        XCTAssertEqual(list.matches.map(\.title), ["Debian 14 Server"])
        let saved = try JSONDecoder().decode(FeedList.self, from: JSONEncoder().encode(list))
        XCTAssertEqual(saved, list)

        // A match goes away with its rule, and with its feed.
        list.remove(rule: list.rules[1].id)
        XCTAssertEqual(list.matches, [])
        list.save(FeedList.Rule(feedID: feed.id))
        XCTAssertEqual(list.take(items, from: feed.id).count, 2)
        list.remove(feed: feed.id)
        XCTAssertEqual(list.matches, [])
        XCTAssertEqual(list.rules.map(\.words), ["desktop UBUNTU"])
    }

    @MainActor
    func testAFailedCheckKeepsMatchesAndSaysWhy() async throws {
        let suite = "feeds-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let good = try content(rss)
        let feeds = Feeds(defaults: defaults) { _ in good }
        try await feeds.add("a.example/feed")
        feeds.save(FeedList.Rule(words: "ubuntu"))
        XCTAssertEqual(feeds.list.matches.count, 1)
        XCTAssertEqual(feeds.unseenCount, 1)
        do {
            try await feeds.add("https://a.example/feed")
            XCTFail("It is there already")
        } catch {}

        let later = Feeds(defaults: defaults) { _ in throw AddProblem(errorDescription: "Server returned HTTP 500.") }
        XCTAssertEqual(later.list, feeds.list)
        await later.checkIfDue(at: .now)
        XCTAssertNil(later.list.feeds[0].problem, "It was checked a moment ago")
        await later.checkIfDue(at: .now.addingTimeInterval(Feeds.timeBetweenChecks + 1))
        XCTAssertEqual(later.list.feeds[0].problem, "Server returned HTTP 500.")
        XCTAssertEqual(later.list.matches.count, 1)
        later.save(FeedList.Rule(words: "debian"))
        XCTAssertNotNil(later.list.feeds[0].problem, "A new rule says nothing about the feed")
    }
}
