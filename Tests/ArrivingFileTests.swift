import AVFoundation
import XCTest
@testable import Transmission

final class ArrivingFileTests: XCTestCase {
    func testKnowsWhatIOSPlays() {
        XCTAssertEqual(ArrivingFile.playback(ofFileNamed: "Folder/Film.mp4"), .here)
        XCTAssertEqual(ArrivingFile.playback(ofFileNamed: "Song.MP3"), .here)
        XCTAssertEqual(ArrivingFile.playback(ofFileNamed: "Film.mkv"), .elsewhere)
        XCTAssertNil(ArrivingFile.playback(ofFileNamed: "Read me.txt"))
        XCTAssertNil(ArrivingFile.playback(ofFileNamed: "Film.mkv.part"))
    }

    func testRanges() throws {
        func range(_ text: String) -> Range<UInt64>? {
            FileRequest("GET /x HTTP/1.1\r\nHost: a\r\nrange: \(text)\r\n\r\n")?.range(ofSize: 100)
        }
        XCTAssertEqual(range("bytes=0-0"), 0..<1)
        XCTAssertEqual(range("BYTES=0-9"), 0..<10)
        XCTAssertEqual(range("bytes=10-"), 10..<100)
        XCTAssertEqual(range("bytes=90-500"), 90..<100)
        XCTAssertEqual(range("bytes=-30"), 70..<100)
        XCTAssertEqual(range("bytes=-300"), 0..<100)
        for wrong in ["bytes=100-", "bytes=9-3", "bytes=-0", "bytes=-", "bytes=0-abc", "bytes=abc-500", "bytes=1-2,4-5", "items=1-2", "bytes=18446744073709551615-"] {
            XCTAssertNil(range(wrong), wrong)
        }
        XCTAssertEqual(try XCTUnwrap(FileRequest("HEAD /x HTTP/1.1\r\n\r\n")).range(ofSize: 5), 0..<5)
        XCTAssertNil(FileRequest("POST /x HTTP/1.1\r\n\r\n"))
    }

    /// Another app gets a range that is only there after a while, and nothing at a guessed address.
    @MainActor
    func testServesWhatArrivesLater() async throws {
        let bytes = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        let place = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString) & film.mkv")
        try bytes.write(to: place)
        defer { try? FileManager.default.removeItem(at: place) }
        var arrived: UInt64 = 100_000
        var asked: [UInt64] = []
        let file = ArrivingFile(name: "a & film.mkv", size: 300_000) { place } ready: { offset, limit, asksFirst in
            if offset >= arrived {
                if asksFirst { asked.append(offset) }
                if asked.count > 2 { arrived = 300_000 }
                return 0
            }
            return Int64(min(limit, arrived - offset))
        }
        let server = FileServer.shared
        let address = try await server.serve(file)
        defer { server.stop() }
        XCTAssertEqual(address.host(), "127.0.0.1")

        func answer(_ step: String, _ request: URLRequest) async throws -> (Data, HTTPURLResponse?) {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                return (data, response as? HTTPURLResponse)
            } catch {
                XCTFail("\(step): \(error.localizedDescription)")
                throw error
            }
        }
        var request = URLRequest(url: address, timeoutInterval: 20)
        request.setValue("bytes=50000-249999", forHTTPHeaderField: "Range")
        let (part, response) = try await answer("First answer", request)
        XCTAssertEqual(response?.statusCode, 206)
        XCTAssertEqual(response?.value(forHTTPHeaderField: "Content-Range"), "bytes 50000-249999/300000")
        XCTAssertEqual(part, bytes[50_000..<250_000])
        XCTAssertEqual(asked, [100_000, 100_000, 100_000])

        let guessed = try XCTUnwrap(URL(string: "http://127.0.0.1:\(try XCTUnwrap(address.port))/film.mkv"))
        let (_, refusal) = try await answer("Guessed address", URLRequest(url: guessed))
        XCTAssertEqual(refusal?.statusCode, 404)

        // iOS closes the port while the app is suspended. The other app keeps the address.
        try await server.listenAgain()
        let (again, _) = try await answer("Port opened again", request)
        XCTAssertEqual(again, part)
    }

    /// Waiting for more of a damaged file would never end, and a slow download is no damage.
    @MainActor
    func testOnlyTheFileItselfCountsAsUnplayable() {
        XCTAssertTrue(FilePlayer.isUnplayable(AVError(.decodeFailed)))
        XCTAssertTrue(FilePlayer.isUnplayable(AVError(.fileFormatNotRecognized)))
        XCTAssertFalse(FilePlayer.isUnplayable(URLError(.timedOut)))
        XCTAssertFalse(FilePlayer.isUnplayable(nil))
    }
}
