import AVKit
import SwiftUI
import UniformTypeIdentifiers

/// Plays a file while it downloads, in the system's player with Picture in Picture.
@MainActor
final class FilePlayer: NSObject, @MainActor AVPlayerViewControllerDelegate {
    static let shared = FilePlayer()

    private var loader: ArrivingFileLoader?
    private var controller: AVPlayerViewController?
    private var isInPicture = false
    private var playing: Task<Void, Never>?
    /// Set while iOS has given up and the player has nothing to play.
    private var isStarved = false { didSet { showWaiting() } }
    private var stalls: NSKeyValueObservation?

    func play(_ file: ArrivingFile) {
        guard let presenter = Self.topController else { return }
        stop()
        let player = AVPlayer()
        let controller = AVPlayerViewController()
        controller.player = player
        controller.delegate = self
        self.controller = controller
        // Without this, the silent switch would mute it.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        stalls = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.showWaiting() }
        }
        presenter.present(controller, animated: true)
        playing = Task { [weak self] in await self?.play(file, in: player) }
    }

    /// iOS gives up on a file after some seconds without data. This waits for the missing part and goes on from the same place.
    private func play(_ file: ArrivingFile, in player: AVPlayer) async {
        var time = CMTime.zero
        var failures = 0
        while !Task.isCancelled {
            let loader = ArrivingFileLoader(file: file)
            self.loader = loader
            let item = AVPlayerItem(asset: loader.asset)
            player.replaceCurrentItem(with: item)
            if time > .zero { await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) }
            player.play()
            isStarved = false
            await Self.failure(of: item)
            guard !Task.isCancelled else { return }

            var missing: UInt64?
            for offset in loader.unanswered.reversed() where await !file.hasArrived(at: offset) {
                missing = offset
                break
            }
            // The part can arrive just after iOS gave up. When that wasn't it, iOS can't play the file, and the player says so.
            failures = missing == nil ? failures + 1 : 0
            guard failures < 2 else { return }
            if item.currentTime().isNumeric, item.currentTime() > .zero { time = item.currentTime() }
            loader.cancel()
            player.replaceCurrentItem(with: nil)
            isStarved = true
            if let missing, (try? await file.read(at: missing, upTo: 1)) == nil {
                isStarved = false
                return
            }
        }
    }

    /// Returns when the item failed or the task was cancelled.
    private static func failure(of item: AVPlayerItem) async {
        let failures = AsyncStream<Void> { continuation in
            let observation = item.observe(\.status, options: .initial) { item, _ in
                if item.status == .failed { continuation.yield() }
            }
            continuation.onTermination = { _ in observation.invalidate() }
        }
        for await _ in failures { return }
    }

    private func showWaiting() {
        guard let controller, let overlay = controller.contentOverlayView else { return }
        let isWaiting = isStarved || controller.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate
        guard isWaiting == overlay.subviews.isEmpty else { return }
        overlay.subviews.forEach { $0.removeFromSuperview() }
        guard isWaiting else { return }
        let view = UIHostingConfiguration {
            ProgressView("Waiting for this part to download…")
                .tint(.white)
                .foregroundStyle(.white)
                .padding(16)
                .background(.black.opacity(0.65), in: .rect(cornerRadius: 20))
        }.makeContentView()
        view.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(view)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: overlay.centerXAnchor), 
            // Below the buttons for playing.
            view.centerYAnchor.constraint(equalTo: overlay.centerYAnchor, constant: 95),
            view.widthAnchor.constraint(lessThanOrEqualTo: overlay.widthAnchor),
        ])
    }

    private func stop() {
        guard let controller else { return }
        playing?.cancel()
        playing = nil
        stalls = nil
        isStarved = false
        controller.player?.pause()
        controller.player = nil
        loader?.cancel()
        loader = nil
        self.controller = nil
        isInPicture = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static var topController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    func playerViewController(
        _ controller: AVPlayerViewController,
        willEndFullScreenPresentationWithAnimationCoordinator coordinator: any UIViewControllerTransitionCoordinator
    ) {
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            MainActor.assumeIsolated {
                // A swipe down can be taken back, and Picture in Picture goes on without the full screen.
                guard let self, !context.isCancelled, !self.isInPicture, self.controller === controller else { return }
                self.stop()
            }
        }
    }

    func playerViewControllerWillStartPictureInPicture(_ controller: AVPlayerViewController) {
        isInPicture = true
    }

    func playerViewController(_ controller: AVPlayerViewController, failedToStartPictureInPictureWithError error: any Error) {
        isInPicture = false
    }

    func playerViewController(
        _ controller: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        guard controller.presentingViewController == nil, let presenter = Self.topController else { return completionHandler(true) }
        presenter.present(controller, animated: true) { completionHandler(true) }
    }

    func playerViewControllerDidStopPictureInPicture(_ controller: AVPlayerViewController) {
        isInPicture = false
        if self.controller === controller, controller.presentingViewController == nil { stop() }
    }
}

/// Gives the player the bytes it asks for.
@MainActor
final class ArrivingFileLoader: NSObject, @MainActor AVAssetResourceLoaderDelegate {
    private static let chunk = 1_000_000

    let asset: AVURLAsset
    /// Where the player asked for something and has not got it, the newest last. A read it gave up stays.
    var unanswered: [UInt64] { places.sorted { $0.key < $1.key }.map(\.value) }
    private var places: [Int: UInt64] = [:]
    private var lastRead = 0
    private let file: ArrivingFile
    private var reads: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(file: ArrivingFile) {
        self.file = file
        // A scheme that AVFoundation doesn't know makes it ask the delegate.
        asset = AVURLAsset(url: URL(string: "transmission-file://file")!.appending(path: file.name))
        super.init()
        asset.resourceLoader.setDelegate(self, queue: .main)
    }

    func cancel() {
        reads.values.forEach { $0.cancel() }
        reads = [:]
        asset.cancelLoading()
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        if let information = request.contentInformationRequest {
            information.contentType = UTType(filenameExtension: (file.name as NSString).pathExtension)?.identifier
            information.contentLength = Int64(file.size)
            information.isByteRangeAccessSupported = true
        }
        guard let wanted = request.dataRequest else {
            request.finishLoading()
            return true
        }
        let end = wanted.requestsAllDataToEndOfResource
            ? file.size : min(file.size, UInt64(wanted.requestedOffset) + UInt64(wanted.requestedLength))
        let key = ObjectIdentifier(request)
        lastRead += 1
        let read = lastRead
        reads[key] = Task { [file] in
            var offset = UInt64(wanted.currentOffset)
            do {
                while offset < end {
                    places[read] = offset
                    let data = try await file.read(at: offset, upTo: Int(min(UInt64(Self.chunk), end - offset)))
                    try Task.checkCancellation()
                    wanted.respond(with: data)
                    offset += UInt64(data.count)
                }
                places[read] = nil
                request.finishLoading()
            } catch is CancellationError {
                return
            } catch {
                request.finishLoading(with: error)
            }
            reads[key] = nil
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        reads.removeValue(forKey: ObjectIdentifier(request))?.cancel()
    }
}
