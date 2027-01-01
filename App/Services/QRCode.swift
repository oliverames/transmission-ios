import CoreImage.CIFilterBuiltins
import UIKit

/// A magnet link as a picture that another device's camera can read.
struct QRCode: Identifiable {
    let name: String
    let link: String
    var id: String { link }

    /// Codes with more than this are too dense to scan from a screen.
    static let largestLink = 700

    /// - Returns: `nil` for a link that isn't a magnet link or is too long even without trackers.
    init?(name: String, magnet: String) {
        guard let link = Self.shortened(magnet) else { return nil }
        self.name = name
        self.link = link
    }

    /// Leaves out what other apps can find themselves until the link fits. The hash always stays.
    static func shortened(_ magnet: String, to limit: Int = largestLink) -> String? {
        guard magnet.lowercased().hasPrefix("magnet:?") else { return nil }
        let parts = magnet.dropFirst("magnet:?".count).split(separator: "&").map(String.init)
        let hashes = parts.filter { $0.hasPrefix("xt=") }
        guard !hashes.isEmpty else { return nil }
        var link = "magnet:?" + hashes.joined(separator: "&")
        guard link.utf8.count <= limit else { return nil }
        // The name first, then trackers in their order. Web seeds and the rest arrive with the details.
        for part in parts.filter({ $0.hasPrefix("dn=") }) + parts.filter({ $0.hasPrefix("tr=") || $0.hasPrefix("tr.") })
        where link.utf8.count + part.utf8.count + 1 <= limit {
            link += "&" + part
        }
        return link
    }

    private static let ciContext = CIContext()

    /// One pixel for each square, to be enlarged without smoothing.
    var image: UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "L"
        guard let code = filter.outputImage, let picture = Self.ciContext.createCGImage(code, from: code.extent) else { return nil }
        return UIImage(cgImage: picture)
    }

    /// What a scanned code has to add, or `nil` if it is about something else.
    static func address(in text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        return ["magnet:?", "http://", "https://"].contains(where: lower.hasPrefix) ? text : nil
    }
}
