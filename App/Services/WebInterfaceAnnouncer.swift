import Foundation
import UIKit
import dnssd

/// Tells the local network where the web interface is, so browsers and Bonjour apps can find it without an address.
/// Network framework can only announce its own listeners, and this port belongs to the engine.
@MainActor
final class WebInterfaceAnnouncer {
    private nonisolated(unsafe) var service: DNSServiceRef?
    private var port: Int?

    deinit {
        if let service { DNSServiceRefDeallocate(service) }
    }

    /// - Parameter port: Where the web interface listens, or `nil` to stop announcing it.
    /// - Returns: Whether it is announced as asked.
    @discardableResult
    func announce(port newPort: Int?) -> Bool {
        guard newPort != port || (newPort != nil && service == nil) else { return true }
        stop()
        port = newPort
        guard let newPort else { return true }
        guard (1...65535).contains(newPort) else {
            port = nil
            return false
        }

        // Browsers open this page, not the server's root.
        let path = Array("path=/transmission/web/".utf8)
        let record = [UInt8(path.count)] + path
        let result = DNSServiceRegister(
            &service, 0, 0, Self.name(for: UIDevice.current.name), "_http._tcp", nil, nil,
            UInt16(newPort).bigEndian, UInt16(record.count), record, { _, _, _, _, _, _, _ in }, nil
        )
        guard result == kDNSServiceErr_NoError, let service else {
            stop()
            return false
        }
        guard DNSServiceSetDispatchQueue(service, .main) == kDNSServiceErr_NoError else {
            stop()
            return false
        }
        return true
    }

    /// iOS drops the announcement while the app is suspended.
    func renew() {
        let current = port
        stop()
        announce(port: current)
    }

    private func stop() {
        if let service { DNSServiceRefDeallocate(service) }
        service = nil
        port = nil
    }

    /// A service name can have 63 bytes.
    static func name(for device: String) -> String {
        var name = "Transmission (\(device)"
        while name.utf8.count > 62 { name.removeLast() }
        return name + ")"
    }
}
