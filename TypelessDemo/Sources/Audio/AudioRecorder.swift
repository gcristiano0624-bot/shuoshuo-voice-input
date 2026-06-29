import Foundation
import AVFoundation
import Combine
import UIKit

/// 16kHz 单声道录音器。
/// 待机时预先启动 AVAudioEngine，避免 App 进入后台后再激活录音会话被 iOS 拒绝。
@MainActor
final class AudioRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var level: Float = 0      // 0...1，用于波形/音量显示
    @Published private(set) var elapsed: TimeInterval = 0

    private let engine = AVAudioEngine()
    private var audioWriter: PCM16AudioWriter?
    private var isPrepared = false
    private var startDate: Date?
    private var timer: Timer?
    private var writtenFrameCount: Int = 0
    private var diagnosticCancellables = Set<AnyCancellable>()
    private let sinkLock = NSLock()
    private var _pcmStreamSink: ((Data) -> Void)?

    var isStandbyReady: Bool { isPrepared && engine.isRunning }

    /// 录音输出文件地址（每次录音覆盖）。
    private(set) var outputURL: URL = {
        FileManager.default.temporaryDirectory.appendingPathComponent("recording.wav")
    }()

    /// 设置流式 PCM 消费者。每片 16kHz mono int16 PCM 在 tap 回调线程同步回调。
    /// 实现必须线程安全且非阻塞。设为 nil 取消。
    /// 此 setter 自身用锁保护，可在录音中安全切换/取消。
    func setPCMStreamSink(_ sink: ((Data) -> Void)?) {
        sinkLock.lock()
        _pcmStreamSink = sink
        sinkLock.unlock()
    }

    private func currentPCMSink() -> ((Data) -> Void)? {
        sinkLock.lock()
        defer { sinkLock.unlock() }
        return _pcmStreamSink
    }

    enum RecorderError: LocalizedError {
        case permissionDenied
        case engineFailed(String)

        var errorDescription: String? {
            switch self {
            case .permissionDenied: return "麦克风权限被拒绝，请在系统设置中开启。"
            case .engineFailed(let msg): return "录音启动失败：\(msg)"
            }
        }
    }

    init() {
        observeAudioSessionEvents()
    }

    // MARK: - 权限

    func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    // MARK: - 录音控制

    func prepareForStandby() throws {
        switch AudioStandbyRecoveryPolicy.action(
            isPrepared: isPrepared,
            isEngineRunning: engine.isRunning
        ) {
        case .reuse:
            return
        case .rebuild:
            ShuoshuoSharedStore.appendDebugLog("audio engine stopped while prepared; rebuilding graph")
            discardPreparedGraph()
        case .prepareNew:
            break
        }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.allowBluetooth, .defaultToSpeaker, .mixWithOthers])
        try session.setAllowHapticsAndSystemSoundsDuringRecording(AudioSessionPolicy.allowsHapticsDuringRecording)
        try? session.setPreferredSampleRate(16_000)
        try? session.setPreferredInputNumberOfChannels(1)
        try session.setActive(true)

        // tap 用 inputNode 硬件输出格式（48k float 非交错）——这是唯一不会让
        // engine.start() 崩溃的 tap 格式。16k tap 在某些设备会崩，48k+AVAudioFile
        // 重采样会采样率错乱。这里用 48k tap + 持久 AVAudioConverter 流式转 16k。
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard let target = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                         sampleRate: 16_000,
                                         channels: 1,
                                         interleaved: true) else {
            throw RecorderError.engineFailed("无法创建 16kHz 目标格式")
        }
        let writer = try PCM16AudioWriter(inputFormat: inputFormat, targetFormat: target)
        writer.onConvertedChunk = { [weak self] data in
            guard let sink = self?.currentPCMSink() else { return }
            sink(data)
        }
        audioWriter = writer

        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self, weak writer] buffer, _ in
            let measuredLevel = AudioRecorder.computeLevel(buffer: buffer)
            // AVAudioEngine may reuse buffer as soon as this callback returns. Conversion and
            // writing therefore happen synchronously here; only the scalar level crosses threads.
            do {
                try writer?.write(buffer)
            } catch {
                Task { @MainActor in
                    ShuoshuoSharedStore.appendDebugLog("audio write error: \(error.localizedDescription)")
                }
            }
            Task { @MainActor in
                self?.applyLevel(measuredLevel)
            }
        }

        isPrepared = true
        do {
            engine.prepare()
            try engine.start()
            guard engine.isRunning else {
                throw RecorderError.engineFailed("音频路由变化后引擎未保持运行")
            }
        } catch {
            discardPreparedGraph()
            throw error
        }
        ShuoshuoSharedStore.appendDebugLog("audio engine prepared tapFormat=\(inputFormat.sampleRate)Hz/\(inputFormat.channelCount)ch target=16000Hz/int16")
        appendAudioSessionSnapshot(context: "standby prepared")
    }

    func start() throws {
        guard !isRecording else { return }
        try prepareForStandby()

        guard let audioWriter else {
            throw RecorderError.engineFailed("录音格式尚未准备好")
        }

        try? FileManager.default.removeItem(at: outputURL)
        try audioWriter.start(outputURL: outputURL)

        isRecording = true
        startDate = Date()
        writtenFrameCount = 0
        ShuoshuoSharedStore.appendDebugLog("audio write started")
        startTimer()
    }

    func stop() -> URL? {
        guard isRecording else { return nil }
        do {
            writtenFrameCount = try audioWriter?.stop() ?? 0
        } catch {
            ShuoshuoSharedStore.appendDebugLog("audio stop error: \(error.localizedDescription)")
        }
        isRecording = false
        level = 0
        ShuoshuoSharedStore.clearAudioLevel()
        timer?.invalidate()
        timer = nil

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? Int) ?? -1
        let seconds = Double(writtenFrameCount) / 16_000.0
        ShuoshuoSharedStore.appendDebugLog("audio write stopped frames=\(writtenFrameCount) (~\(String(format: "%.2f", seconds))s) fileBytes=\(fileSize)")
        if writtenFrameCount == 0 {
            ShuoshuoSharedStore.appendDebugLog("audio warning: 0 frames written, ASR will report empty file")
        }
        return outputURL
    }

    func stopStandby() {
        guard !isRecording else { return }
        resetAudioSession()
    }

    // MARK: - 内部处理

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.startDate else { return }
                self.elapsed = Date().timeIntervalSince(start)
            }
        }
    }

    private func observeAudioSessionEvents() {
        let center = NotificationCenter.default

        center.publisher(for: AVAudioSession.interruptionNotification)
            .sink { notification in
                let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if rawType == AVAudioSession.InterruptionType.began.rawValue {
                    ShuoshuoSharedStore.appendRuntimeEvent(.audioInterruptionBegan)
                } else {
                    let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    let shouldResume = AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume)
                    ShuoshuoSharedStore.appendRuntimeEvent(.audioInterruptionEnded(shouldResume: shouldResume))
                }
            }
            .store(in: &diagnosticCancellables)

        center.publisher(for: AVAudioSession.routeChangeNotification)
            .sink { notification in
                let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
                let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason)
                    .map { String(describing: $0) } ?? "unknown(\(rawReason))"
                ShuoshuoSharedStore.appendRuntimeEvent(.audioRouteChanged(reason: reason))
            }
            .store(in: &diagnosticCancellables)

        center.publisher(for: AVAudioSession.mediaServicesWereLostNotification)
            .sink { _ in ShuoshuoSharedStore.appendRuntimeEvent(.mediaServicesLost) }
            .store(in: &diagnosticCancellables)

        center.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .sink { _ in ShuoshuoSharedStore.appendRuntimeEvent(.mediaServicesReset) }
            .store(in: &diagnosticCancellables)
    }

    private func appendAudioSessionSnapshot(context: String) {
        let session = AVAudioSession.sharedInstance()
        let inputs = session.currentRoute.inputs.map(\.portType.rawValue).joined(separator: ",")
        let outputs = session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ",")
        let bufferDuration = String(format: "%.4f", session.ioBufferDuration)
        ShuoshuoSharedStore.appendDebugLog(
            "audio snapshot context=\(context) engineRunning=\(engine.isRunning) sampleRate=\(session.sampleRate)Hz " +
            "ioBuffer=\(bufferDuration)s input=\(inputs) output=\(outputs)"
        )
    }

    private static func normalizedPower(_ power: Float) -> Float {
        guard power.isFinite else { return 0 }
        let clamped = max(-60, min(0, power))
        return pow(10, clamped / 40)
    }

    /// 在 tap 回调线程上计算 RMS 转 dB，再归一化成 0...1。
    /// 不触碰 self，调用方拿到结果后再切回 main 写 published 属性。
    private static func computeLevel(buffer: AVAudioPCMBuffer) -> Float {
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }

        var sumSquares: Double = 0
        let channelCount = Int(buffer.format.channelCount)

        if let floatData = buffer.floatChannelData {
            for ch in 0..<channelCount {
                let samples = floatData[ch]
                for i in 0..<frameLength {
                    let s = Double(samples[i])
                    sumSquares += s * s
                }
            }
        } else if let int16Data = buffer.int16ChannelData {
            let scale = 1.0 / Double(Int16.max)
            for ch in 0..<channelCount {
                let samples = int16Data[ch]
                for i in 0..<frameLength {
                    let s = Double(samples[i]) * scale
                    sumSquares += s * s
                }
            }
        } else {
            return 0
        }

        let totalSamples = Double(frameLength * channelCount)
        guard totalSamples > 0 else { return 0 }
        let rms = sqrt(sumSquares / totalSamples)
        guard rms > 0 else { return 0 }

        // 把 -50dB ~ 0dB 映射到 0 ~ 1。
        let db = 20 * log10(rms)
        let minDb = -50.0
        let normalized = max(0, min(1, (db - minDb) / -minDb))
        // 用 sqrt 让中低音量段更明显。
        return Float(sqrt(normalized))
    }

    private func applyLevel(_ newLevel: Float) {
        guard isRecording else { return }
        // 加一点平滑，按钮波纹不要抽搐。
        let smoothed = level * 0.55 + newLevel * 0.45
        level = smoothed
        ShuoshuoSharedStore.writeAudioLevel(smoothed)
    }

    private func resetAudioSession() {
        guard UIApplication.shared.applicationState != .background else { return }
        discardPreparedGraph()
        ShuoshuoSharedStore.appendDebugLog("audio engine stopped")
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func discardPreparedGraph() {
        if isPrepared {
            engine.inputNode.removeTap(onBus: 0)
        }
        engine.stop()
        audioWriter = nil
        isPrepared = false
    }
}
