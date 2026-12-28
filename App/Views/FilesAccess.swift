import QuickLook
import SwiftUI
import UIKit

/// Chooses another folder in Files that finished downloads are also copied to.
struct CopyFolderMenu: View {
    @Environment(TransmissionStore.self) private var store
    @Binding var folder: CopyFolder?
    @State private var isChoosing = false
    @State private var errorMessage: String?

    var body: some View {
        LabeledContent("Also Copy When Finished") {
            Menu {
                Button("Choose Folder…", systemImage: "folder") { isChoosing = true }
                if folder != nil {
                    Button("Don't Copy", systemImage: "xmark") { folder = nil }
                }
            } label: {
                Text(folder?.name ?? "None")
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            do {
                let url = try result.get()
                guard store.downloadFolders.path(of: url.path) == nil else {
                    errorMessage = String(localized: "This folder is in Transmission's own Downloads folder, where the files are already. Choose one outside it.")
                    return
                }
                folder = try CopyFolder(url: url)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .alert("This Folder Can't Be Used", item: $errorMessage) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }
}

/// Whether a transfer's seeding ends once its copy is made. It has no effect without a folder.
struct StopAfterCopyToggle: View {
    let folder: CopyFolder?
    @Binding var stops: Bool

    var body: some View {
        if folder != nil {
            Toggle("Stop Seeding After Copying", isOn: $stops)
        }
    }

    static func explanation(stops: Bool) -> String {
        stops
            ? String(localized: "Transmission's own files stay until you remove the transfer, and use space until then.")
            : String(localized: "Transmission keeps its own files and seeds from them. They use space until you remove the transfer.")
    }
}

/// Where one transfer is copied when it finishes, and whether it then stops seeding.
struct TransferCopyOptions: View {
    let hash: String
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        let copies = store.finishedCopies
        CopyFolderMenu(folder: Binding(
            get: { copies.folder(for: hash) },
            set: { copies.changeFolder($0, stopsByDefault: store.stopsSeedingAfterCopy, for: hash) }
        ))
        StopAfterCopyToggle(folder: copies.folder(for: hash), stops: Binding(
            get: { copies.stopsSeeding(hash) },
            set: { copies.setStopsSeeding($0, for: hash) }
        ))
    }
}

struct FileFilterField: View {
    /// Lists this short need no filter.
    static let fewFiles = 3

    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Filter Files by Name", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

extension String {
    /// Every word has to be somewhere in the path.
    func matchesFilter(_ filter: String) -> Bool {
        filter.split(whereSeparator: \.isWhitespace).allSatisfy { localizedStandardContains($0) }
    }
}

struct FilesToExport: Identifiable {
    let id = UUID()
    let urls: [URL]
}

/// The system's Save to Files screen. It always copies, so seeding continues.
struct SaveToFilesView: UIViewControllerRepresentable {
    let urls: [URL]

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: urls, asCopy: true)
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

/// Quick Look without Markup and Trim, which would change a file that is being seeded.
struct FilePreview: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    /// Subtitles, .nfo files and checksums are plain text that Quick Look doesn't recognize by name,
    /// so it gets a copy it does recognize.
    @concurrent
    static func textCopy(of url: URL) async -> URL? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 2_000_000,
              let data = try? Data(contentsOf: url), !data.contains(0),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
        else { return nil }
        try? FileManager.default.createDirectory(at: textCopies, withIntermediateDirectories: true)
        let copy = textCopies.appending(path: "\(url.lastPathComponent).txt")
        return (try? Data(text.utf8).write(to: copy)).map { copy }
    }

    private nonisolated static let textCopies = FileManager.default.temporaryDirectory.appending(path: "Previews", directoryHint: .isDirectory)

    static func removeTextCopies() {
        try? FileManager.default.removeItem(at: textCopies)
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        preview.delegate = context.coordinator
        preview.navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .close, primaryAction: UIAction { _ in dismiss() }
        )
        return UINavigationController(rootViewController: preview)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource, @MainActor QLPreviewControllerDelegate {
        let url: URL

        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            url as NSURL
        }

        func previewController(
            _ controller: QLPreviewController, editingModeFor previewItem: any QLPreviewItem
        ) -> QLPreviewItemEditingMode {
            .disabled
        }
    }
}

struct ShareFileView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
