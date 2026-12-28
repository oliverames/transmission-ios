import Foundation

/// The parts of an RSS or Atom feed that matter for finding torrents.
struct FeedContent: Sendable, Equatable {
    struct Item: Sendable, Equatable {
        /// The same in every check, so an item is never shown twice.
        let key: String
        let title: String
        /// A magnet link, the address of a torrent file, or failing those the page of the item.
        let address: String
        let date: Date?
    }

    var title = ""
    var items: [Item] = []

    static let largestFeed = 10_000_000
    static let mostItems = 1_000

    /// - Returns: `nil` when this is not a feed.
    init?(_ data: Data) {
        guard let (reader, isWhole) = Self.read(data) else { return nil }
        var best = reader
        if !isWhole, let repaired = Self.escapingStrayAmpersands(in: data), let (second, _) = Self.read(repaired),
           second.items.count > best.items.count {
            best = second
        }
        title = best.title.trimmingCharacters(in: .whitespacesAndNewlines)
        items = best.items
    }

    /// - Returns: `nil` when this is not a feed, else what was read and whether that was all.
    private static func read(_ data: Data) -> (Reader, isWhole: Bool)? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        // Some feeds break off or have a mistake near the end, and what came before is still good.
        let isWhole = parser.parse()
        return reader.isFeed ? (reader, isWhole || reader.items.count >= mostItems) : nil
    }

    /// A bare & or an entity that only HTML knows, such as &nbsp;, ends the parsing.
    private static func escapingStrayAmpersands(in data: Data) -> Data? {
        // This encoding keeps every byte, whichever one the feed really uses.
        guard let text = String(data: data, encoding: .isoLatin1),
              let pattern = try? NSRegularExpression(
                  pattern: #"(<!\[CDATA\[.*?\]\]>)|&(?!(?:amp|lt|gt|quot|apos|#\d+|#x[0-9A-Fa-f]+);)"#, options: .dotMatchesLineSeparators
              )
        else { return nil }
        let result = NSMutableString(string: text)
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: result.length)).reversed()
        where match.range(at: 1).location == NSNotFound {
            result.replaceCharacters(in: match.range, with: "&amp;")
        }
        return (result as String).data(using: .isoLatin1)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var isFeed = false
        var title = ""
        var items: [Item] = []

        private struct Draft {
            var title = "", id = "", link = "", torrent = "", magnet = "", date = ""
        }

        private var draft: Draft?
        private var path: [String] = []
        private var text = ""
        /// An Atom entry can repeat the title, id and links of the feed it came from.
        private var isInSource: Bool { path.dropLast().contains("source") }

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            let name = name.lowercased()
            if path.isEmpty { isFeed = ["rss", "feed", "rdf:rdf"].contains(name) }
            path.append(name)
            text = ""
            guard draft != nil else {
                if name == "item" || name == "entry" { draft = Draft() }
                return
            }
            guard !isInSource else { return }
            // RSS has the file in an enclosure, and Atom in a link.
            let address = attributes["url"] ?? attributes["href"] ?? ""
            let isFile = attributes["type"]?.lowercased() == "application/x-bittorrent" || Self.isTorrent(address)
            switch name {
            case "enclosure", "media:content":
                if address.lowercased().hasPrefix("magnet:") { draft?.magnet = address } else if isFile { draft?.torrent = address }
            case "link" where !address.isEmpty:
                if address.lowercased().hasPrefix("magnet:") {
                    draft?.magnet = address
                } else if isFile {
                    draft?.torrent = address
                } else if (attributes["rel"] ?? "alternate") == "alternate" {
                    draft?.link = address
                }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, foundCDATA data: Data) { text += String(decoding: data, as: UTF8.self) }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let name = name.lowercased()
            let parent = path.dropLast().last
            let isInSource = isInSource
            path = path.dropLast()
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            text = ""
            guard draft != nil else {
                if name == "title", title.isEmpty, parent == "channel" || parent == "feed" { title = value }
                return
            }
            if name == "item" || name == "entry" {
                finish()
                if items.count >= FeedContent.mostItems { parser.abortParsing() }
                return
            }
            guard !value.isEmpty, !isInSource else { return }
            switch name {
            case "title" where parent == "item" || parent == "entry": draft?.title = value
            case "guid", "id": draft?.id = value
            case "link":
                if value.lowercased().hasPrefix("magnet:") { draft?.magnet = value } else { draft?.link = value }
            case "torrent:magneturi", "magneturi": draft?.magnet = value
            case "pubdate", "published", "dc:date": draft?.date = value
            case "updated" where draft?.date.isEmpty == true: draft?.date = value
            default: break
            }
        }

        private func finish() {
            defer { draft = nil }
            guard let draft, !draft.title.isEmpty else { return }
            // A file has all its details at once, but a magnet link needs no visit to the website.
            let guessed = Self.isTorrent(draft.link) ? draft.link : ""
            guard let address = [draft.torrent, guessed, draft.magnet, draft.link].first(where: { address in
                ["magnet:?", "http://", "https://"].contains { address.lowercased().hasPrefix($0) }
            }) else { return }
            items.append(Item(
                key: draft.id.isEmpty ? address : draft.id, title: draft.title, address: address, date: Self.date(draft.date)))
        }

        private static func isTorrent(_ address: String) -> Bool {
            URL(string: address)?.path().lowercased().hasSuffix(".torrent") == true
        }

        private static func date(_ text: String) -> Date? {
            if let date = try? Date(text, strategy: .iso8601) { return date }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            for format in ["EEE, d MMM yyyy HH:mm:ss zzz", "d MMM yyyy HH:mm:ss zzz", "yyyy-MM-dd'T'HH:mm:ss.SSSZZZZZ"] {
                formatter.dateFormat = format
                if let date = formatter.date(from: text) { return date }
            }
            return nil
        }
    }
}

extension FeedContent {
    /// - Parameter address: May hold a personal key, so it never belongs in a message or the log.
    @concurrent
    static func load(_ address: String) async throws -> FeedContent {
        guard let url = url(for: address) else {
            throw AddProblem(errorDescription: String(localized: "Please enter a valid http or https address."))
        }
        do {
            let request = URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 20)
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            defer { bytes.task.cancel() }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw AddProblem(errorDescription: String(localized: "Server returned HTTP \(String(http.statusCode))."))
            }
            let notAFeed = AddProblem(errorDescription: String(localized: "This address has no RSS or Atom feed."))
            // Someone can paste the address of a whole film.
            guard response.expectedContentLength <= Int64(largestFeed) else { throw notAFeed }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > largestFeed { throw notAFeed }
            }
            guard let content = FeedContent(data) else { throw notAFeed }
            return content
        } catch let error as URLError {
            throw AddProblem(errorDescription: String(localized: "Download failed: \(error.localizedDescription)"))
        }
    }

    static func url(for address: String) -> URL? {
        var address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.lowercased().hasPrefix("feed:") {
            address = String(address.dropFirst("feed:".count))
            if address.hasPrefix("//") { address = "https:" + address }
        }
        if !address.contains("://") { address = "https://" + address }
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else { return nil }
        return url
    }
}
