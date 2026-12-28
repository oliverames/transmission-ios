import CoreImage
import XCTest
@testable import Transmission

final class QRCodeTests: XCTestCase {
    private let topic = "xt=urn:btih:a8e19d44f60c321b5c9f11a084e19b31c4f0d921"

    func testALongLinkKeepsItsHashNameAndFirstTrackers() throws {
        let trackers = (0..<40).map { "tr=udp%3A%2F%2Ftracker\($0).example%3A1337%2Fannounce" }
        let link = try XCTUnwrap(QRCode.shortened("magnet:?\(topic)&\(trackers.joined(separator: "&"))&ws=https%3A%2F%2Fa.example&dn=Name"))
        XCTAssertLessThanOrEqual(link.utf8.count, QRCode.largestLink)
        XCTAssertTrue(link.hasPrefix("magnet:?\(topic)&dn=Name&\(trackers[0])&\(trackers[1])"))
        XCTAssertEqual(try PendingTorrentAdd(magnet: link).name, "Name")

        let short = "magnet:?\(topic)&dn=Name&\(trackers[0])"
        XCTAssertEqual(QRCode.shortened(short), short)
        XCTAssertNil(QRCode.shortened("magnet:?dn=Name"))
        XCTAssertNil(QRCode.shortened("https://example.com/a.torrent"))
    }

    func testTheLargestCodeCanBeRead() throws {
        let trackers = (0..<40).map { "tr=udp%3A%2F%2Ftracker\($0).example%3A1337%2Fannounce" }
        let code = try XCTUnwrap(QRCode(name: "Name", magnet: "magnet:?\(topic)&dn=Name&\(trackers.joined(separator: "&"))"))
        let picture = try XCTUnwrap(code.image?.cgImage)
        // As large as on a screen, with the light edge that the sheet gives it.
        let scaled = CIImage(cgImage: picture).samplingNearest().transformed(by: .init(scaleX: 8, y: 8))
        let onWhite = scaled.composited(over: CIImage(color: .white).cropped(to: scaled.extent.insetBy(dx: -64, dy: -64)))
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let read = detector?.features(in: onWhite).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(read, [code.link])
    }

    func testOnlyLinksThatCanBeAddedAreTakenFromACode() {
        XCTAssertEqual(QRCode.address(in: " MAGNET:?xt=1\n"), "MAGNET:?xt=1")
        XCTAssertEqual(QRCode.address(in: "https://example.com/a.torrent"), "https://example.com/a.torrent")
        for text in ["WIFI:S:home;;", "javascript:alert(1)", "file:///etc/hosts", ""] { XCTAssertNil(QRCode.address(in: text), text) }
    }
}
