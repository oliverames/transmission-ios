import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// What can be dropped on the app: a torrent file, a link, or text with a magnet link or torrent address.
enum DroppedTransfer: Transferable {
    case torrent(Data)
    case url(URL)
    case text(String)

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .torrent) { .torrent($0) }
        ProxyRepresentation { (url: URL) in DroppedTransfer.url(url) }
        ProxyRepresentation { (text: String) in DroppedTransfer.text(text) }
    }
}

extension TransmissionStore {
    func add(_ dropped: [DroppedTransfer]) {
        for item in dropped {
            switch item {
            case .torrent(let data): prepareAddTorrentData(data)
            case .url(let url): handleIncomingURL(url)
            case .text(let text): add(fromText: text, ifNothing: String(localized: "The dropped text has no magnet link or torrent address."))
            }
        }
    }
}

/// Like the Mac's window, the list and the open transfer take torrent files, magnet links and torrent addresses.
/// The other tabs don't: drops never reach a drop area around the `TabView`, or one around a `List`.
struct TransferDrop: ViewModifier {
    @Environment(TransmissionStore.self) private var store
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted {
                    Label("Drop to Add", systemImage: "arrow.down.doc.fill")
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 24)
                        .padding(.vertical, 18)
                        .glassEffect(.regular, in: .capsule)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.snappy, value: isTargeted)
            .dropsTransfers()
            .onDropSessionUpdated { session in
                isTargeted = session.localSession == nil && [.entering, .active].contains(session.phase)
            }
    }
}

private struct TransferDropDestination: ViewModifier {
    @Environment(TransmissionStore.self) private var store

    func body(content: Content) -> some View {
        content
            .dropDestination(for: DroppedTransfer.self) { items, _ in store.add(items) }
            .dropConfiguration { session in
                DropConfiguration(operation: session.localSession == nil ? .copy : .move)
            }
    }
}

extension View {
    /// Adds what is dropped here from another app. Without the explicit copy, iOS shows the drop and never delivers it.
    func dropsTransfers() -> some View {
        modifier(TransferDropDestination())
    }
}
