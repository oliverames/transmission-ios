import AVFoundation
import SwiftUI
import VisionKit

/// A transfer's magnet link for another device to scan.
struct QRCodeSheet: View {
    let code: QRCode

    @Environment(\.dismiss) private var dismiss
    @State private var renderedImage: UIImage?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let image = renderedImage {
                        Image(uiImage: image)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .padding(12)
                            // Cameras need dark squares on a light background, also in Dark Mode.
                            .background(.white, in: .rect(cornerRadius: 16))
                            .frame(maxWidth: 360)
                            .accessibilityLabel("QR code of the magnet link")
                    }
                    Text(code.name)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text("Scan this with the camera of another device to add the transfer there.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    ShareLink(item: code.link) {
                        Label("Share Magnet Link", systemImage: "square.and.arrow.up")
                            .labelIconToTitleSpacing(8)
                            .fontWeight(.medium)
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .glassButton()
                    // As wide as the code.
                    .frame(maxWidth: 360)
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
            .navigationTitle("QR Code")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                        .tint(TransmissionTheme.glassTint)
                }
            }
            .onAppear {
                if renderedImage == nil { renderedImage = code.image }
            }
        }
    }
}

/// Opens the camera and reports the first code with a magnet link or a web address.
struct ScanCodeButton: View {
    let onFound: (String) -> Void
    /// The camera may not be used.
    let onRefused: () -> Void

    @State private var isScanning = false
    @State private var scannedAddress: String?

    var body: some View {
        // The simulator and Macs have no scanner.
        if DataScannerViewController.isSupported {
            Button("Scan QR Code", systemImage: "qrcode.viewfinder") {
                Task {
                    if await AVCaptureDevice.requestAccess(for: .video), DataScannerViewController.isAvailable {
                        isScanning = true
                    } else {
                        onRefused()
                    }
                }
            }
            .sheet(isPresented: $isScanning, onDismiss: {
                if let address = scannedAddress {
                    scannedAddress = nil
                    onFound(address)
                }
            }) {
                ScanCodeSheet { address in
                    scannedAddress = address
                }
            }
        }
    }
}

private struct ScanCodeSheet: View {
    let onFound: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isSomethingElse = false

    var body: some View {
        NavigationStack {
            CodeScanner { text in
                if let address = QRCode.address(in: text) {
                    onFound(address)
                    dismiss()
                    return true
                } else {
                    isSomethingElse = true
                    return false
                }
            }
            .ignoresSafeArea()
            .overlay(alignment: .bottom) {
                Text(isSomethingElse
                    ? "This code has no magnet link or torrent address."
                    : "Point the camera at the QR code of a magnet link or torrent address.")
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
                    .padding()
            }
            .navigationTitle("Scan QR Code")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                        .tint(TransmissionTheme.glassTint)
                }
            }
        }
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    /// Returns `true` when the scanned code was accepted and scanning should stop.
    let onCode: (String) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
        if !context.coordinator.hasFound, !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Bool = { _ in false }
        var hasFound = false

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !hasFound else { return }
            for case .barcode(let code) in addedItems {
                if let text = code.payloadStringValue, onCode(text) {
                    hasFound = true
                    dataScanner.stopScanning()
                    return
                }
            }
        }
    }
}
