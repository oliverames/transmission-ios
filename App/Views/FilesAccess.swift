import QuickLook
import SwiftUI
import UIKit

/// Chooses another folder in Files that finished downloads are also copied to.
struct CopyFolderMenu: View {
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
                folder = try CopyFolder(url: result.get())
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
