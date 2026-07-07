import Foundation
import Combine
import UIKit

/// 主流程编排：录音 → 转写 → 润色归纳。对应 说说 的核心数据流。
///
/// P0：当 transcriber 实现 `StreamingTranscriber` 时，录音期间就把 PCM 同步推到 WebSocket，
/// 停止时只需等 ASR final 帧，把"录音停止 → 拿到文本"的等待时间从典型 3–5s 降到 ~500ms。
/// 老的"录完整段再发"路径作为流式失败时的降级兜底保留。
@MainActor
final class DictationViewModel: ObservableObject {
    enum Stage: Equatable {
        case idle
        case recording
        case transcribing
        case polishing
        case done
        case error(String)

        var label: String {
            switch self {
            case .idle: return "点击开始说话"
            case .recording: return "正在聆听…"
            case .transcribing: return "正在转写…"
            case .polishing: return "正在归纳整理…"
            case .done: return "完成"
            case .error(let m): return m
            }
        }
    }

    @Published private(set) var stage: Stage = .idle
    @Published private(set) var rawText: String = ""
    @Published private(set) var polishedText: String = ""
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var level: Float = 0

    let recorder = AudioRecorder()
    private let settings: AppSettings
    private let recoveryStore = DictationRecoveryStore.shared
    private var cancellables = Set<AnyCancellable>()
    private var currentTranscriber: Transcriber?
    private var currentStreamingTranscriber: StreamingTranscriber? {
        currentTranscriber as? StreamingTranscriber
    }
    private var liveActivityUpdateTimer: Timer?
    private var currentSessionId: String?

    init(settings: AppSettings) {
        self.settings = settings
        recorder.$elapsed.assign(to: &$elapsed)
        recorder.$level.assign(to: &$level)
    }

    func startRecordingFromKeyboard(sessionId: String? = nil) {
        guard !isRecording, !isBusy else { return }
        currentSessionId = sessionId
        Task { await startRecording() }
    }

    var isRecording: Bool { stage == .recording }
    var canRetryLastRecording: Bool { recoveryStore.retryableItem() != nil }
    var isBusy: Bool {
        switch stage {
        case .transcribing, .polishing: return true
        default: return false
        }
    }

    func toggleRecording() {
        if isRecording {
            Task { await stopAndProcess() }
        } else {
            Task { await startRecording() }
        }
    }

    func startRecordingFromKeyboard() {
        guard !isRecording, !isBusy else { return }
        Task { await startRecording() }
    }

    func stopRecordingFromKeyboard() {
        guard isRecording else { return }
        Task { await stopAndProcess() }
    }

    func retryLastRecording() {
        guard !isRecording, !isBusy,
              let item = recoveryStore.retryableItem(),
              let fileURL = recoveryStore.audioURL(for: item.id) else { return }
        rawText = ""
        polishedText = ""
        Task { await processRecording(fileURL: fileURL, recoveryID: item.id) }
    }

    private func startRecording() async {
        let granted = await recorder.requestPermission()
        guard granted else {
            fail("麦克风权限被拒绝，请在设置中开启")
            return
        }
        rawText = ""
        polishedText = ""

        // 启动Live Activity
        if let sessionId = currentSessionId {
            LiveActivityManager.shared.start(sessionId: sessionId)
        }
        startLiveActivityTimer()

        // LLM 连接预热：录音期间就把 HTTPS/TLS 连接建好放进 URLSession 连接池，
        // 等转写完成时直接复用，省掉 200–500ms 握手时间。
        // 只对云端流水线预热；端侧 polisher 无网络调用，跳过。
        // detached：完全不阻塞录音流程，失败静默吞。
        if let cloudPipeline = settings.makePolisher() as? ShuoshuoCloudPipeline {
            Task.detached(priority: .utility) {
                await cloudPipeline.warmUp()
            }
        }

        // 每次录音用一个独立 transcriber 实例，避免上一轮 session 残留。
        let transcriber = settings.makeTranscriber()
        currentTranscriber = transcriber

        // 流式：先把 PCM sink 接上，让 PCM 在 startSession 返回前就能 buffer 进 transcriber 内部 stream。
        // 然后并行启动 ASR 会话和音频引擎。startSession 不再 await TLS 握手，UI 立刻进入 recording。
        if let streaming = transcriber as? StreamingTranscriber {
            recorder.setPCMStreamSink { [weak streaming] data in
                streaming?.appendPCM(data)
            }
            do {
                // startSession 现在是"立刻返回"的（< 1ms）：建 stream + currentSession 后即返回，
                // WS 握手由内部 sendTask 自己处理。所以 await 它不会卡 UI。
                try await streaming.startSession(locale: settings.locale)
                try recorder.start()
                stage = .recording
                ShuoshuoSharedStore.updateStatus(.recording, message: "正在录音。灵动岛可随时停止。")
                ShuoshuoSharedStore.appendDebugLog("streaming asr session ready engine=\(streaming.displayName)")
            } catch {
                recorder.setPCMStreamSink(nil)
                streaming.cancelSession()
                _ = recorder.stop()
                currentTranscriber = nil
                stopLiveActivityTimer()
                LiveActivityManager.shared.fail(message: error.localizedDescription)
                ShuoshuoSharedStore.appendDebugLog("streaming asr start failed error=\(error.localizedDescription)")
                fail("录音启动失败，请再点一次麦克风重试。\(error.localizedDescription)")
            }
            return
        }

        // 非流式：保持原路径，停止后再读文件 transcribe。
        do {
            try recorder.start()
            stage = .recording
            ShuoshuoSharedStore.updateStatus(.recording, message: "正在录音。灵动岛可随时停止。")
        } catch {
            currentTranscriber = nil
            stopLiveActivityTimer()
            LiveActivityManager.shared.fail(message: error.localizedDescription)
            fail("录音启动失败，请再点一次麦克风重试。\(error.localizedDescription)")
        }
    }

    private func startLiveActivityTimer() {
        stopLiveActivityTimer()
        liveActivityUpdateTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                LiveActivityManager.shared.updateRecording(duration: self.elapsed, level: self.level)
                ShuoshuoSharedStore.writeAudioLevel(self.level)
            }
        }
    }

    private func stopLiveActivityTimer() {
        liveActivityUpdateTimer?.invalidate()
        liveActivityUpdateTimer = nil
        Task { @MainActor in
            ShuoshuoSharedStore.clearAudioLevel()
        }
    }

    private func stopAndProcess() async {
        // 先把 PCM sink 摘掉，防止 stop 收尾产生的最后一片 PCM 进 transcriber 后被 cancelSession 丢掉。
        // 但要在 recorder.stop() 之前摘 —— stop 内部会同步 flush converter，多发的 PCM 反而能让 server 更早 final。
        // 折中：sink 留到 finish 调用前再摘。
        stopLiveActivityTimer()
        guard let fileURL = recorder.stop() else {
            currentStreamingTranscriber?.cancelSession()
            currentTranscriber = nil
            recorder.setPCMStreamSink(nil)
            LiveActivityManager.shared.end()
            stage = .idle
            return
        }
        recorder.setPCMStreamSink(nil)
        LiveActivityManager.shared.updateTranscribing(preview: "")

        // recovery 复制改成异步并发，不阻塞 ASR finish。
        let recoveryTask = Task<UUID?, Never> { [recoveryStore] in
            do {
                let item = try recoveryStore.captureRecording(from: fileURL)
                await MainActor.run {
                    ShuoshuoSharedStore.appendDebugLog("recording retained for recovery")
                }
                return item.id
            } catch {
                await MainActor.run {
                    ShuoshuoSharedStore.appendDebugLog("recording recovery copy failed: \(error.localizedDescription)")
                }
                return nil
            }
        }

        await processRecording(
            fileURL: fileURL,
            recoveryTask: recoveryTask
        )
    }

    /// 历史 recovery 重试入口（已经有 fileURL + recoveryID）。
    private func processRecording(fileURL: URL, recoveryID: UUID?) async {
        await processRecording(
            fileURL: fileURL,
            recoveryTask: Task { recoveryID }
        )
    }

    private func processRecording(fileURL: URL, recoveryTask: Task<UUID?, Never>) async {
        var metrics = DictationProcessingMetrics()
        metrics.markRecordingStopped()

        var backgroundTask: UIBackgroundTaskIdentifier = .invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "shuoshuo.processRecording") {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }
        defer {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
            }
        }

        // 1. 转写
        stage = .transcribing
        LiveActivityManager.shared.updateTranscribing(preview: "")
        ShuoshuoSharedStore.updateStatus(.transcribing, message: "正在转写语音，回到输入框后会自动插入。")

        // 优先用当前流式 session（已经在录音期间持续接收音频）；
        // 没有就回退到 settings.makeTranscriber()（recovery 重试路径）。
        let transcriber: Transcriber = currentTranscriber ?? settings.makeTranscriber()
        let raw: String
        do {
            if let streaming = transcriber as? StreamingTranscriber, transcriber === currentTranscriber {
                raw = try await streaming.finish()
                ShuoshuoSharedStore.appendDebugLog("streaming asr finish success engine=\(streaming.displayName) rawChars=\(raw.count)")
            } else {
                raw = try await transcriber.transcribe(fileURL: fileURL, locale: settings.locale)
                ShuoshuoSharedStore.appendDebugLog("transcribe success engine=\(transcriber.displayName) rawChars=\(raw.count)")
            }
            metrics.markTranscriptionFinished()
        } catch {
            // 流式失败兜底：等 recovery 复制就绪后，用文件路径再跑一次（重新建 session）。
            if let streaming = transcriber as? StreamingTranscriber, transcriber === currentTranscriber {
                streaming.cancelSession()
                ShuoshuoSharedStore.appendDebugLog("streaming asr failed, falling back to file path error=\(error.localizedDescription)")
                do {
                    raw = try await streaming.transcribe(fileURL: fileURL, locale: settings.locale)
                    metrics.markTranscriptionFinished()
                    ShuoshuoSharedStore.appendDebugLog("file fallback transcribe success rawChars=\(raw.count)")
                } catch let fallbackError {
                    currentTranscriber = nil
                    let recoveryID = await recoveryTask.value
                    markRecoveryFailed(recoveryID, message: fallbackError.localizedDescription)
                    stopLiveActivityTimer()
                    LiveActivityManager.shared.fail(message: fallbackError.localizedDescription)
                    fail(fallbackError.localizedDescription)
                    return
                }
            } else {
                currentTranscriber = nil
                let recoveryID = await recoveryTask.value
                markRecoveryFailed(recoveryID, message: error.localizedDescription)
                stopLiveActivityTimer()
                LiveActivityManager.shared.fail(message: error.localizedDescription)
                fail(error.localizedDescription)
                return
            }
        }
        currentTranscriber = nil

        let cleanedRaw = PolishTextPostProcessor.cleanTranscript(raw)
        ShuoshuoSharedStore.appendDebugLog("transcribe cleaned rawChars=\(raw.count) cleanedChars=\(cleanedRaw.count) duplicateRaw=\(PolishTextPostProcessor.hasObviousDuplication(raw))")
        rawText = cleanedRaw
        guard !cleanedRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let recoveryID = await recoveryTask.value
            markRecoveryFailed(recoveryID, message: "没有识别到语音内容")
            fail("没有识别到语音内容，请重试")
            return
        }

        // 此处 await recovery 才能继续后续 markRecoveryCompleted；polish 期间它通常早就完成了。
        let recoveryID = await recoveryTask.value

        // 2. 润色归纳
        stage = .polishing
        LiveActivityManager.shared.updatePolishing(preview: String(cleanedRaw.prefix(30)))
        ShuoshuoSharedStore.updateStatus(.polishing, message: "正在整理成可直接发送的文本。")

        // 短文本快路径：日常对话里"好的/知道了/明白"这类回复不需要 LLM 重写，
        // 直接用清洗稿，省掉 1–2s 的云端往返。
        if Self.canSkipPolishForShortText(cleanedRaw, scene: settings.scene) {
            polishedText = cleanedRaw
            metrics.markPolishFinished()
            ShuoshuoSharedStore.appendDebugLog("polish skip short rawChars=\(cleanedRaw.count) reason=short_text")
            if ShuoshuoSharedStore.saveResult(rawText: cleanedRaw, polishedText: polishedText) {
                markRecoveryCompleted(recoveryID, rawText: cleanedRaw, polishedText: polishedText)
                ShuoshuoSharedStore.appendDebugLog(metrics.logMessage)
                stage = .done
                LiveActivityManager.shared.complete(preview: String(polishedText.prefix(50)))
                UsageStore.shared.append(
                    rawChars: cleanedRaw.count,
                    polishedChars: polishedText.count,
                    durationSec: elapsed
                )
            } else {
                fail("App Group 保存失败，请检查主 App 与键盘扩展的 App Group 配置。")
            }
            return
        }

        let polisher = settings.makePolisher()
        ShuoshuoSharedStore.appendDebugLog("polish start engine=\(polisher.displayName) rawChars=\(cleanedRaw.count) scene=\(settings.scene.rawValue)")
        do {
            if let streamingPolisher = polisher as? any StreamingPolisher {
                // 流式润色：每收到一个 chunk 就写入 App Group，
                // 键盘在 refreshTimer 中读到后立即用 setMarkedText 显示。
                let rawTextForPartial = cleanedRaw
                polishedText = try await streamingPolisher.polish(
                    rawTranscript: cleanedRaw,
                    scene: settings.scene,
                    onPartial: { partialText in
                        Task { @MainActor in
                            LiveActivityManager.shared.updatePolishing(preview: String(partialText.prefix(40)))
                        }
                        ShuoshuoSharedStore.savePartialResult(
                            rawText: rawTextForPartial,
                            polishedText: partialText
                        )
                    }
                )
            } else {
                polishedText = try await polisher.polish(rawTranscript: cleanedRaw, scene: settings.scene)
            }
            metrics.markPolishFinished()
            ShuoshuoSharedStore.appendDebugLog("polish success chars=\(polishedText.count) duplicate=\(PolishTextPostProcessor.hasObviousDuplication(polishedText))")
            guard ShuoshuoSharedStore.saveResult(rawText: cleanedRaw, polishedText: polishedText) else {
                fail("App Group 保存失败，请检查主 App 与键盘扩展的 App Group 配置。")
                return
            }
            markRecoveryCompleted(recoveryID, rawText: cleanedRaw, polishedText: polishedText)
        } catch {
            // 润色失败时也不直接保存逐字稿，避免把重复转写原样插入输入框。
            polishedText = PolishTextPostProcessor.finalize(cleanedRaw, rawFallback: cleanedRaw, scene: settings.scene)
            ShuoshuoSharedStore.appendDebugLog("polish failed fallback chars=\(polishedText.count) error=\(error.localizedDescription)")
            if ShuoshuoSharedStore.saveResult(rawText: cleanedRaw, polishedText: polishedText) {
                metrics.markPolishFinished()
                markRecoveryCompleted(recoveryID, rawText: cleanedRaw, polishedText: polishedText)
                ShuoshuoSharedStore.appendDebugLog(metrics.logMessage)
                fail("归纳失败（已保存清洗稿）：\(error.localizedDescription)")
            } else {
                fail("归纳失败，且 App Group 保存失败：\(error.localizedDescription)")
            }
            return
        }
        ShuoshuoSharedStore.appendDebugLog(metrics.logMessage)
        stage = .done
        LiveActivityManager.shared.complete(preview: String(polishedText.prefix(50)))
        currentSessionId = nil
        UsageStore.shared.append(
            rawChars: cleanedRaw.count,
            polishedChars: polishedText.count,
            durationSec: elapsed
        )
    }

    private func fail(_ message: String) {
        currentStreamingTranscriber?.cancelSession()
        currentTranscriber = nil
        recorder.setPCMStreamSink(nil)
        stopLiveActivityTimer()
        LiveActivityManager.shared.fail(message: message)
        stage = .error(message)
        ShuoshuoSharedStore.updateStatus(.error, message: message)
    }

    private func markRecoveryFailed(_ id: UUID?, message: String) {
        guard let id else { return }
        do {
            try recoveryStore.markFailed(id: id, message: message)
        } catch {
            ShuoshuoSharedStore.appendDebugLog("recovery failure state save failed: \(error.localizedDescription)")
        }
    }

    private func markRecoveryCompleted(_ id: UUID?, rawText: String, polishedText: String) {
        guard let id else { return }
        do {
            try recoveryStore.markCompleted(id: id, rawText: rawText, polishedText: polishedText)
        } catch {
            ShuoshuoSharedStore.appendDebugLog("recovery completion save failed: \(error.localizedDescription)")
        }
    }

    /// 短文本快路径：≤ 15 中文字，无复杂标记，无重复，非笔记/邮件场景。
    /// 这类文本（"好的"、"知道了"、"今天天气真好"）LLM 润色不会产出有意义的改写，
    /// 直接跳过省掉 1–2s 云端往返。
    private static func canSkipPolishForShortText(_ text: String, scene: PolishScene) -> Bool {
        // 笔记/邮件场景即使短也走 LLM 排版。
        switch scene {
        case .email, .notes: return false
        case .general, .message: break
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 15 else { return false }

        // 有重复 → 交给 LLM 去重。
        if PolishTextPostProcessor.hasObviousDuplication(trimmed) { return false }

        // 语义上是"要整理"的指令 → 不跳过。
        let complexityMarkers = ["总结", "整理", "归纳", "邮件", "要点", "步骤", "计划", "方案", "帮我回复", "写一"]
        for marker in complexityMarkers where trimmed.contains(marker) {
            return false
        }

        return true
    }
}
