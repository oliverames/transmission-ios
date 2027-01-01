import SwiftUI
import UniformTypeIdentifiers

/// Takes a torrent file, magnet link or web address from the share sheet and keeps it for the app.
final class ShareViewController: UIViewController {
    private let result = ShareResult()
    private var saveTask: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        isModalInPresentation = true
        let host = UIHostingController(rootView: ShareResultView(result: result) { [weak self] in
            self?.finish()
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        saveTask = Task { result.state = await save(providers) }
    }

    private func finish() {
        saveTask?.cancel()
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func save(_ providers: [NSItemProvider]) async -> ShareResult.State {
        var count = 0
        var firstError: String?
        defer { if count > 0 { SharedLinks.announce() } }
        for provider in providers {
            if Task.isCancelled { break }
            do {
                if try await save(provider) { count += 1 }
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        if count > 0 { return .saved(count) }
        return .failed(firstError ?? String(localized: "Transmission can add torrent files, magnet links and web addresses of torrent files."))
    }

    /// - Returns: Whether it was something Transmission can add.
    private func save(_ provider: NSItemProvider) async throws -> Bool {
        if provider.hasItemConformingToTypeIdentifier(UTType.torrent.identifier) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                _ = provider.loadFileRepresentation(for: .torrent) { file, _, error in
                    // iOS deletes the file when this returns.
                    continuation.resume(with: Result {
                        guard let file else { throw error ?? CocoaError(.fileReadUnknown) }
                        try SharedLinks.save(torrentFile: file)
                    })
                }
            }
            return true
        }
        guard let link = await link(from: provider) else { return false }
        try SharedLinks.save(.link(link))
        return true
    }

    private func link(from provider: NSItemProvider) async -> URL? {
        if provider.canLoadObject(ofClass: URL.self) {
            let url: URL? = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
            }
            if let url, let scheme = url.scheme?.lowercased(),
               scheme == "magnet" || (["http", "https"].contains(scheme) && url.host()?.isEmpty == false) {
                return url
            }
        }
        guard provider.canLoadObject(ofClass: String.self) else { return nil }
        let text: String? = await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, _ in continuation.resume(returning: text) }
        }
        return text.flatMap(SharedLinks.link)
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
                        .disabled({
                            if case .working = result.state { true } else { false }
                        }())
                }
            }
            .navigationTitle("Transmission")
            .navigationBarTitleDisplayMode(.inline)
        }
        .tint(TransmissionTheme.actionTint)
    }
}
