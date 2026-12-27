import SwiftUI
import UniformTypeIdentifiers

/// Takes a torrent file, magnet link or web address from the share sheet and keeps it for the app.
final class ShareViewController: UIViewController {
    private let result = ShareResult()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareResultView(result: result) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        Task { result.state = await save(providers) }
    }

    private func save(_ providers: [NSItemProvider]) async -> ShareResult.State {
        var count = 0
        for provider in providers {
            guard let item = await item(from: provider) else { continue }
            do {
                try SharedLinks.save(item)
                count += 1
            } catch {
                return .failed(error.localizedDescription)
            }
        }
        return count > 0
            ? .saved(count)
            : .failed(String(localized: "Transmission can add torrent files, magnet links and web addresses of torrent files."))
    }

    private func item(from provider: NSItemProvider) async -> SharedLinks.Item? {
        if provider.hasItemConformingToTypeIdentifier(UTType.torrent.identifier) {
            return await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(for: .torrent) { data, _ in
                    continuation.resume(returning: data.map { .torrent($0) })
                }
            }
        }
        guard provider.canLoadObject(ofClass: URL.self) else { return nil }
        let url: URL? = await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
        guard let url, let scheme = url.scheme?.lowercased(), ["magnet", "http", "https"].contains(scheme) else { return nil }
        return .link(url)
    }
}

@MainActor
@Observable
final class ShareResult {
    enum State {
        case working
        case saved(Int)
        case failed(String)
    }

    var state = State.working
}

private struct ShareResultView: View {
    let result: ShareResult
    let done: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch result.state {
                case .working:
                    ProgressView()
                case .saved(let count):
                    ContentUnavailableView {
                        Label("Saved for Transmission", systemImage: "checkmark.circle.fill")
                    } description: {
                        Text(count == 1 ? "Open Transmission to add this transfer." : "Open Transmission to add these transfers.")
                    }
                case .failed(let message):
                    ContentUnavailableView("Nothing to Add", systemImage: "exclamationmark.triangle", description: Text(message))
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: done)
                }
            }
            .navigationTitle("Transmission")
            .navigationBarTitleDisplayMode(.inline)
        }
        .tint(TransmissionTheme.actionTint)
    }
}
