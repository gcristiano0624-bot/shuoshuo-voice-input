import SwiftUI
import UIKit
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var settings = AppSettings()
    @StateObject private var vm: DictationViewModel
    @ObservedObject private var pipKeepAlive = PictureInPictureKeepAliveManager.shared
    @State private var showSettings = false
    @State private var showStats = false
    @State private var handoffMessage: String?
    @AppStorage("voiceStandbyEnabled") private var voiceStandbyEnabled = false
    @State private var standbyTimer: Timer?
    @State private var standbyBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    @State private var isStartingStandby = false
    @State private var standbyWarning: String?
    @State private var recordingRequestTracker = RecordingRequestTracker()
    @State private var lastStandbyHeartbeatAt: TimeInterval = 0
    @State private var shouldReturnToHostAfterStandby = false

    @State private var snappedHostBundleIds: [String] = []
    @State private var autoStartSessionId: String?
    @State private var returnJumpScheduled = false
    @State private var pendingAutoStartConsumeTask: Task<Void, Never>?

    @State private var showDictionaryManager = false
    /// 键盘传入 autoStart=1 时置 true：主 App 起完待机后只写入"回键盘后录音"标记，
    /// 真正录音等键盘重新出现在输入框后开始。
    @State private var shouldAutoStartRecording = false
    init() {
        let s = AppSettings()
        _settings = StateObject(wrappedValue: s)
        _vm = StateObject(wrappedValue: DictationViewModel(settings: s))
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    statusCard
                    if PersonalDictionary.pendingCount > 0 {
                        Button {
                            showDictionaryManager = true
                        } label: {
                            HStack {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .foregroundStyle(.orange)
                                Text("有 \(PersonalDictionary.pendingCount) 个疑似错词待确认")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    voiceStandbyCard
                    keyboardSetupCard
                    if shouldShowReturnHint {
                        returnHintCard
                    }
                    if !vm.polishedText.isEmpty {
                        resultCard(title: "归纳整理", text: vm.polishedText, accent: .accentColor, primary: true)
                    }
                    if !vm.rawText.isEmpty {
                        resultCard(title: "原始转写稿", text: vm.rawText, accent: .secondary, primary: false)
                    }
                    Spacer(minLength: 80)
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("说说")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showStats = true } label: { Image(systemName: "chart.bar.fill") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .safeAreaInset(edge: .bottom) { recordBar }
            .sheet(isPresented: $showSettings) {
                SettingsView(settings: settings)
            }
            .sheet(isPresented: $showStats) {
                NavigationStack {
                    StatsView()
                }
            }.onOpenURL { url in handleDeepLink(url) }
            .sheet(isPresented: $showDictionaryManager) {
                DictionaryManagerView()
            }
            .onChange(of: vm.stage) { _, stage in
                updateHandoffMessage(for: stage)
                restartStandbyIfNeeded(after: stage)
            }
            .onChange(of: scenePhase) { _, phase in
                ShuoshuoSharedStore.appendRuntimeEvent(.appPhase(String(describing: phase)))
                // 主 App 任何方式被切到 active（用户手动点图标 / 后台恢复 / deep link）
                // 都检查持久标志，确保键盘埋下的"自动录音"诉求不会因为 iOS 拦截 deep link 而丢失。
                if phase == .active {
                    schedulePendingAutoStartConsume(reason: "sceneActive")
                }
            }
            .onAppear {
                // 首次冷启动也消费一次。scenePhase=active 在冷启动时可能先于 onOpenURL，
                // onAppear 至少能覆盖从键盘手动切 App 的情况。
                schedulePendingAutoStartConsume(reason: "onAppear")
            }
            .onChange(of: voiceStandbyEnabled) { _, enabled in
                if enabled {
                    startVoiceStandby()
                } else {
                    stopVoiceStandby()
                }
            }
            .onAppear {
                if voiceStandbyEnabled && standbyTimer == nil && !shouldAutoStartRecording {
                    startVoiceStandby()
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if settings.voiceStandbyLaunchMode == .floatingOverlay {
                PiPKeepAliveHostView(manager: pipKeepAlive)
                    .frame(width: 8, height: 8)
                    .opacity(0.02)
                    .allowsHitTesting(false)
            }
        }
    }
    private var statusCard: some View {
        VStack(spacing: 12) {
            HStack {
                Circle()
                    .fill(vm.isRecording ? Color.red : Color.green)
                    .frame(width: 10, height: 10)
                Text(vm.stage.label)
                    .font(.headline)
                Spacer()
                if vm.isRecording {
                    Text(timeString(vm.elapsed))
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            if vm.isRecording {
                levelMeter
            }
            HStack(spacing: 8) {
                Label(settings.useCloud ? "云端润色" : "端侧润色", systemImage: settings.useCloud ? "cloud" : "lock.iphone")
                Divider().frame(height: 14)
                Label(localeName(settings.locale), systemImage: "globe")
                Divider().frame(height: 14)
                Label(settings.scene.rawValue, systemImage: "wand.and.stars")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let handoffMessage {
                Text(handoffMessage)
                    .font(.caption)
                    .foregroundStyle(.blue)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if vm.canRetryLastRecording, !vm.isBusy, !vm.isRecording {
                Button {
                    vm.retryLastRecording()
                } label: {
                    Label("重新识别上次录音", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }
    private var levelMeter: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule().fill(Color.red.opacity(0.7))
                    .frame(width: max(4, geo.size.width * CGFloat(vm.level)))
            }
        }
        .frame(height: 8)
    }
    private func resultCard(title: String, text: String, accent: Color, primary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(primary ? Color.accentColor : .secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = text
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.caption)
                }
            }
            Text(text)
                .font(primary ? .body : .callout)
                .foregroundStyle(primary ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(primary ? Color.accentColor.opacity(0.3) : Color.clear, lineWidth: 1)
        )
    }
    private var voiceStandbyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: voiceStandbyEnabled ? "waveform.circle.fill" : "waveform.circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(voiceStandbyEnabled ? .blue : .secondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text("免跳转语音待机")
                        .font(.headline)
                    Text(voiceStandbyDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if let standbyWarning {
                        Text(standbyWarning)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Text("当前方案：\(settings.voiceStandbyLaunchMode.displayName)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if settings.voiceStandbyLaunchMode == .backgroundStandby {
                        Text("2.1 主方案：首次开启后尝试自动回到输入框；失败时保留在说说并记录原因。")
                            .font(.footnote)
                            .foregroundStyle(.blue)
                    }
                    if settings.voiceStandbyLaunchMode == .floatingOverlay, pipKeepAlive.isActive {
                        Text("PiP 保活已开启，回到输入框后键盘会直接接管录音。")
                            .font(.footnote)
                            .foregroundStyle(.blue)
                    } else if settings.voiceStandbyLaunchMode == .floatingOverlay, let pipError = pipKeepAlive.lastErrorMessage {
                        Text("PiP 保活未启动：\(pipError)")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer()
                Toggle("", isOn: $voiceStandbyEnabled)
                    .labelsHidden()
            }
            Text("说明：iOS 第三方键盘不能直接使用麦克风，因此需要主 App 处于语音待机。待机只使用后台音频播放保活，开始录音前会自动释放。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }

    private var voiceStandbyDescription: String {
        if voiceStandbyEnabled {
            switch settings.voiceStandbyLaunchMode {
            case .backgroundStandby, .returnToHost:
                return "免跳转待机已开启。正在尝试返回输入框；若未自动返回，请手动切回。"
            case .floatingOverlay:
                return "已开启。回到输入框后，说说 键盘麦克风可直接开始/结束录音。"
            }
        }
        return "开启后主 App 会在后台音频待机，键盘无需反复跳转即可发起录音。"
    }

    private var keyboardSetupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "keyboard")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text("启用 说说 键盘")
                        .font(.headline)
                    Text("iOS 不允许 App 直接添加第三方键盘，需要在系统设置中手动启用。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                setupStep("1", "打开设置后进入：通用 → 键盘 → 键盘。")
                setupStep("2", "点“添加新键盘…”，在第三方键盘中选择 说说。")
                setupStep("3", "进入 说说，打开“允许完全访问”，用于读取 App Group 整理结果。")
            }

            Button {
                openAppSettings()
            } label: {
                Label("打开系统设置", systemImage: "gearshape")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 1)
        )
    }

    private func setupStep(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color.accentColor, in: Circle())
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var shouldShowReturnHint: Bool {
        guard handoffMessage != nil else { return false }
        switch vm.stage {
        case .done, .error:
            return true
        default:
            return false
        }
    }

    private var returnHintCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(returnHintTitle, systemImage: returnHintIcon)
                .font(.subheadline.weight(.semibold))
            Text(returnHintBody)
                .font(.callout)
                .foregroundStyle(.secondary)
            if !vm.polishedText.isEmpty {
                Button {
                    UIPasteboard.general.string = vm.polishedText
                } label: {
                    Label("复制整理结果", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(returnHintStrokeColor.opacity(0.28), lineWidth: 1)
        )
    }

    private var returnHintTitle: String {
        switch vm.stage {
        case .done: return "整理完成，可以回到输入框"
        case .error: return "处理遇到问题"
        default: return "继续录音"
        }
    }

    private var returnHintIcon: String {
        switch vm.stage {
        case .done: return "keyboard"
        case .error: return "exclamationmark.triangle"
        default: return "mic"
        }
    }

    private var returnHintBody: String {
        switch vm.stage {
        case .done:
            return "请回到刚才的输入框并切到 说说 键盘。键盘会自动插入最新整理结果。"
        case .error:
            return "键盘会显示这次失败原因。你可以回到输入框重新点击语音按钮，或在主 App 调整 ASR/云端模型配置后重试。"
        default:
            return ""
        }
    }

    private var returnHintStrokeColor: Color {
        switch vm.stage {
        case .error: return .red
        default: return .accentColor
        }
    }

    private var recordBar: some View {
        RecordingControlBar(
            isRecording: vm.isRecording,
            isBusy: vm.isBusy,
            elapsedText: timeString(vm.elapsed),
            level: vm.level,
            action: toggleRecordingFromApp
        )
        .background(.bar)
    }
    private func timeString(_ t: TimeInterval) -> String {
        String(format: "%02d:%02d", Int(t) / 60, Int(t) % 60)
    }
    private func localeName(_ code: String) -> String {
        AppSettings.availableLocales.first { $0.0 == code }?.1 ?? code
    }
    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
    private func toggleRecordingFromApp() {
        InteractionFeedback.play(vm.isRecording ? .voiceStop : .voiceStart)
        vm.toggleRecording()
    }

    private var shouldAttemptAutomaticReturn: Bool {
        switch settings.voiceStandbyLaunchMode {
        case .floatingOverlay:
            return false
        case .backgroundStandby, .returnToHost:
            return true
        }
    }

    private var backgroundStandbyManualReturnMessage: String {
        "免跳转待机已开启，但没有自动回到刚才的输入框。请手动切回，之后 说说 键盘麦克风会直接开始/结束录音。"
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme == "shuoshuo" else { return }
        let action = url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard action == "record" else { return }
        pendingAutoStartConsumeTask?.cancel()
        pendingAutoStartConsumeTask = nil

        // 解析 URL 参数：shuoshuo://record?autoStart=1 表示起完待机后返回，回到键盘再开始录音。
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        let urlAutoStart = params.first { $0.name == "autoStart" }?.value == "1"
        let urlSessionId = params.first { $0.name == "sessionId" }?.value
        // 持久标志优先，URL 参数次之；任一存在即触发自动录音。
        let autoStart = ShuoshuoSharedStore.consumeAutoStartRecordingRequested() || urlAutoStart

        // 立即快照当前 runningApplications：deep link 唤起主 App 的瞬间，
        // 键盘宿主 app 仍在 running 列表最前，此时快照最准确。
        if autoStart {
            snappedHostBundleIds = HostAppReturner.currentForegroundHostBundleIds()
            autoStartSessionId = urlSessionId
            returnJumpScheduled = false
            ShuoshuoSharedStore.appendDebugLog("deepLink snapped hosts=\(snappedHostBundleIds) sessionId=\(urlSessionId ?? "nil")")
        }

        shouldReturnToHostAfterStandby = shouldAttemptAutomaticReturn && AutoStartLaunchPolicy.shouldReturnToHost(.deepLink)
        shouldAutoStartRecording = autoStart
        voiceStandbyEnabled = true
        // autoStart 路径：由 prepareStandbyAndStartRecordingThenReturn() 统一处理待机+延迟录音；
        // 非浮层路径会继续尝试自动回跳；失败时保持在说说并提示手动切回。
        // 不再额外调用 startVoiceStandby() 避免重复异步任务导致标志位竞争。
        if autoStart {
            prepareStandbyAndStartRecordingThenReturn()
        } else {
            startVoiceStandby()
        }
        if autoStart, shouldAttemptAutomaticReturn {
            handoffMessage = "正在返回原输入框，回到 说说 键盘后会自动开始录音。"
        } else if autoStart {
            handoffMessage = "正在开启免跳转待机。开启后请回到原输入框，之后 说说 键盘麦克风会直接控制录音。"
        } else {
            handoffMessage = "已开启语音待机。请回到原输入框，再点 说说 键盘麦克风开始说话。"
        }
    }

    private func schedulePendingAutoStartConsume(reason: String) {
        pendingAutoStartConsumeTask?.cancel()
        pendingAutoStartConsumeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            ShuoshuoSharedStore.appendDebugLog("main delayed pending autoStart check reason=\(reason)")
            consumePendingAutoStartIfNeeded()
            pendingAutoStartConsumeTask = nil
        }
    }

    private func consumePendingAutoStartIfNeeded() {
        guard !vm.isRecording, !vm.isBusy else {
            ShuoshuoSharedStore.clearAutoStartRecordingRequested()
            return
        }
        guard ShuoshuoSharedStore.consumeAutoStartRecordingRequested() else { return }
        ShuoshuoSharedStore.appendDebugLog("main consume pending autoStart (manual open path)")

        if snappedHostBundleIds.isEmpty {
            snappedHostBundleIds = HostAppReturner.currentForegroundHostBundleIds()
            ShuoshuoSharedStore.appendDebugLog("main currentForegroundHostBundleIds=\(snappedHostBundleIds)")
        }
        if snappedHostBundleIds.isEmpty {
            snappedHostBundleIds = HostAppReturner.previousForegroundHostBundleIds()
            ShuoshuoSharedStore.appendDebugLog("main previousForegroundHostBundleIds=\(snappedHostBundleIds)")
        }
        if snappedHostBundleIds.isEmpty {
            let allApps = HostAppReturner.allRunningApplications()
            snappedHostBundleIds = allApps.filter {
                $0 != "com.hugoguan.shuoshuo" &&
                $0 != "com.hugoguan.shuoshuo.keyboard" &&
                $0 != "com.apple.springboard" &&
                $0 != "com.apple.splashboard"
            }
            ShuoshuoSharedStore.appendDebugLog("main allRunningApplications filtered=\(snappedHostBundleIds)")
        }

        if let firstHost = snappedHostBundleIds.first {
            ShuoshuoSharedStore.recordHostBundleId(firstHost)
            ShuoshuoSharedStore.appendDebugLog("main recorded host bundleId=\(firstHost)")
        }

        shouldReturnToHostAfterStandby = shouldAttemptAutomaticReturn
        shouldAutoStartRecording = true
        returnJumpScheduled = false
        voiceStandbyEnabled = true

        ShuoshuoSharedStore.updateStatus(.requested, message: "正在启动录音...")
        beginStandbyBackgroundTask()
        prepareStandbyAndStartRecordingThenReturn()
    }

    private func updateHandoffMessage(for stage: DictationViewModel.Stage) {
        guard handoffMessage != nil else { return }
        switch stage {
        case .done:
            handoffMessage = "整理结果已准备好。请回到原输入框，切到 说说 键盘后会自动插入。"
        case .error(let message):
            handoffMessage = "本次处理失败：\(message)"
        default:
            break
        }
    }

    private func prepareStandbyAndStartRecordingThenReturn() {
        guard shouldAutoStartRecording else { return }

        isStartingStandby = true
        let sessionId = autoStartSessionId ?? UUID().uuidString
        autoStartSessionId = sessionId

        Task { @MainActor in
            let granted = await vm.recorder.requestPermission()
            guard granted else {
                isStartingStandby = false
                ShuoshuoSharedStore.updateStatus(.error, message: "麦克风权限未授予。")
                return
            }
            do {
                recordingRequestTracker.beginSession(
                    existingStart: ShuoshuoSharedStore.recordingRequestTimestamp(),
                    existingStop: ShuoshuoSharedStore.recordingStopRequestTimestamp()
                )
                try vm.recorder.prepareForStandby()
                isStartingStandby = false
                ShuoshuoSharedStore.updateStatus(.standby, message: "准备就绪。")
                ShuoshuoSharedStore.markStandbyHeartbeat()
                beginStandbyBackgroundTask()
                startStandbyPolling()
                await startFloatingOverlayIfNeeded(reason: "autoStartStandby")

                ShuoshuoSharedStore.appendDebugLog("autoStart standby prepared, deferring recording to keyboard")

                shouldAutoStartRecording = false
                ShuoshuoSharedStore.markKeyboardDeferredRecordingRequested()
                if shouldAttemptAutomaticReturn {
                    ShuoshuoSharedStore.updateStatus(.standby, message: "语音待机已开启。回到输入框后会自动开始录音。")
                    returnToHostOrSuspend()
                } else {
                    standbyWarning = backgroundStandbyManualReturnMessage
                    handoffMessage = backgroundStandbyManualReturnMessage
                    ShuoshuoSharedStore.updateStatus(.standby, message: "免跳转待机已开启。请手动回到输入框后继续。")
                    ShuoshuoSharedStore.appendDebugLog("standby ready autoStart manual return required")
                }
            } catch {
                isStartingStandby = false
                ShuoshuoSharedStore.updateStatus(.error, message: "待机准备失败: \(error.localizedDescription)")
            }
        }
    }

    private func startVoiceStandby() {
        guard !isStartingStandby, !vm.isRecording else { return }
        if standbyTimer != nil, vm.recorder.isStandbyReady {
            ShuoshuoSharedStore.updateStatus(.standby, message: "语音待机中。回到输入框后可直接点麦克风。")
            ShuoshuoSharedStore.markStandbyHeartbeat()
            ShuoshuoSharedStore.appendDebugLog("standby already running")
            // standby 已在运行，写入回键盘后自动录音请求。
            if shouldAutoStartRecording {
                shouldAutoStartRecording = false
                ShuoshuoSharedStore.appendDebugLog("standby already running, defer autoStart to keyboard")
                ShuoshuoSharedStore.markKeyboardDeferredRecordingRequested()
                ShuoshuoSharedStore.updateStatus(.standby, message: shouldAttemptAutomaticReturn ? "语音待机已开启。回到输入框后会自动开始录音。" : "免跳转待机已开启。请手动回到输入框后继续。")
                Task { @MainActor in
                    await startFloatingOverlayIfNeeded(reason: "standbyAlreadyRunningAutoStart")
                    if shouldAttemptAutomaticReturn {
                        returnToHostOrSuspend()
                    } else {
                        standbyWarning = backgroundStandbyManualReturnMessage
                        handoffMessage = backgroundStandbyManualReturnMessage
                        ShuoshuoSharedStore.appendDebugLog("standby already running autoStart manual return required")
                    }
                }
            }
            return
        }
        if standbyTimer != nil {
            standbyTimer?.invalidate()
            standbyTimer = nil
            endStandbyBackgroundTask()
            ShuoshuoSharedStore.appendDebugLog("standby timer stale; rebuilding audio graph")
        }
        recordingRequestTracker.beginSession(
            existingStart: ShuoshuoSharedStore.recordingRequestTimestamp(),
            existingStop: ShuoshuoSharedStore.recordingStopRequestTimestamp()
        )
        isStartingStandby = true
        Task { @MainActor in
            let granted = await vm.recorder.requestPermission()
            guard granted else {
                isStartingStandby = false
                voiceStandbyEnabled = false
                ShuoshuoSharedStore.updateStatus(.error, message: "麦克风权限被拒绝，无法开启语音待机。")
                return
            }

            isStartingStandby = false
            standbyWarning = nil
            do {
                try vm.recorder.prepareForStandby()
            } catch {
                standbyWarning = "后台录音待机启动失败，系统可能很快暂停免跳转。\(error.localizedDescription)"
                ShuoshuoSharedStore.appendDebugLog("prepareForStandby failed: \(error.localizedDescription)")
                ShuoshuoSharedStore.updateStatus(.error, message: "语音待机恢复失败，请返回 说说 重试。")
                return
            }
            ShuoshuoSharedStore.updateStatus(.standby, message: "语音待机中。回到输入框后可直接点麦克风。")
            ShuoshuoSharedStore.markStandbyHeartbeat()
            ShuoshuoSharedStore.appendDebugLog("standby prepared")
            beginStandbyBackgroundTask()
            startStandbyPolling()
            await startFloatingOverlayIfNeeded(reason: "voiceStandby")
            // autoStart 优先：主 App 只准备待机并写入"回键盘后录音"标记；
            // 真正录音必须等键盘重新出现在输入框后触发。
            if shouldAutoStartRecording {
                shouldAutoStartRecording = false
                ShuoshuoSharedStore.appendDebugLog("standby autoStart deferred to keyboard")
                ShuoshuoSharedStore.markKeyboardDeferredRecordingRequested()
                if shouldAttemptAutomaticReturn {
                    ShuoshuoSharedStore.updateStatus(.standby, message: "语音待机已开启。回到输入框后会自动开始录音。")
                    returnToHostOrSuspend()
                } else {
                    standbyWarning = backgroundStandbyManualReturnMessage
                    handoffMessage = backgroundStandbyManualReturnMessage
                    ShuoshuoSharedStore.updateStatus(.standby, message: "免跳转待机已开启。请手动回到输入框后继续。")
                    ShuoshuoSharedStore.appendDebugLog("standby prepared autoStart manual return required")
                }
            } else if shouldReturnToHostAfterStandby {
                returnToHostOrSuspend()
            }
        }
    }

    private func startFloatingOverlayIfNeeded(reason: String) async {
        switch settings.voiceStandbyLaunchMode {
        case .floatingOverlay:
            await pipKeepAlive.start(reason: reason)
        case .backgroundStandby, .returnToHost:
            ShuoshuoSharedStore.appendDebugLog("pip skipped mode=standbyReturn reason=\(reason)")
            return
        }
    }

    private func stopVoiceStandby() {
        standbyTimer?.invalidate()
        standbyTimer = nil
        isStartingStandby = false
        vm.recorder.stopStandby()
        pipKeepAlive.stop(reason: "voiceStandbyDisabled")
        endStandbyBackgroundTask()
        if !vm.isRecording {
            ShuoshuoSharedStore.clearStandbyHeartbeat()
            ShuoshuoSharedStore.updateStatus(.idle, message: "语音待机已关闭。")
        }
    }
    private func startStandbyPolling() {
        standbyTimer?.invalidate()
        standbyTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            Task { @MainActor in
                handleStandbyRequests()
            }
        }
    }

    private func handleStandbyRequests() {
        guard voiceStandbyEnabled else { return }
        let startAt = ShuoshuoSharedStore.recordingRequestTimestamp()
        let stopAt = ShuoshuoSharedStore.recordingStopRequestTimestamp()

        if !vm.isRecording, !vm.isBusy, recordingRequestTracker.consumeStart(startAt) {
            ShuoshuoSharedStore.updateStatus(.requested, message: "正在启动录音。")
            ShuoshuoSharedStore.appendDebugLog("main consume start startAt=\(startAt) stopAt=\(stopAt)")
            Task { @MainActor in
                vm.startRecordingFromKeyboard()
            }
            return
        }

        if vm.isRecording, recordingRequestTracker.consumeStop(stopAt) {
            ShuoshuoSharedStore.appendDebugLog("main consume stop stopAt=\(stopAt)")
            vm.stopRecordingFromKeyboard()
            return
        }

        if !vm.isRecording, !vm.isBusy {
            let now = Date().timeIntervalSince1970
            if now - lastStandbyHeartbeatAt >= 1 {
                lastStandbyHeartbeatAt = now
                ShuoshuoSharedStore.markStandbyHeartbeat()
            }
        }
    }

    private func restartStandbyIfNeeded(after stage: DictationViewModel.Stage) {
        guard voiceStandbyEnabled else { return }
        switch stage {
        case .done, .error:
            ShuoshuoSharedStore.appendDebugLog("restartStandby stage=\(stage)")
            startVoiceStandby()
        default:
            break
        }
    }

    private func beginStandbyBackgroundTask() {
        guard standbyBackgroundTask == .invalid else { return }
        standbyBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "说说.voiceStandby") {
            Task { @MainActor in
                endStandbyBackgroundTask()
                standbyWarning = "系统已暂停免跳转待机。回到 说说 后会自动恢复。"
                if voiceStandbyEnabled {
                    ShuoshuoSharedStore.updateStatus(.standby, message: "语音待机已开启。若按钮无响应，请先回到 说说 再返回输入框。")
                }
            }
        }
    }

    private func endStandbyBackgroundTask() {
        guard standbyBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(standbyBackgroundTask)
        standbyBackgroundTask = .invalid
    }

    private func returnToHostOrSuspend() {
        guard shouldReturnToHostAfterStandby else { return }
        shouldReturnToHostAfterStandby = false
        shouldAutoStartRecording = false
        ShuoshuoSharedStore.appendDebugLog("executing returnToHostOrSuspend")
        let didReturn = performReturnToHost()

        if !didReturn {
            handleReturnFailure()
        }

        snappedHostBundleIds = []
    }

    private func handleReturnFailure() {
        switch settings.voiceStandbyLaunchMode {
        case .backgroundStandby, .returnToHost:
            standbyWarning = "没有识别到可回跳的宿主 App，已保持在说说，不再回到桌面。"
            ShuoshuoSharedStore.appendDebugLog("return failed mode=standbyReturn keep foreground")
        case .floatingOverlay:
            ShuoshuoSharedStore.appendDebugLog("return failed mode=floatingOverlay waiting for PiP before backgrounding")
            Task { @MainActor in
                let pipActivated = await pipKeepAlive.waitForActivation(timeout: 1.2)
                guard pipActivated else {
                    standbyWarning = "iOS 没有允许 PiP 保活启动，暂时无法自动回到原输入框。"
                    ShuoshuoSharedStore.appendDebugLog("floatingOverlay PiP inactive, keep app foreground")
                    return
                }
                ShuoshuoSharedStore.appendDebugLog("floatingOverlay PiP active, background app")
                UIApplication.shared.perform(NSSelectorFromString("suspend"))
            }
        }
    }

    private func performReturnToHost() -> Bool {
        let savedHost = ShuoshuoSharedStore.loadFreshHostBundleId()
        let savedSession = ShuoshuoSharedStore.loadVoiceSession()
        let savedHostPID = savedSession?.hostPID ?? ShuoshuoSharedStore.loadFreshHostProcessId()
        let pidResolvedHost = savedHostPID.flatMap { HostAppReturner.bundleIdentifier(forProcessId: $0) }
        let pidResolvedProcessName = savedHostPID.flatMap { HostAppReturner.processName(forProcessId: $0) }

        ShuoshuoSharedStore.appendReturnDiagnostics("returnToHost attempts: savedHost=\(savedHost ?? "nil") savedPID=\(savedHostPID.map(String.init) ?? "nil") pidHost=\(pidResolvedHost ?? "nil") pidName=\(pidResolvedProcessName ?? "nil") snapped=\(snappedHostBundleIds) sessionHost=\(savedSession?.candidateHost ?? "nil")")

        var seenHostKeys = Set<String>()
        var hostKeys: [String] = []
        func appendHostKey(_ key: String?, source: String) {
            guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !key.isEmpty,
                  !seenHostKeys.contains(key) else {
                return
            }
            seenHostKeys.insert(key)
            hostKeys.append(key)
            ShuoshuoSharedStore.appendReturnDiagnostics("return candidate hostKey=\(key) source=\(source)")
        }

        appendHostKey(savedSession?.candidateHost, source: "session")
        if let savedHost {
            appendHostKey(ReturnTargetResolver.hostKey(forBundleId: savedHost), source: "savedBundleId:\(savedHost)")
        }
        if let pidResolvedHost {
            appendHostKey(ReturnTargetResolver.hostKey(forBundleId: pidResolvedHost), source: "pidBundleId:\(pidResolvedHost)")
        }
        if let pidResolvedProcessName {
            appendHostKey(ReturnTargetResolver.hostKey(forProcessName: pidResolvedProcessName), source: "pidProcessName:\(pidResolvedProcessName)")
        }
        for host in snappedHostBundleIds {
            appendHostKey(ReturnTargetResolver.hostKey(forBundleId: host), source: "snappedBundleId:\(host)")
        }

        // 策略1：已知宿主 -> URL scheme。它不依赖 LSApplicationWorkspace 的枚举结果。
        for hostKey in hostKeys {
            let session = VoiceSession(
                sessionId: autoStartSessionId ?? savedSession?.sessionId ?? UUID().uuidString,
                createdAt: Date().timeIntervalSince1970,
                triggerSource: "app-return",
                candidateHost: hostKey,
                hostPID: savedHostPID,
                locale: nil,
                selectedText: nil
            )
            if URLSchemeReturner.bringHostToFrontByScheme(session: session) {
                ShuoshuoSharedStore.appendReturnDiagnostics("return strategy=urlScheme hostKey=\(hostKey)")
                return true
            }
        }

        // 策略2：键盘保存的bundleId -> LSApplicationWorkspace
        if let host = savedHost, HostAppReturner.bringToFront(bundleId: host) {
            ShuoshuoSharedStore.appendReturnDiagnostics("return strategy=savedHost-LSWorkspace host=\(host)")
            return true
        }

        // 策略3：PID 反查出的 bundleId -> LSApplicationWorkspace
        if let host = pidResolvedHost, HostAppReturner.bringToFront(bundleId: host) {
            ShuoshuoSharedStore.appendReturnDiagnostics("return strategy=pidHost-LSWorkspace host=\(host)")
            return true
        }

        // 策略4：快照的bundleId -> LSApplicationWorkspace
        for host in snappedHostBundleIds {
            if HostAppReturner.bringToFront(bundleId: host) {
                ShuoshuoSharedStore.appendReturnDiagnostics("return strategy=snappedHost-LSWorkspace host=\(host)")
                return true
            }
        }

        // 策略5：系统 previous-app 导航动作。它不依赖宿主 bundleId，适合作为最后兜底。
        if HostAppReturner.performSystemNavigationBackAction() {
            ShuoshuoSharedStore.appendReturnDiagnostics("return strategy=systemNavigationBackAction")
            return true
        }

        ShuoshuoSharedStore.appendReturnDiagnostics("return failed no strategy succeeded hostKeys=\(hostKeys) savedHost=\(savedHost ?? "nil") pidHost=\(pidResolvedHost ?? "nil") snapped=\(snappedHostBundleIds)")
        return false
    }
}

#Preview {
    ContentView()
}
