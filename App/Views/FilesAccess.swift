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

/// Menu commands for the files of a transfer.
struct TransferFilesButtons: View {
    let item: TorrentItem
    @Environment(TransmissionStore.self) private var store
    @Environment(\.openURL) private var openURL

    var body: some View {
        if item.isComplete {
            Button("Copy to Another Folder…", systemImage: "folder.badge.plus") {
                store.saveToFiles(item)
            }
        }
        if item.hasMetadata, let url = store.filesAppURL(for: item) {
            Button("Show in Files", systemImage: "arrow.up.forward.app") { openURL(url) }
        }
    }
}
