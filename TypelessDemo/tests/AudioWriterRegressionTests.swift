import AVFoundation
import Foundation

@main
enum AudioWriterRegressionTests {
    static func main() throws {
        try convertsOneSecondOfLivePCMWithoutInflatingDuration()
        try standbySessionDoesNotReplayOldRecordingCommands()
        try voiceStartUsesStrongDoublePulse()
        try voiceStopHasDistinctConfirmation()
        try deleteAndClearUseStrongDistinctPatterns()
        try swipeUpDeleteRequiresReleaseToClear()
        try swipeBackDownCancelsClear()
        try horizontalEscapeCancelsDeleteGesture()
        try recordingSessionAllowsHaptics()
        try runtimeDiagnosticsUseStableLabels()
        try failedRecordingIsRetainedForRetry()
        try completedRecoveryKeepsTextAndRemovesAudio()
        try recoveryHistoryKeepsOnlyLatestTwentyItems()
        try processingMetricsUseStableStageLabels()
        try manualInsertionPreventsDuplicateAutoInsert()
        try keyboardDoesNotExposeManualResultActions()
        try sendAndLineBreakUseDistinctCommands()
        try keyboardContainsSendAndLineBreakWithoutAtButton()
        try settingsExposeConfigurationImportExport()
        try appActivityTreatsRecordingAsFreshActivation()
        try keyboardStartsActivationWatchdogBeforeOpenCallback()
        try keyboardUsesResponderChainOpenURLFallback()
        try keyboardTriesResponderChainHostDetectionBeforeWorkspace()
        try hostBundleIdPlaceholdersAreRejected()
        try returnToHostUsesSystemNavigationFallback()
        try autoStartRequestWindowCoversManualRecovery()
        try autoStartRecordingIsDeferredUntilKeyboardReturns()
        try autoStartStandbyInitializesRecordingRequestTracker()
        try manualPendingAutoStartDoesNotReturnToHost()
        try appAutoStartDoesNotReplayFreshRecordingRequest()
        try idleStatusDoesNotDirectStartWithStaleStandbyHeartbeat()
        try stoppedPreparedEngineRebuildsAudioGraph()
        try keyboardUsesExpandedVoiceToSendSpacing()
        try keyboardClearsSystemInputAssistantGroups()
        try hostAppReturnerRejectsEmptyAndSystemBundleIds()
        try hostAppReturnerForegroundListNeverContainsSelfBundleId()
        try hostAppReturnerCanResolveBundleIdFromPID()
        try hostAppReturnerCanResolveProcessNameFromPID()
        try keyboardResolvesDetectedHostPIDBeforeSavingSession()
        try keyboardResolvesHostBundleIdFromAuditToken()
        try keyboardUsesHostBundleIDKVCProbe()
        try standbyAndReturnModesAreMergedInSettings()
        try voiceSessionCarriesCandidateHostForReturnResolver()
        try returnTargetResolverOnlyOpensWhitelistedCandidateHost()
        try urlSchemeReturnerDoesNotBlindlyOpenFallbackApps()
        try urlSchemeReturnerDoesNotBlockMainThreadWaitingForOpenURL()
        try autoStartDeepLinkDefersRecordingUntilKeyboardReturns()
        try failedHostReturnDoesNotMinimizeAppToDesktop()
        print("PASS: AudioWriterRegressionTests")
    }

    private static func convertsOneSecondOfLivePCMWithoutInflatingDuration() throws {
        guard let inputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 1,
            interleaved: false
        ), let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16_000,
            channels: 1,
            interleaved: true
        ) else {
            throw TestFailure("无法创建测试音频格式")
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("audio-writer-regression-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let writer = try PCM16AudioWriter(inputFormat: inputFormat, targetFormat: targetFormat)
        try writer.start(outputURL: outputURL)

        let bufferFrames = 1_000
        for bufferIndex in 0..<48 {
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: inputFormat,
                frameCapacity: AVAudioFrameCount(bufferFrames)
            ), let samples = buffer.floatChannelData?[0] else {
                throw TestFailure("无法创建测试音频 buffer")
            }
            buffer.frameLength = AVAudioFrameCount(bufferFrames)
            for frame in 0..<bufferFrames {
                let sampleIndex = bufferIndex * bufferFrames + frame
                samples[frame] = 0.25 * sin(2 * .pi * 440 * Float(sampleIndex) / 48_000)
            }
            try writer.write(buffer)
        }

        let writtenFrames = try writer.stop()
        let file = try AVAudioFile(forReading: outputURL)
        guard file.processingFormat.sampleRate == 16_000 else {
            throw TestFailure("输出采样率错误：\(file.processingFormat.sampleRate)")
        }
        guard (15_900...16_100).contains(Int(file.length)) else {
            throw TestFailure("1 秒输入被写成 \(file.length) 帧")
        }
        guard writtenFrames == Int(file.length) else {
            throw TestFailure("帧计数 \(writtenFrames) 与文件长度 \(file.length) 不一致")
        }
    }

    private static func standbySessionDoesNotReplayOldRecordingCommands() throws {
        var tracker = RecordingRequestTracker()
        tracker.beginSession(existingStart: 100, existingStop: 110)

        guard !tracker.consumeStart(100) else {
            throw TestFailure("待机启动后重放了历史 start 命令")
        }
        guard tracker.consumeStart(120) else {
            throw TestFailure("没有接受待机启动后的新 start 命令")
        }
        guard !tracker.consumeStop(110) else {
            throw TestFailure("新录音被历史 stop 命令立即停止")
        }
        guard tracker.consumeStop(130) else {
            throw TestFailure("没有接受本轮录音的新 stop 命令")
        }
    }

    private static func voiceStartUsesStrongDoublePulse() throws {
        let pulses = InteractionFeedbackPattern.voiceStart.pulses
        guard pulses.count == 2,
              pulses[0].kind == .heavyImpact,
              pulses[0].intensity == 1,
              pulses[0].delay == 0,
              pulses[1].kind == .rigidImpact,
              pulses[1].intensity == 1,
              (0.06...0.10).contains(pulses[1].delay) else {
            throw TestFailure("开始录音没有使用清晰的 heavy + rigid 双段反馈")
        }
    }

    private static func voiceStopHasDistinctConfirmation() throws {
        let pulses = InteractionFeedbackPattern.voiceStop.pulses
        guard pulses.count == 2,
              pulses[0].kind == .rigidImpact,
              pulses[1].kind == .successNotification else {
            throw TestFailure("结束录音没有使用 rigid + success 确认反馈")
        }
    }

    private static func deleteAndClearUseStrongDistinctPatterns() throws {
        let singleDelete = InteractionFeedbackPattern.deleteSingle.pulses
        guard singleDelete.count == 1,
              singleDelete[0].kind == .rigidImpact,
              singleDelete[0].intensity == 1 else {
            throw TestFailure("单次删除不是满强度 rigid 反馈")
        }

        let clear = InteractionFeedbackPattern.clearAll.pulses
        guard clear.map(\.kind) == [.heavyImpact, .warningNotification] else {
            throw TestFailure("清空输入没有使用 heavy + warning 反馈")
        }
    }

    private static func swipeUpDeleteRequiresReleaseToClear() throws {
        var gesture = DeleteGestureStateMachine()
        gesture.begin()
        guard gesture.isPromptVisible else {
            throw TestFailure("按下删除键后没有显示上滑清空提示")
        }

        gesture.update(horizontal: 0, vertical: -50)
        guard gesture.isClearArmed else {
            throw TestFailure("上滑超过阈值后没有进入待清空状态")
        }
        guard gesture.end() == .clearAll else {
            throw TestFailure("待清空状态松手后没有执行清空")
        }
    }

    private static func swipeBackDownCancelsClear() throws {
        var gesture = DeleteGestureStateMachine()
        gesture.begin()
        gesture.update(horizontal: 0, vertical: -50)
        gesture.update(horizontal: 0, vertical: -10)

        guard !gesture.isClearArmed,
              gesture.end() == .deleteOne else {
            throw TestFailure("上滑后滑回安全区没有取消清空")
        }
    }

    private static func horizontalEscapeCancelsDeleteGesture() throws {
        var gesture = DeleteGestureStateMachine()
        gesture.begin()
        gesture.update(horizontal: 90, vertical: -50)
        gesture.update(horizontal: 0, vertical: -50)
        guard gesture.isTracking,
              !gesture.isPromptVisible,
              gesture.end() == .none else {
            throw TestFailure("手指横向移出删除键后仍执行了删除")
        }
    }

    private static func recordingSessionAllowsHaptics() throws {
        guard AudioSessionPolicy.allowsHapticsDuringRecording else {
            throw TestFailure("录音音频会话没有允许系统触觉")
        }
    }

    private static func runtimeDiagnosticsUseStableLabels() throws {
        let events: [(RuntimeDiagnosticEvent, String)] = [
            (.appPhase("background"), "lifecycle phase=background"),
            (.audioInterruptionBegan, "audio interruption began"),
            (.audioInterruptionEnded(shouldResume: true), "audio interruption ended shouldResume=true"),
            (.audioRouteChanged(reason: "oldDeviceUnavailable"), "audio route changed reason=oldDeviceUnavailable"),
            (.mediaServicesLost, "audio media services lost"),
            (.mediaServicesReset, "audio media services reset")
        ]

        for (event, expected) in events where event.message != expected {
            throw TestFailure("诊断事件文本不稳定：\(event.message)")
        }
    }

    private static func failedRecordingIsRetainedForRetry() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("shuoshuo-recovery-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.wav")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([1, 2, 3, 4]).write(to: source)

        let store = try DictationRecoveryStore(directory: directory.appendingPathComponent("store"))
        let item = try store.captureRecording(from: source)
        try FileManager.default.removeItem(at: source)
        try store.markFailed(id: item.id, message: "network unavailable")

        guard let retryURL = store.retryableAudioURL(),
              FileManager.default.fileExists(atPath: retryURL.path),
              try Data(contentsOf: retryURL) == Data([1, 2, 3, 4]),
              store.items.first?.state == .failed else {
            throw TestFailure("识别失败后没有保留可重试录音")
        }
    }

    private static func completedRecoveryKeepsTextAndRemovesAudio() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("shuoshuo-recovery-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("source.wav")
        try Data([9, 8, 7]).write(to: source)

        let store = try DictationRecoveryStore(directory: directory.appendingPathComponent("store"))
        let item = try store.captureRecording(from: source)
        guard let audioURL = store.audioURL(for: item.id) else {
            throw TestFailure("录音捕获后没有生成恢复文件")
        }
        try store.markCompleted(id: item.id, rawText: "原始稿", polishedText: "整理稿")

        guard store.items.first?.state == .completed,
              store.items.first?.polishedText == "整理稿",
              !FileManager.default.fileExists(atPath: audioURL.path) else {
            throw TestFailure("成功后没有保留文字或清理临时音频")
        }
    }

    private static func recoveryHistoryKeepsOnlyLatestTwentyItems() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("shuoshuo-recovery-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try DictationRecoveryStore(directory: directory.appendingPathComponent("store"))

        for index in 0..<22 {
            let source = directory.appendingPathComponent("source-\(index).wav")
            try Data([UInt8(index)]).write(to: source)
            _ = try store.captureRecording(from: source)
        }

        guard store.items.count == 20 else {
            throw TestFailure("恢复历史没有限制为最近 20 条：\(store.items.count)")
        }
    }

    private static func processingMetricsUseStableStageLabels() throws {
        var metrics = DictationProcessingMetrics(startedAt: Date(timeIntervalSince1970: 10))
        metrics.markTranscriptionFinished(at: Date(timeIntervalSince1970: 11.25))
        metrics.markPolishFinished(at: Date(timeIntervalSince1970: 13.5))
        guard metrics.logMessage == "latency asr=1.25s polish=2.25s total=3.50s" else {
            throw TestFailure("处理耗时日志格式不稳定：\(metrics.logMessage)")
        }
    }

    private static func manualInsertionPreventsDuplicateAutoInsert() throws {
        guard ResultInsertionPolicy.shouldInsert(requestAt: 10, resultAt: 12, insertedAt: 0),
              !ResultInsertionPolicy.shouldInsert(requestAt: 10, resultAt: 12, insertedAt: 12),
              !ResultInsertionPolicy.shouldInsert(requestAt: 13, resultAt: 12, insertedAt: 0) else {
            throw TestFailure("手动插入后的结果仍可能被自动重复插入")
        }
    }

    private static func keyboardDoesNotExposeManualResultActions() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = projectRoot.appendingPathComponent("KeyboardExtension/ShuoshuoKeyboardView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let forbidden = ["recoveryActions", "pendingResult", "Label(\"插入\"", "Label(\"复制\""]
        guard forbidden.allSatisfy({ !source.contains($0) }) else {
            throw TestFailure("键盘仍暴露识别结果的手动插入或复制功能")
        }
    }

    private static func sendAndLineBreakUseDistinctCommands() throws {
        guard KeyboardTextCommand.send == .insertText("\n"),
              KeyboardTextCommand.lineBreak == .markedText("\n", selectedLocation: 1) else {
            throw TestFailure("发送与换行没有使用约定的两种输入语义")
        }
    }

    private static func keyboardContainsSendAndLineBreakWithoutAtButton() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = projectRoot.appendingPathComponent("KeyboardExtension/ShuoshuoKeyboardView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        guard source.contains("Text(\"发送\")"),
              source.contains("accessibilityLabel(\"换行\")"),
              !source.contains("Text(\"@\")"),
              !source.contains("accessibilityLabel(\"@\")") else {
            throw TestFailure("键盘没有按设计提供发送/换行按钮，或错误加入了 @ 按钮")
        }
    }

    private static func settingsExposeConfigurationImportExport() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsURL = projectRoot.appendingPathComponent("Sources/Views/SettingsView.swift")
        let appSettingsURL = projectRoot.appendingPathComponent("Sources/App/AppSettings.swift")
        let settingsSource = try String(contentsOf: settingsURL, encoding: .utf8)
        let appSettingsSource = try String(contentsOf: appSettingsURL, encoding: .utf8)

        guard settingsSource.contains("Label(\"导出配置文件\""),
              settingsSource.contains("Label(\"导入配置文件\""),
              settingsSource.contains(".fileExporter("),
              settingsSource.contains(".fileImporter(") else {
            throw TestFailure("设置页没有提供配置导入/导出入口")
        }

        for key in ["cloudAPIKey", "doubaoAPIKey", "doubaoAccessToken", "mimoAPIKey"] {
            guard appSettingsSource.contains("var \(key): String") else {
                throw TestFailure("配置备份缺少关键字段：\(key)")
            }
        }
    }

    private static func appActivityTreatsRecordingAsFreshActivation() throws {
        let now = Date(timeIntervalSince1970: 200)
        let freshRecording = ShuoshuoSharedStatus(
            phase: .recording,
            message: "正在录音。",
            updatedAt: Date(timeIntervalSince1970: 199)
        )
        let staleRecording = ShuoshuoSharedStatus(
            phase: .recording,
            message: "旧录音。",
            updatedAt: Date(timeIntervalSince1970: 180)
        )

        guard KeyboardActivationPolicy.isFreshAppActivity(
            status: freshRecording,
            standbyHeartbeatAt: 0,
            now: now
        ) else {
            throw TestFailure("键盘没有把新鲜录音状态视为 App 已激活")
        }
        guard !KeyboardActivationPolicy.isFreshAppActivity(
            status: staleRecording,
            standbyHeartbeatAt: 0,
            now: now
        ) else {
            throw TestFailure("过期录音状态不应继续视为 App 已激活")
        }
        guard KeyboardActivationPolicy.isFreshAppActivity(
            status: nil,
            standbyHeartbeatAt: 196,
            now: now
        ) else {
            throw TestFailure("新鲜待机心跳没有被视为 App 已激活")
        }
    }

    private static func keyboardStartsActivationWatchdogBeforeOpenCallback() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = projectRoot.appendingPathComponent("KeyboardExtension/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        guard let watchdogRange = source.range(of: "waitForAppActivation(checkCount: 0"),
              let openRange = source.range(of: "openContainingApp(url)") else {
            throw TestFailure("键盘缺少 App 激活监视或打开主 App 调用")
        }
        guard watchdogRange.lowerBound < openRange.lowerBound else {
            throw TestFailure("App 激活监视仍然依赖 extensionContext.open 回调")
        }
    }

    private static func keyboardUsesResponderChainOpenURLFallback() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = projectRoot.appendingPathComponent("KeyboardExtension/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        let viewSourceURL = projectRoot.appendingPathComponent("KeyboardExtension/ShuoshuoKeyboardView.swift")
        let viewSource = try String(contentsOf: viewSourceURL, encoding: .utf8)

        guard source.contains("openViaResponderChain(url)"),
              source.contains("openViaApplicationRuntime(url)"),
              source.contains("openURL:options:completionHandler:"),
              source.contains("extensionContext?.open(url)"),
              source.contains("NSSelectorFromString(\"openURL:\")"),
              viewSource.contains("onRequestRecording()") else {
            throw TestFailure("键盘没有使用 responder-chain + UIApplication runtime + extensionContext 兜底拉起主 App")
        }
        guard !viewSource.contains("@Environment(\\.openURL)"),
              !viewSource.contains("OpenURLAction"),
              !source.contains("EnvironmentValues().openURL"),
              !source.contains("UIApplication.shared.") else {
            throw TestFailure("键盘仍依赖 SwiftUI openURL 环境")
        }
    }

    private static func keyboardTriesResponderChainHostDetectionBeforeWorkspace() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: projectRoot.appendingPathComponent("KeyboardExtension/KeyboardViewController.swift"),
            encoding: .utf8
        )

        guard let hostDetection = source.range(of: "private func currentForegroundHostBundleId()"),
              let responderProbe = source.range(of: "hostBundleIdFromKeyboardRuntime", range: hostDetection.lowerBound..<source.endIndex),
              let workspaceProbe = source.range(of: "lsApplicationWorkspace()", range: hostDetection.lowerBound..<source.endIndex),
              responderProbe.lowerBound < workspaceProbe.lowerBound else {
            throw TestFailure("键盘没有先从 responder chain/UIApplication 识别宿主，再退回 LSApplicationWorkspace")
        }
        guard source.contains("keyboard host probe roots="),
              source.contains("keyboard UIApplication.shared selectors="),
              source.contains("keyboard.textDocumentProxy"),
              source.contains("class_copyIvarList"),
              source.contains("objectIvarValues(from:"),
              source.contains("primitiveHostIvarValues(from:"),
              source.contains("keyboard host ivar candidate rejected"),
              source.contains("keyboard host primitive ivar"),
              source.contains("knownHostBundleId(in:"),
              source.contains("remoteContentParent"),
              source.contains("hostingHandle") else {
            throw TestFailure("键盘宿主识别缺少运行时深度诊断日志")
        }
    }

    private static func hostBundleIdPlaceholdersAreRejected() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let keyboardSource = try String(
            contentsOf: projectRoot.appendingPathComponent("KeyboardExtension/KeyboardViewController.swift"),
            encoding: .utf8
        )
        let sharedSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Shared/ShuoshuoSharedStore.swift"),
            encoding: .utf8
        )
        let returnerSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Shared/HostAppReturner.swift"),
            encoding: .utf8
        )

        guard keyboardSource.contains("normalized == \"<null>\""),
              keyboardSource.contains("normalized.contains(\"viewservice\")"),
              sharedSource.contains("normalized != \"<null>\""),
              sharedSource.contains("normalized.contains(\"viewservice\")"),
              returnerSource.contains("normalized != \"<null>\""),
              returnerSource.contains("normalized.contains(\"viewservice\")") else {
            throw TestFailure("宿主 bundleId 占位值 <null> 没有在键盘、共享存储和回跳器三层过滤")
        }
    }

    private static func returnToHostUsesSystemNavigationFallback() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Views/ContentView.swift"),
            encoding: .utf8
        )
        let returnerSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Shared/HostAppReturner.swift"),
            encoding: .utf8
        )

        guard viewSource.contains("performSystemNavigationBackAction()"),
              viewSource.contains("return strategy=systemNavigationBackAction"),
              returnerSource.contains("sendResponseForDestination:"),
              returnerSource.contains("_systemNavigationAction"),
              returnerSource.contains("_destinations") else {
            throw TestFailure("返回宿主缺少不依赖 bundleId 的系统 previous-app 导航兜底")
        }
    }

    private static func autoStartRequestWindowCoversManualRecovery() throws {
        guard AutoStartRequestPolicy.isFresh(requestedAt: 100, now: 219),
              !AutoStartRequestPolicy.isFresh(requestedAt: 100, now: 221) else {
            throw TestFailure("autoStart 手动补救窗口应覆盖约 2 分钟，但不能长期保留")
        }
    }

    private static func autoStartRecordingIsDeferredUntilKeyboardReturns() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Views/ContentView.swift"),
            encoding: .utf8
        )
        let keyboardSource = try String(
            contentsOf: projectRoot.appendingPathComponent("KeyboardExtension/KeyboardViewController.swift"),
            encoding: .utf8
        )

        guard appSource.contains("markKeyboardDeferredRecordingRequested()"),
              appSource.contains("standby autoStart deferred to keyboard"),
              keyboardSource.contains("startDeferredRecordingIfNeeded()"),
              keyboardSource.contains("consumeKeyboardDeferredRecordingRequested()") else {
            throw TestFailure("autoStart 没有改为回到键盘后再开始录音")
        }
        guard !appSource.contains("standby autoStart triggered") else {
            throw TestFailure("主 App 仍在待机完成后直接开始录音")
        }
    }

    private static func autoStartStandbyInitializesRecordingRequestTracker() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Views/ContentView.swift"),
            encoding: .utf8
        )

        guard let autoStartPath = source.range(of: "private func prepareStandbyAndStartRecordingThenReturn()"),
              let trackerInit = source.range(of: "recordingRequestTracker.beginSession", range: autoStartPath.lowerBound..<source.endIndex),
              let standbyPolling = source.range(of: "startStandbyPolling()", range: autoStartPath.lowerBound..<source.endIndex),
              trackerInit.lowerBound < standbyPolling.lowerBound else {
            throw TestFailure("autoStart 待机路径没有在轮询前初始化 RecordingRequestTracker，旧录音命令会被重放")
        }
    }

    private static func manualPendingAutoStartDoesNotReturnToHost() throws {
        guard AutoStartLaunchPolicy.shouldReturnToHost(.deepLink),
              !AutoStartLaunchPolicy.shouldReturnToHost(.pendingFlag) else {
            throw TestFailure("手动打开说说补救 autoStart 时不应自动最小化回桌面")
        }
    }

    private static func appAutoStartDoesNotReplayFreshRecordingRequest() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = projectRoot.appendingPathComponent("Sources/Views/ContentView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        guard !source.contains("isFreshRecordingRequest") else {
            throw TestFailure("autoStart 仍可能因新鲜 recordingRequest 被重复触发")
        }
    }

    private static func idleStatusDoesNotDirectStartWithStaleStandbyHeartbeat() throws {
        let now = Date(timeIntervalSince1970: 200)
        let idle = ShuoshuoSharedStatus(
            phase: .idle,
            message: "语音待机已关闭。",
            updatedAt: Date(timeIntervalSince1970: 199)
        )
        let standby = ShuoshuoSharedStatus(
            phase: .standby,
            message: "语音待机中。",
            updatedAt: Date(timeIntervalSince1970: 199)
        )

        guard !StandbyReadinessPolicy.canDirectStartRecording(
            status: idle,
            standbyHeartbeatAt: 198,
            now: now
        ) else {
            throw TestFailure("idle 状态仍被新鲜 standby heartbeat 误判为可直接录音")
        }
        guard StandbyReadinessPolicy.canDirectStartRecording(
            status: standby,
            standbyHeartbeatAt: 198,
            now: now
        ) else {
            throw TestFailure("standby + 新鲜 heartbeat 没有被识别为可直接录音")
        }
    }

    private static func stoppedPreparedEngineRebuildsAudioGraph() throws {
        guard AudioStandbyRecoveryPolicy.action(isPrepared: false, isEngineRunning: false) == .prepareNew,
              AudioStandbyRecoveryPolicy.action(isPrepared: true, isEngineRunning: true) == .reuse,
              AudioStandbyRecoveryPolicy.action(isPrepared: true, isEngineRunning: false) == .rebuild else {
            throw TestFailure("停止的已准备音频引擎没有触发完整音频图重建")
        }
    }

    private static func keyboardUsesExpandedVoiceToSendSpacing() throws {
        guard KeyboardLayoutMetrics.voiceToSendSpacing == 32,
              KeyboardLayoutMetrics.actionSurfaceHeight == 192,
              KeyboardLayoutMetrics.keyboardHeight == 252 else {
            throw TestFailure("录音/发送间距或键盘高度没有使用批准的布局规格")
        }
    }

    private static func keyboardClearsSystemInputAssistantGroups() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = projectRoot.appendingPathComponent("KeyboardExtension/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        guard source.contains("inputAssistantItem.leadingBarButtonGroups = []"),
              source.contains("inputAssistantItem.trailingBarButtonGroups = []") else {
            throw TestFailure("键盘没有通过公开接口清空系统输入快捷栏")
        }
    }

    private static func hostAppReturnerRejectsEmptyAndSystemBundleIds() throws {
        // 空字符串：安全校验必须直接拒绝
        guard !HostAppReturner.bringToFront(bundleId: "") else {
            throw TestFailure("bringToFront 没有拒绝空 bundleId")
        }
        // 系统进程前缀：必须直接拒绝
        guard !HostAppReturner.bringToFront(bundleId: "com.apple.springboard") else {
            throw TestFailure("bringToFront 没有拒绝 com.apple.* 系统进程")
        }
        guard !HostAppReturner.bringToFront(bundleId: "com.apple.uikit") else {
            throw TestFailure("bringToFront 没有拒绝 com.apple.* 系统进程")
        }
        // 私用框架在 macOS swiftc 编译环境里通常拿不到；正常返回 false，不崩溃即可
        let result = HostAppReturner.bringToFront(bundleId: "com.example.something")
        if result {
            // 私用 API 在该环境意外可用，但调用结果需可被接受
            return
        }
    }

    private static func hostAppReturnerForegroundListNeverContainsSelfBundleId() throws {
        // 沙箱/macOS 编译环境下 LSApplicationWorkspace 可能不可用，返回空数组是合法结果
        // 但绝不能把 self bundleId 错误地包含进列表
        let foreground = HostAppReturner.currentForegroundHostBundleIds()
        if let selfBundle = Bundle.main.bundleIdentifier {
            guard !foreground.contains(selfBundle) else {
                throw TestFailure("前台 app 列表错误地包含 self bundleId")
            }
        }
        // 系统进程前缀不能出现在结果里
        for bundleId in foreground where bundleId.hasPrefix("com.apple.") {
            throw TestFailure("前台 app 列表错误地包含系统进程 \(bundleId)")
        }
    }

    private static func hostAppReturnerCanResolveBundleIdFromPID() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let returnerSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Shared/HostAppReturner.swift"),
            encoding: .utf8
        )
        let viewSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Views/ContentView.swift"),
            encoding: .utf8
        )
        let keyboardSource = try String(
            contentsOf: projectRoot.appendingPathComponent("KeyboardExtension/KeyboardViewController.swift"),
            encoding: .utf8
        )

        guard returnerSource.contains("bundleIdentifier(forProcessId"),
              returnerSource.contains("proc_pidpath"),
              returnerSource.contains("processIdentifier(from:"),
              viewSource.contains("loadFreshHostProcessId"),
              viewSource.contains("appendReturnDiagnostics"),
              viewSource.contains("return strategy=pidHost-LSWorkspace"),
              keyboardSource.contains("recordHostProcessId"),
              keyboardSource.contains("beginHostAppLaunchAttempt"),
              keyboardSource.contains("detectedHostPID") else {
            throw TestFailure("返回宿主缺少 hostPID 记录和 PID -> bundleId 反查路径")
        }
    }

    private static func keyboardResolvesDetectedHostPIDBeforeSavingSession() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let keyboardSource = try String(
            contentsOf: projectRoot.appendingPathComponent("KeyboardExtension/KeyboardViewController.swift"),
            encoding: .utf8
        )

        guard let pidResolution = keyboardSource.range(of: "HostAppReturner.bundleIdentifier(forProcessId:"),
              let sessionCreation = keyboardSource.range(of: "let session = VoiceSession("),
              pidResolution.lowerBound < sessionCreation.lowerBound,
              keyboardSource.contains("keyboard resolved host PID") else {
            throw TestFailure("键盘拿到宿主 PID 后没有在保存会话前解析 bundleId")
        }
    }

    private static func hostAppReturnerCanResolveProcessNameFromPID() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let returnerSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Shared/HostAppReturner.swift"),
            encoding: .utf8
        )
        let voiceSessionSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Shared/VoiceSession.swift"),
            encoding: .utf8
        )
        let contentSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Views/ContentView.swift"),
            encoding: .utf8
        )

        guard returnerSource.contains("proc_name"),
              returnerSource.contains("processName(forProcessId"),
              voiceSessionSource.contains("hostKey(forProcessName"),
              contentSource.contains("pidProcessName") else {
            throw TestFailure("返回宿主缺少 PID -> processName -> hostKey 兜底路径")
        }
    }

    private static func keyboardResolvesHostBundleIdFromAuditToken() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let keyboardSource = try String(
            contentsOf: projectRoot.appendingPathComponent("KeyboardExtension/KeyboardViewController.swift"),
            encoding: .utf8
        )

        guard keyboardSource.contains("hostBundleIdFromAuditToken"),
              keyboardSource.contains("auditTokenIvarValues"),
              keyboardSource.contains("SecTaskCreateWithAuditToken"),
              keyboardSource.contains("SecTaskCopySigningIdentifier"),
              keyboardSource.contains("SecTaskCopyValueForEntitlement"),
              keyboardSource.contains("keyboard auditToken appId") else {
            throw TestFailure("键盘缺少通过 _hostAuditToken 解析宿主 signing identifier 的路径")
        }

        guard let runtimeResolution = keyboardSource.range(of: "if let bundleId = hostBundleIdFromKeyboardRuntime(excluding: excludedBundleIds)"),
              let workspaceFallback = keyboardSource.range(of: "guard let workspace = lsApplicationWorkspace() else { return nil }") else {
            throw TestFailure("键盘运行时宿主解析路径没有放在 LSApplicationWorkspace 兜底之前")
        }
        guard runtimeResolution.lowerBound < workspaceFallback.lowerBound else {
            throw TestFailure("键盘应先尝试运行时宿主解析，再进入 LSApplicationWorkspace 兜底")
        }

        guard let auditTokenResolution = keyboardSource.range(of: "if let bundleId = hostBundleIdFromAuditToken(in: roots"),
              let runtimeFailure = keyboardSource.range(of: "keyboard runtime host bundleId unavailable") else {
            throw TestFailure("键盘 audit token 解析路径没有接入运行时宿主解析")
        }
        guard auditTokenResolution.lowerBound < runtimeFailure.lowerBound else {
            throw TestFailure("键盘运行时宿主解析失败前应先尝试 audit token")
        }
    }

    private static func keyboardUsesHostBundleIDKVCProbe() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let keyboardSource = try String(
            contentsOf: projectRoot.appendingPathComponent("KeyboardExtension/KeyboardViewController.swift"),
            encoding: .utf8
        )

        guard keyboardSource.contains("kvcHostIdentifierValues"),
              keyboardSource.contains("\"_hostBundleID\""),
              keyboardSource.contains("\"__hostBundleIdentifier\""),
              keyboardSource.contains("keyboard host bundleId=\\(bundleId) source=\\(source).kvc") else {
            throw TestFailure("键盘缺少文档建议的 _hostBundleID KVC 强探测路径")
        }
    }

    private static func standbyAndReturnModesAreMergedInSettings() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/App/AppSettings.swift"),
            encoding: .utf8
        )
        let settingsViewSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Views/SettingsView.swift"),
            encoding: .utf8
        )
        let contentSource = try String(
            contentsOf: projectRoot.appendingPathComponent("Sources/Views/ContentView.swift"),
            encoding: .utf8
        )

        guard settingsSource.contains("visibleCases"),
              settingsSource.contains("return VoiceStandbyLaunchMode.backgroundStandby.rawValue"),
              settingsSource.contains("case .returnToHost:"),
              settingsSource.contains("return .backgroundStandby"),
              settingsViewSource.contains("VoiceStandbyLaunchMode.visibleCases") else {
            throw TestFailure("后台待机和返回宿主实验没有在设置层合并")
        }

        guard contentSource.contains("case .backgroundStandby, .returnToHost:"),
              contentSource.contains("return true"),
              contentSource.contains("return failed mode=standbyReturn keep foreground"),
              contentSource.contains("pip skipped mode=standbyReturn") else {
            throw TestFailure("合并后的免跳转待机没有统一尝试自动回宿主")
        }
    }

    private static func voiceSessionCarriesCandidateHostForReturnResolver() throws {
        let session = VoiceSession(
            sessionId: "session-1",
            createdAt: 100,
            triggerSource: "keyboard",
            candidateHost: "weixin",
            hostPID: 1234,
            locale: "zh-Hans",
            selectedText: nil
        )
        let encoded = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(VoiceSession.self, from: encoded)
        guard decoded.sessionId == "session-1",
              decoded.triggerSource == "keyboard",
              decoded.candidateHost == "weixin",
              decoded.hostPID == 1234,
              decoded.locale == "zh-Hans" else {
            throw TestFailure("VoiceSession 没有稳定携带 sessionId/candidateHost/hostPID/locale")
        }
    }

    private static func returnTargetResolverOnlyOpensWhitelistedCandidateHost() throws {
        let resolver = ReturnTargetResolver(
            knownTargets: [
                KnownAppTarget(hostKey: "weixin", scheme: "weixin://"),
                KnownAppTarget(hostKey: "qq", scheme: "mqq://")
            ]
        )
        let weixin = VoiceSession(sessionId: "1", createdAt: 100, triggerSource: "keyboard", candidateHost: "weixin", hostPID: nil, locale: nil, selectedText: nil)
        let unknown = VoiceSession(sessionId: "2", createdAt: 100, triggerSource: "keyboard", candidateHost: "notes", hostPID: nil, locale: nil, selectedText: nil)
        let empty = VoiceSession(sessionId: "3", createdAt: 100, triggerSource: "keyboard", candidateHost: nil, hostPID: nil, locale: nil, selectedText: nil)

        guard resolver.resolve(session: weixin)?.absoluteString == "weixin://" else {
            throw TestFailure("ReturnTargetResolver 没有命中白名单 host")
        }
        guard resolver.resolve(session: unknown) == nil,
              resolver.resolve(session: empty) == nil else {
            throw TestFailure("ReturnTargetResolver 对未知 host 仍尝试回跳")
        }
    }

    private static func urlSchemeReturnerDoesNotBlindlyOpenFallbackApps() throws {
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: sourceRoot.appendingPathComponent("Sources/App/URLSchemeReturner.swift"),
            encoding: .utf8
        )
        guard source.contains("ReturnTargetResolver"),
              source.contains("VoiceSession") else {
            throw TestFailure("URLSchemeReturner 没有按 session/candidateHost 做白名单回跳")
        }
        guard !source.contains("preferredReturnScheme"),
              !source.contains("fallbackSchemes") else {
            throw TestFailure("URLSchemeReturner 仍在无 session 命中时盲目打开 fallback app")
        }
    }

    private static func urlSchemeReturnerDoesNotBlockMainThreadWaitingForOpenURL() throws {
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: sourceRoot.appendingPathComponent("Sources/App/URLSchemeReturner.swift"),
            encoding: .utf8
        )

        guard source.contains("UIApplication.shared.open(url, options: [:])") else {
            throw TestFailure("URLSchemeReturner 没有用 UIApplication.open 发起回跳")
        }
        guard !source.contains("DispatchSemaphore"),
              !source.contains("semaphore.wait") else {
            throw TestFailure("URLSchemeReturner 仍在主线程同步等待 openURL 回调，会误判失败并回桌面")
        }
    }

    private static func autoStartDeepLinkDefersRecordingUntilKeyboardReturns() throws {
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: sourceRoot.appendingPathComponent("Sources/Views/ContentView.swift"),
            encoding: .utf8
        )
        guard source.contains("prepareStandbyAndStartRecordingThenReturn()"),
              source.contains("markKeyboardDeferredRecordingRequested()") else {
            throw TestFailure("autoStart deep link 没有先准备待机并把录音延迟到键盘返回后触发")
        }
        guard let deferred = source.range(of: "markKeyboardDeferredRecordingRequested()"),
              let returnAttempt = source.range(of: "returnToHostOrSuspend()"),
              deferred.lowerBound < returnAttempt.lowerBound else {
            throw TestFailure("autoStart 没有先写入键盘延迟录音标记再尝试回跳")
        }
    }

    private static func failedHostReturnDoesNotMinimizeAppToDesktop() throws {
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: sourceRoot.appendingPathComponent("Sources/Views/ContentView.swift"),
            encoding: .utf8
        )

        guard source.contains("return failed mode=standbyReturn keep foreground"),
              source.contains("case .backgroundStandby, .returnToHost:"),
              source.contains("case .floatingOverlay:"),
              source.contains("NSSelectorFromString(\"suspend\")") else {
            throw TestFailure("返回宿主失败和浮层方案没有被拆成两个独立分支")
        }
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
