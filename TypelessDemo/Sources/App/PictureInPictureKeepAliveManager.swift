import AVFoundation
import AVKit
import SwiftUI
import UIKit

@MainActor
final class PictureInPictureKeepAliveManager: NSObject, ObservableObject {
    static let shared = PictureInPictureKeepAliveManager()

    @Published private(set) var isSupported = AVPictureInPictureController.isPictureInPictureSupported()
    @Published private(set) var isPossible = false
    @Published private(set) var isActive = false
    @Published private(set) var lastErrorMessage: String?

    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private weak var hostView: UIView?
    private var playerLayer: AVPlayerLayer?
    private var pipController: AVPictureInPictureController?
    private var activationContinuation: CheckedContinuation<Bool, Never>?
    private var activationTimeoutTask: Task<Void, Never>?

    func attach(to view: UIView) {
        hostView = view
        if playerLayer == nil {
            let layer = AVPlayerLayer(player: player)
            layer.videoGravity = .resizeAspectFill
            layer.backgroundColor = UIColor.black.cgColor
            view.layer.addSublayer(layer)
            playerLayer = layer
        } else if playerLayer?.superlayer !== view.layer, let playerLayer {
            playerLayer.removeFromSuperlayer()
            view.layer.addSublayer(playerLayer)
        }
        playerLayer?.frame = view.bounds
        configureControllerIfPossible()
    }

    func updateHostBounds(_ bounds: CGRect) {
        playerLayer?.frame = bounds
        isPossible = pipController?.isPictureInPicturePossible ?? false
    }

    func start(reason: String) async {
        guard isSupported else {
            lastErrorMessage = "当前设备不支持画中画保活"
            ShuoshuoSharedStore.appendDebugLog("pip unsupported reason=\(reason)")
            return
        }
        configureControllerIfPossible()
        guard let pipController else {
            lastErrorMessage = "PiP 播放层尚未就绪"
            ShuoshuoSharedStore.appendDebugLog("pip controller unavailable reason=\(reason) hasLayer=\(playerLayer != nil)")
            return
        }

        do {
            let url = try await Self.keepAliveVideoURL()
            if looper == nil {
                let item = AVPlayerItem(url: url)
                looper = AVPlayerLooper(player: player, templateItem: item)
                player.actionAtItemEnd = .none
                player.isMuted = true
                player.volume = 0
            }
            player.play()
            isPossible = pipController.isPictureInPicturePossible
            lastErrorMessage = nil
            ShuoshuoSharedStore.appendDebugLog(
                "pip start request reason=\(reason) supported=\(isSupported) possible=\(isPossible) active=\(pipController.isPictureInPictureActive)"
            )
            requestStartIfPossible(reason: reason, retryCount: 0)
        } catch {
            lastErrorMessage = error.localizedDescription
            ShuoshuoSharedStore.appendDebugLog("pip start failed reason=\(reason) error=\(error.localizedDescription)")
        }
    }

    func waitForActivation(timeout: TimeInterval) async -> Bool {
        if isActive { return true }
        activationTimeoutTask?.cancel()
        return await withCheckedContinuation { continuation in
            activationContinuation = continuation
            activationTimeoutTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let pending = activationContinuation else { return }
                activationContinuation = nil
                pending.resume(returning: isActive)
            }
        }
    }

    func stop(reason: String) {
        activationTimeoutTask?.cancel()
        activationTimeoutTask = nil
        activationContinuation?.resume(returning: false)
        activationContinuation = nil
        if pipController?.isPictureInPictureActive == true {
            pipController?.stopPictureInPicture()
        }
        player.pause()
        isActive = false
        isPossible = pipController?.isPictureInPicturePossible ?? false
        ShuoshuoSharedStore.appendDebugLog("pip stop reason=\(reason)")
    }

    private func configureControllerIfPossible() {
        guard pipController == nil, isSupported, let playerLayer else {
            isPossible = pipController?.isPictureInPicturePossible ?? false
            return
        }
        guard let controller = AVPictureInPictureController(playerLayer: playerLayer) else {
            lastErrorMessage = "无法创建 PiP 控制器"
            ShuoshuoSharedStore.appendDebugLog("pip controller init failed")
            return
        }
        controller.delegate = self
        if #available(iOS 14.2, *) {
            controller.canStartPictureInPictureAutomaticallyFromInline = true
        }
        pipController = controller
        isPossible = controller.isPictureInPicturePossible
        ShuoshuoSharedStore.appendDebugLog("pip controller configured possible=\(isPossible)")
    }

    private func requestStartIfPossible(reason: String, retryCount: Int) {
        guard let pipController else { return }
        isPossible = pipController.isPictureInPicturePossible
        guard !pipController.isPictureInPictureActive else {
            isActive = true
            resumeActivationWaiters(result: true)
            return
        }
        if pipController.isPictureInPicturePossible {
            pipController.startPictureInPicture()
            return
        }
        guard retryCount < 4 else {
            lastErrorMessage = "PiP 暂时不可启动"
            ShuoshuoSharedStore.appendDebugLog("pip start skipped reason=\(reason) possible=false retries=\(retryCount)")
            resumeActivationWaiters(result: false)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.requestStartIfPossible(reason: reason, retryCount: retryCount + 1)
        }
    }

    private func resumeActivationWaiters(result: Bool) {
        activationTimeoutTask?.cancel()
        activationTimeoutTask = nil
        activationContinuation?.resume(returning: result)
        activationContinuation = nil
    }

    nonisolated private static func keepAliveVideoURL() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shuoshuo-pip-keepalive.mp4")
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    try createKeepAliveVideo(at: url)
                    continuation.resume(returning: url)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    nonisolated private static func createKeepAliveVideo(at url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 16,
            AVVideoHeightKey: 16
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: 16,
                kCVPixelBufferHeightKey as String: 16
            ]
        )
        guard writer.canAdd(input) else {
            throw NSError(domain: "PictureInPictureKeepAliveManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法创建 PiP 视频输入"])
        }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        for frame in 0..<60 {
            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.005)
            }
            let buffer = try makeBlackPixelBuffer()
            let time = CMTime(value: CMTimeValue(frame), timescale: 30)
            adaptor.append(buffer, withPresentationTime: time)
        }

        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            semaphore.signal()
        }
        semaphore.wait()
        if writer.status == .failed {
            throw writer.error ?? NSError(domain: "PictureInPictureKeepAliveManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "PiP 视频生成失败"])
        }
    }

    nonisolated private static func makeBlackPixelBuffer() throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            16,
            16,
            kCVPixelFormatType_32ARGB,
            nil,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw NSError(domain: "PictureInPictureKeepAliveManager", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法创建 PiP 像素缓冲"])
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(base, 0, CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        return pixelBuffer
    }
}

extension PictureInPictureKeepAliveManager: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            ShuoshuoSharedStore.appendDebugLog("pip willStart")
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            isActive = true
            isPossible = pictureInPictureController.isPictureInPicturePossible
            lastErrorMessage = nil
            resumeActivationWaiters(result: true)
            ShuoshuoSharedStore.appendDebugLog("pip didStart possible=\(isPossible)")
        }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            isActive = false
            isPossible = pictureInPictureController.isPictureInPicturePossible
            lastErrorMessage = error.localizedDescription
            resumeActivationWaiters(result: false)
            ShuoshuoSharedStore.appendDebugLog("pip failed error=\(error.localizedDescription) possible=\(isPossible)")
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            isActive = false
            isPossible = pictureInPictureController.isPictureInPicturePossible
            ShuoshuoSharedStore.appendDebugLog("pip didStop possible=\(isPossible)")
        }
    }
}

struct PiPKeepAliveHostView: UIViewRepresentable {
    let manager: PictureInPictureKeepAliveManager

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .black
        manager.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        manager.attach(to: uiView)
        manager.updateHostBounds(uiView.bounds)
    }
}
