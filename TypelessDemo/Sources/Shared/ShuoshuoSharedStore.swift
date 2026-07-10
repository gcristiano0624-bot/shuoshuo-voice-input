import Foundation

enum RuntimeDiagnosticEvent: Equatable {
    case appPhase(String)
    case audioInterruptionBegan
    case audioInterruptionEnded(shouldResume: Bool)
    case audioRouteChanged(reason: String)
    case mediaServicesLost
    case mediaServicesReset

    var message: String {
        switch self {
        case .appPhase(let phase):
            return "lifecycle phase=\(phase)"
        case .audioInterruptionBegan:
            return "audio interruption began"
        case .audioInterruptionEnded(let shouldResume):
            return "audio interruption ended shouldResume=\(shouldResume)"
        case .audioRouteChanged(let reason):
            return "audio route changed reason=\(reason)"
        case .mediaServicesLost:
            return "audio media services lost"
        case .mediaServicesReset:
            return "audio media services reset"
        }
    }
}

struct ShuoshuoSharedResult: Equatable {
    var rawText: String
    var polishedText: String
    var updatedAt: Date
    /// 为 true 时表示 LLM 仍在输出中（流式阶段），键盘应用 setMarkedText 显示临时文本；
    /// 为 false 表示最终结果，键盘应 insertText 提交。
    var isStreaming: Bool
}

enum ShuoshuoSharedPhase: String {
    case idle
    case standby
    case requested
    case recording
    case transcribing
    case polishing
    case done
    case error

    var displayText: String {
        switch self {
        case .idle: return "等待语音输入"
        case .standby: return "语音待机中"
        case .requested: return "已请求打开主 App"
        case .recording: return "主 App 正在录音"
        case .transcribing: return "正在转写语音"
        case .polishing: return "正在整理表达"
        case .done: return "整理完成"
        case .error: return "处理失败"
        }
    }
}

struct ShuoshuoSharedStatus: Equatable {
    var phase: ShuoshuoSharedPhase
    var message: String
    var updatedAt: Date
}

enum KeyboardActivationPolicy {
    static func isFreshAppActivity(
        status: ShuoshuoSharedStatus?,
        standbyHeartbeatAt: TimeInterval,
        now: Date = Date(),
        maxAge: TimeInterval = 8
    ) -> Bool {
        let nowTimestamp = now.timeIntervalSince1970
        if standbyHeartbeatAt > 0, nowTimestamp - standbyHeartbeatAt <= maxAge {
            return true
        }

        guard let status, nowTimestamp - status.updatedAt.timeIntervalSince1970 <= maxAge else {
            return false
        }

        switch status.phase {
        case .standby, .recording, .transcribing, .polishing, .done, .error:
            return true
        case .idle, .requested:
            return false
        }
    }
}

enum AutoStartLaunchSource {
    case deepLink
    case pendingFlag
}

enum AutoStartLaunchPolicy {
    static func shouldReturnToHost(_ source: AutoStartLaunchSource) -> Bool {
        source == .deepLink
    }
}

enum StandbyReadinessPolicy {
    static func canDirectStartRecording(
        status: ShuoshuoSharedStatus?,
        standbyHeartbeatAt: TimeInterval,
        now: Date = Date(),
        maxAge: TimeInterval = 8
    ) -> Bool {
        guard status?.phase == .standby else { return false }
        return standbyHeartbeatAt > 0 && now.timeIntervalSince1970 - standbyHeartbeatAt <= maxAge
    }
}

enum ResultInsertionPolicy {
    static func shouldInsert(requestAt: TimeInterval, resultAt: TimeInterval, insertedAt: TimeInterval) -> Bool {
        requestAt > 0 && resultAt >= requestAt && insertedAt < resultAt
    }
}

enum AutoStartRequestPolicy {
    static let maxAge: TimeInterval = 120

    static func isFresh(requestedAt: TimeInterval, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        requestedAt > 0 && now - requestedAt <= maxAge
    }
}

enum ShuoshuoSharedStore {
    static let appGroupID = "group.com.hugoguan.shuoshuo"

    private enum Keys {
        static let rawText = "shared.rawText"
        static let polishedText = "shared.polishedText"
        static let updatedAt = "shared.updatedAt"
        static let isStreaming = "shared.isStreaming"
        static let recordingRequestAt = "shared.recordingRequestAt"
        static let standbyRequestAt = "shared.standbyRequestAt"
        static let recordingStopRequestAt = "shared.recordingStopRequestAt"
        static let insertedResultAt = "shared.insertedResultAt"
        static let standbyHeartbeatAt = "shared.standbyHeartbeatAt"
        static let debugLog = "shared.debugLog"
        static let debugLogTimes = "shared.debugLogTimes"
        static let phase = "shared.phase"
        static let statusMessage = "shared.statusMessage"
        static let statusUpdatedAt = "shared.statusUpdatedAt"
        static let audioLevel = "shared.audioLevel"
        static let audioLevelAt = "shared.audioLevelAt"
        static let autoStartRecordingRequestedAt = "shared.autoStartRecordingRequestedAt"
        static let keyboardDeferredRecordingRequestedAt = "shared.keyboardDeferredRecordingRequestedAt"
        // 键盘被动观察：记录最近一次插入宿主 App 的文本，用于 re-activation 时比对。
        static let lastInsertedText = "shared.lastInsertedText"
        static let lastInsertedAt = "shared.lastInsertedAt"
        // 键盘拉起主 App 之前记录的前台宿主 app bundleId，用于待机就绪后把用户拉回原 App。
        static let lastHostBundleId = "shared.lastHostBundleId"
        static let lastHostRecordedAt = "shared.lastHostRecordedAt"
        static let lastHostPID = "shared.lastHostPID"
        static let lastHostPIDRecordedAt = "shared.lastHostPIDRecordedAt"
        static let lastReturnDiagnostics = "shared.lastReturnDiagnostics"
        static let lastReturnDiagnosticsAt = "shared.lastReturnDiagnosticsAt"
        static let currentVoiceSession = "voice.current.session"
    }

    static var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    // MARK: - Auto Start Recording

    /// 键盘点麦克风准备跳转 App 前调用：标记"主 App 启动后立刻开始录音"。
    /// App 侧在 onAppear / scenePhase active / handleDeepLink 三处消费此标志。
    /// 超时自动失效，防止历史标志被误触发；窗口要覆盖用户手动补救打开 App 的时间。
    @discardableResult
    static func markAutoStartRecordingRequested() -> Bool {
        guard let defaults else { return false }
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.autoStartRecordingRequestedAt)
        defaults.synchronize()
        return true
    }

    /// 主 App 侧消费 autoStart 标志：未过期 → true，并立即清除该标志避免重入。
    @discardableResult
    static func consumeAutoStartRecordingRequested() -> Bool {
        guard let defaults else { return false }
        let requestedAt = defaults.double(forKey: Keys.autoStartRecordingRequestedAt)
        guard requestedAt > 0 else { return false }
        guard AutoStartRequestPolicy.isFresh(requestedAt: requestedAt) else {
            defaults.removeObject(forKey: Keys.autoStartRecordingRequestedAt)
            return false
        }
        defaults.removeObject(forKey: Keys.autoStartRecordingRequestedAt)
        defaults.synchronize()
        return true
    }

    /// 手动清除 autoStart 标志（跳转取消 / 录音已开始 / 异常情况兜底）。
    @discardableResult
    static func clearAutoStartRecordingRequested() -> Bool {
        guard let defaults else { return false }
        defaults.removeObject(forKey: Keys.autoStartRecordingRequestedAt)
        defaults.synchronize()
        return true
    }

    @discardableResult
    static func markKeyboardDeferredRecordingRequested() -> Bool {
        guard let defaults else { return false }
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.keyboardDeferredRecordingRequestedAt)
        defaults.synchronize()
        appendDebugLog("keyboard deferred recording requested", defaults: defaults)
        return true
    }

    @discardableResult
    static func consumeKeyboardDeferredRecordingRequested() -> Bool {
        guard let defaults else { return false }
        let requestedAt = defaults.double(forKey: Keys.keyboardDeferredRecordingRequestedAt)
        guard AutoStartRequestPolicy.isFresh(requestedAt: requestedAt) else {
            defaults.removeObject(forKey: Keys.keyboardDeferredRecordingRequestedAt)
            defaults.synchronize()
            return false
        }
        defaults.removeObject(forKey: Keys.keyboardDeferredRecordingRequestedAt)
        defaults.synchronize()
        return true
    }

    @discardableResult
    static func clearKeyboardDeferredRecordingRequested() -> Bool {
        guard let defaults else { return false }
        defaults.removeObject(forKey: Keys.keyboardDeferredRecordingRequestedAt)
        defaults.synchronize()
        return true
    }

    static var isAvailable: Bool {
        defaults != nil
    }

    @discardableResult
    static func saveVoiceSession(_ session: VoiceSession) -> Bool {
        guard let defaults,
              let data = try? JSONEncoder().encode(session) else {
            return false
        }
        defaults.set(data, forKey: Keys.currentVoiceSession)
        defaults.synchronize()
        appendDebugLog("voice session saved id=\(session.sessionId) host=\(session.candidateHost ?? "nil")", defaults: defaults)
        return true
    }

    static func loadVoiceSession(maxAge: TimeInterval = 300) -> VoiceSession? {
        guard let defaults,
              let data = defaults.data(forKey: Keys.currentVoiceSession),
              let session = try? JSONDecoder().decode(VoiceSession.self, from: data),
              Date().timeIntervalSince1970 - session.createdAt <= maxAge else {
            return nil
        }
        return session
    }

    @discardableResult
    static func clearVoiceSession() -> Bool {
        guard let defaults else { return false }
        defaults.removeObject(forKey: Keys.currentVoiceSession)
        defaults.synchronize()
        return true
    }

    @discardableResult
    static func saveResult(rawText: String, polishedText: String) -> Bool {
        guard let defaults else { return false }
        defaults.set(rawText, forKey: Keys.rawText)
        defaults.set(polishedText, forKey: Keys.polishedText)
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.updatedAt)
        defaults.set(false, forKey: Keys.isStreaming)
        writeStatus(.done, message: "整理结果已保存，可回到键盘插入。", defaults: defaults)
        appendDebugLog("saveResult done raw=\(rawText.count) polished=\(polishedText.count)", defaults: defaults)
        defaults.synchronize()
        return true
    }

    /// 流式润色过程中保存中间结果。写文本但不设 phase=.done，
    /// 键盘可以预览但不会自动插入。
    @discardableResult
    static func savePartialResult(rawText: String, polishedText: String) -> Bool {
        guard let defaults else { return false }
        defaults.set(rawText, forKey: Keys.rawText)
        defaults.set(polishedText, forKey: Keys.polishedText)
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.updatedAt)
        defaults.set(true, forKey: Keys.isStreaming)
        defaults.synchronize()
        return true
    }

    static func loadResult() -> ShuoshuoSharedResult? {
        guard let defaults else { return nil }
        let polishedText = defaults.string(forKey: Keys.polishedText) ?? ""
        let rawText = defaults.string(forKey: Keys.rawText) ?? ""
        guard !polishedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let timestamp = defaults.double(forKey: Keys.updatedAt)
        return ShuoshuoSharedResult(
            rawText: rawText,
            polishedText: polishedText,
            updatedAt: timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : Date.distantPast,
            isStreaming: defaults.bool(forKey: Keys.isStreaming)
        )
    }

    @discardableResult
    static func markRecordingRequested() -> Bool {
        guard let defaults else { return false }
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.recordingRequestAt)
        defaults.removeObject(forKey: Keys.recordingStopRequestAt)
        defaults.removeObject(forKey: Keys.insertedResultAt)
        writeStatus(.requested, message: "正在尝试打开主 App 录音。", defaults: defaults)
        appendDebugLog("recordingRequested", defaults: defaults)
        defaults.synchronize()
        return true
    }

    @discardableResult
    static func markStandbyRequested() -> Bool {
        guard let defaults else { return false }
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.standbyRequestAt)
        writeStatus(.requested, message: "正在打开 说说 语音待机。", defaults: defaults)
        appendDebugLog("standbyRequested", defaults: defaults)
        defaults.synchronize()
        return true
    }

    @discardableResult
    static func markStandbyHeartbeat() -> Bool {
        guard let defaults else { return false }
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.standbyHeartbeatAt)
        defaults.synchronize()
        return true
    }

    @discardableResult
    static func clearStandbyHeartbeat() -> Bool {
        guard let defaults else { return false }
        defaults.removeObject(forKey: Keys.standbyHeartbeatAt)
        defaults.synchronize()
        return true
    }

    @discardableResult
    static func markRecordingStopRequested() -> Bool {
        guard let defaults else { return false }
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.recordingStopRequestAt)
        writeStatus(.transcribing, message: "已请求结束录音，正在准备转写。", defaults: defaults)
        appendDebugLog("recordingStopRequested", defaults: defaults)
        defaults.synchronize()
        return true
    }

    @discardableResult
    static func updateStatus(_ phase: ShuoshuoSharedPhase, message: String) -> Bool {
        guard let defaults else { return false }
        writeStatus(phase, message: message, defaults: defaults)
        appendDebugLog("status \(phase.rawValue): \(message)", defaults: defaults)
        defaults.synchronize()
        return true
    }

    static func loadStatus() -> ShuoshuoSharedStatus? {
        guard let defaults else { return nil }
        guard let rawPhase = defaults.string(forKey: Keys.phase),
              let phase = ShuoshuoSharedPhase(rawValue: rawPhase) else {
            return nil
        }
        let timestamp = defaults.double(forKey: Keys.statusUpdatedAt)
        return ShuoshuoSharedStatus(
            phase: phase,
            message: defaults.string(forKey: Keys.statusMessage) ?? phase.displayText,
            updatedAt: timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : Date.distantPast
        )
    }

    static func recordingRequestTimestamp() -> TimeInterval {
        defaults?.double(forKey: Keys.recordingRequestAt) ?? 0
    }

    static func recordingStopRequestTimestamp() -> TimeInterval {
        defaults?.double(forKey: Keys.recordingStopRequestAt) ?? 0
    }

    static func standbyHeartbeatTimestamp() -> TimeInterval {
        defaults?.double(forKey: Keys.standbyHeartbeatAt) ?? 0
    }

    /// 主 App 在录音过程中以 ~10Hz 频率写入实时电平 0...1，
    /// 供键盘扩展读取来驱动按钮波纹动画。
    @discardableResult
    static func writeAudioLevel(_ level: Float) -> Bool {
        guard let defaults else { return false }
        let clamped = max(0, min(1, level))
        defaults.set(Double(clamped), forKey: Keys.audioLevel)
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.audioLevelAt)
        return true
    }

    /// 读取最新音量电平。如果时间戳过旧（>0.6s），返回 0，避免键盘卡在停止前的最后一帧。
    static func loadAudioLevel(maxAge: TimeInterval = 0.6) -> Float {
        guard let defaults else { return 0 }
        let updatedAt = defaults.double(forKey: Keys.audioLevelAt)
        guard updatedAt > 0,
              Date().timeIntervalSince1970 - updatedAt <= maxAge else {
            return 0
        }
        return Float(defaults.double(forKey: Keys.audioLevel))
    }

    @discardableResult
    static func clearAudioLevel() -> Bool {
        guard let defaults else { return false }
        defaults.set(0, forKey: Keys.audioLevel)
        defaults.set(0, forKey: Keys.audioLevelAt)
        return true
    }

    static func hasFreshStandbyHeartbeat(maxAge: TimeInterval = 8) -> Bool {
        let heartbeat = standbyHeartbeatTimestamp()
        return heartbeat > 0 && Date().timeIntervalSince1970 - heartbeat <= maxAge
    }

    static func canDirectStartRecording(maxAge: TimeInterval = 8) -> Bool {
        StandbyReadinessPolicy.canDirectStartRecording(
            status: loadStatus(),
            standbyHeartbeatAt: standbyHeartbeatTimestamp(),
            maxAge: maxAge
        )
    }

    static func hasFreshAppActivity(maxAge: TimeInterval = 8) -> Bool {
        KeyboardActivationPolicy.isFreshAppActivity(
            status: loadStatus(),
            standbyHeartbeatAt: standbyHeartbeatTimestamp(),
            maxAge: maxAge
        )
    }

    static func shouldAutoInsertLatestResult() -> Bool {
        guard let defaults, let result = loadResult() else { return false }
        let requestAt = defaults.double(forKey: Keys.recordingRequestAt)
        let insertedAt = defaults.double(forKey: Keys.insertedResultAt)
        let resultAt = result.updatedAt.timeIntervalSince1970
        return ResultInsertionPolicy.shouldInsert(
            requestAt: requestAt,
            resultAt: resultAt,
            insertedAt: insertedAt
        )
    }

    static func debugLog() -> [String] {
        defaults?.stringArray(forKey: Keys.debugLog) ?? []
    }

    static func clearDebugLog() {
        guard let defaults else { return }
        defaults.removeObject(forKey: Keys.debugLog)
        defaults.removeObject(forKey: Keys.debugLogTimes)
        defaults.synchronize()
    }

    @discardableResult
    static func appendDebugLog(_ message: String) -> Bool {
        guard let defaults else { return false }
        appendDebugLog(message, defaults: defaults)
        defaults.synchronize()
        return true
    }

    @discardableResult
    static func appendRuntimeEvent(_ event: RuntimeDiagnosticEvent) -> Bool {
        appendDebugLog(event.message)
    }

    @discardableResult
    static func appendReturnDiagnostics(_ message: String) -> Bool {
        guard let defaults else { return false }
        let now = Date().timeIntervalSince1970
        var diagnostics = defaults.stringArray(forKey: Keys.lastReturnDiagnostics) ?? []
        let timestamp = Date().formatted(date: .omitted, time: .standard)
        diagnostics.append("\(timestamp) \(message)")
        if diagnostics.count > 80 {
            diagnostics.removeFirst(diagnostics.count - 80)
        }
        defaults.set(diagnostics, forKey: Keys.lastReturnDiagnostics)
        defaults.set(now, forKey: Keys.lastReturnDiagnosticsAt)
        appendDebugLog(message, defaults: defaults)
        defaults.synchronize()
        return true
    }

    @discardableResult
    static func markLatestResultInserted() -> Bool {
        guard let defaults, let result = loadResult() else { return false }
        defaults.set(result.updatedAt.timeIntervalSince1970, forKey: Keys.insertedResultAt)
        defaults.synchronize()
        return true
    }

    private static func writeStatus(_ phase: ShuoshuoSharedPhase, message: String, defaults: UserDefaults) {
        defaults.set(phase.rawValue, forKey: Keys.phase)
        defaults.set(message, forKey: Keys.statusMessage)
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.statusUpdatedAt)
    }

    /// 日志最多保留天数。超过的旧条目在每次追加时自动滚删。
    private static let debugLogMaxAge: TimeInterval = 7 * 24 * 60 * 60

    private static func appendDebugLog(_ message: String, defaults: UserDefaults) {
        let now = Date().timeIntervalSince1970
        let timestamp = Date().formatted(date: .omitted, time: .standard)
        let line = "\(timestamp) \(message)"
        var log = defaults.stringArray(forKey: Keys.debugLog) ?? []
        var times = defaults.array(forKey: Keys.debugLogTimes) as? [Double] ?? []

        // 对齐：如果两边数量不一致，以较短的为准重新对齐，防止历史脏数据。
        if log.count != times.count {
            let n = min(log.count, times.count)
            log = Array(log.suffix(n))
            times = Array(times.suffix(n))
        }

        // 滚删超过 7 天的旧条目。
        let cutoff = now - debugLogMaxAge
        while let first = times.first, first < cutoff {
            times.removeFirst()
            log.removeFirst()
        }

        log.append(line)
        times.append(now)

        // 硬上限保护，避免极端情况下无限增长。上限要足够覆盖一次完整
        // “键盘拉起主 App -> 回宿主 -> 录音/ASR”链路，否则 ASR 帧会挤掉回跳诊断。
        let hardLimit = 1_200
        if log.count > hardLimit {
            log.removeFirst(log.count - hardLimit)
            times.removeFirst(times.count - hardLimit)
        }

        defaults.set(log, forKey: Keys.debugLog)
        defaults.set(times, forKey: Keys.debugLogTimes)
        NSLog("[说说] %@", line)
    }

    // MARK: - Keyboard passive observation (last inserted text)

    /// 键盘调用：记录本次插入宿主 App 的文本和时间戳。
    static func recordInsertedText(_ text: String) {
        defaults?.set(text, forKey: Keys.lastInsertedText)
        defaults?.set(Date().timeIntervalSince1970, forKey: Keys.lastInsertedAt)
    }

    /// 键盘调用：读取上次插入的文本。超过 10 分钟视为过期（用户可能已切走很久）。
    static func loadLastInsertedText() -> String? {
        guard let text = defaults?.string(forKey: Keys.lastInsertedText), !text.isEmpty else { return nil }
        let ts = defaults?.double(forKey: Keys.lastInsertedAt) ?? 0
        guard ts > 0, Date().timeIntervalSince1970 - ts < 600 else { return nil }
        return text
    }

    static func clearLastInsertedText() {
        defaults?.removeObject(forKey: Keys.lastInsertedText)
        defaults?.removeObject(forKey: Keys.lastInsertedAt)
    }

    // MARK: - Host App bundle id (for return-to-host flow)

    /// 键盘点击语音、准备拉起主 App 之前调用：把当前前台宿主 app 的 bundleId 记下。
    /// 主 App 待机就绪后用 `HostAppReturner.bringToFront(bundleId:)` 把用户拉回。
    @discardableResult
    static func recordHostBundleId(_ bundleId: String) -> Bool {
        guard let defaults, isValidHostBundleId(bundleId) else {
            appendDebugLog("host bundleId rejected value=\(bundleId)")
            clearHostBundleId()
            return false
        }
        defaults.set(bundleId, forKey: Keys.lastHostBundleId)
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastHostRecordedAt)
        defaults.synchronize()
        return true
    }

    /// 主 App 侧读取最近一次键盘记录的宿主 bundleId。
    /// 超过 5 分钟视为过期（用户可能已切走很久）。
    static func loadFreshHostBundleId(maxAge: TimeInterval = 300) -> String? {
        guard let defaults,
              let bundleId = defaults.string(forKey: Keys.lastHostBundleId) else {
            return nil
        }
        guard isValidHostBundleId(bundleId) else {
            appendDebugLog("host bundleId stale invalid cleared value=\(bundleId)", defaults: defaults)
            clearHostBundleId()
            return nil
        }
        let recordedAt = defaults.double(forKey: Keys.lastHostRecordedAt)
        guard recordedAt > 0,
              Date().timeIntervalSince1970 - recordedAt <= maxAge else {
            appendDebugLog("host bundleId stale expired cleared value=\(bundleId)", defaults: defaults)
            clearHostBundleId()
            return nil
        }
        return bundleId
    }

    @discardableResult
    static func beginHostAppLaunchAttempt() -> Bool {
        guard let defaults else { return false }
        defaults.removeObject(forKey: Keys.lastHostBundleId)
        defaults.removeObject(forKey: Keys.lastHostRecordedAt)
        defaults.removeObject(forKey: Keys.lastHostPID)
        defaults.removeObject(forKey: Keys.lastHostPIDRecordedAt)
        defaults.removeObject(forKey: Keys.lastReturnDiagnostics)
        defaults.removeObject(forKey: Keys.lastReturnDiagnosticsAt)
        defaults.synchronize()
        appendDebugLog("host launch state reset", defaults: defaults)
        return true
    }

    @discardableResult
    static func recordHostProcessId(_ pid: Int32) -> Bool {
        guard let defaults, pid > 1 else {
            appendDebugLog("host pid rejected value=\(pid)")
            return false
        }
        defaults.set(Int(pid), forKey: Keys.lastHostPID)
        defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastHostPIDRecordedAt)
        defaults.synchronize()
        appendDebugLog("host pid recorded value=\(pid)", defaults: defaults)
        return true
    }

    static func loadFreshHostProcessId(maxAge: TimeInterval = 300) -> Int32? {
        guard let defaults else { return nil }
        let pid = defaults.integer(forKey: Keys.lastHostPID)
        let recordedAt = defaults.double(forKey: Keys.lastHostPIDRecordedAt)
        guard pid > 1,
              recordedAt > 0,
              Date().timeIntervalSince1970 - recordedAt <= maxAge else {
            if pid > 1 {
                appendDebugLog("host pid stale expired cleared value=\(pid)", defaults: defaults)
                clearHostBundleId()
            }
            return nil
        }
        return Int32(pid)
    }

    @discardableResult
    static func clearHostBundleId() -> Bool {
        guard let defaults else { return false }
        defaults.removeObject(forKey: Keys.lastHostBundleId)
        defaults.removeObject(forKey: Keys.lastHostRecordedAt)
        defaults.removeObject(forKey: Keys.lastHostPID)
        defaults.removeObject(forKey: Keys.lastHostPIDRecordedAt)
        defaults.synchronize()
        return true
    }

    private static func isValidHostBundleId(_ bundleId: String) -> Bool {
        let normalized = bundleId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty, normalized.contains(".") else { return false }
        guard !normalized.contains("viewservice") else { return false }
        guard !normalized.hasPrefix("com.hugoguan.shuoshuo") else { return false }
        return normalized != "null" &&
            normalized != "(null)" &&
            normalized != "<null>" &&
            normalized != "nil" &&
            normalized != "<nil>"
    }
}
