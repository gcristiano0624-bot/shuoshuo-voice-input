import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    private var hostingController: UIHostingController<ShuoshuoKeyboardView>?
    private let keyboardModel = ShuoshuoKeyboardViewModel()
    private var didAutoInsertCurrentResult = false
    private var refreshTimer: Timer?
    /// 当前已通过 setMarkedText 显示给用户的流式文本。
    /// 用作节流：只有文本变化时才重新调用 setMarkedText，避免高频光标抖动。
    /// 同时作为状态标记：非 nil 表示用户正在看到 marked 流式文本，等 done 时需要 unmarkText 确认。
    private var displayedStreamingText: String?
    private var displayedStreamingTimestamp: TimeInterval = 0
    override var primaryLanguage: String? {
        get { nil }
        set { }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        setupKeyboard()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        keyboardModel.reload()
        startDeferredRecordingIfNeeded()
        autoInsertIfNeeded()
    }

    private func setupKeyboard() {
        let rootView = ShuoshuoKeyboardView(
            model: keyboardModel,
            onInsert: { [weak self] text in
                self?.textDocumentProxy.insertText(text)
            },
            onDelete: { [weak self] in
                self?.textDocumentProxy.deleteBackward()
            },
            onClear: { [weak self] in
                self?.clearCurrentInput()
            },
            onRequestRecording: { [weak self] in
                self?.openMainAppForRecording()
            },
            onSend: { [weak self] in
                self?.performTextCommand(.send)
            },
            onLineBreak: { [weak self] in
                self?.performTextCommand(.lineBreak)
            }
        )

        let host = UIHostingController(rootView: rootView)
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            view.heightAnchor.constraint(equalToConstant: KeyboardLayoutMetrics.keyboardHeight)
        ])
        host.didMove(toParent: self)
        hostingController = host
    }

    private func performTextCommand(_ command: KeyboardTextCommand) {
        switch command {
        case .insertText(let text):
            textDocumentProxy.insertText(text)
        case .markedText(let text, let selectedLocation):
            textDocumentProxy.setMarkedText(
                text,
                selectedRange: NSRange(location: selectedLocation, length: 0)
            )
            textDocumentProxy.unmarkText()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        keyboardModel.reload()
        startDeferredRecordingIfNeeded()
        autoInsertIfNeeded()
        startRefreshTimer()
        checkForPassiveObservation()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func openMainAppForRecording() {
        didAutoInsertCurrentResult = false
        displayedStreamingText = nil
        displayedStreamingTimestamp = 0
        keyboardModel.reload()

        if keyboardModel.status?.phase == .recording {
            ShuoshuoSharedStore.markRecordingStopRequested()
            keyboardModel.reload()
            return
        }

        if keyboardModel.status?.phase == .transcribing || keyboardModel.status?.phase == .polishing {
            keyboardModel.reload()
            return
        }

        // 已经在请求打开 App，但超过 8s 没响应，允许重试。
        if keyboardModel.status?.phase == .requested {
            let statusAge = Date().timeIntervalSince1970 - (keyboardModel.status?.updatedAt.timeIntervalSince1970 ?? 0)
            if statusAge < 8 {
                ShuoshuoSharedStore.appendDebugLog("keyboard skip: already in requested phase (age=\(String(format: "%.1f", statusAge))s)")
                keyboardModel.reload()
                return
            }
            ShuoshuoSharedStore.appendDebugLog("keyboard retry: requested phase stale (age=\(String(format: "%.1f", statusAge))s)")
        }

        if ShuoshuoSharedStore.canDirectStartRecording() {
            ShuoshuoSharedStore.appendDebugLog("keyboard direct start phase=\(keyboardModel.status?.phase.rawValue ?? "nil")")
            ShuoshuoSharedStore.clearKeyboardDeferredRecordingRequested()
            ShuoshuoSharedStore.markRecordingRequested()
            ShuoshuoSharedStore.updateStatus(.requested, message: "已请求开始录音，说完后再点一次麦克风结束。")
            keyboardModel.reload()
            return
        }

        guard ShuoshuoSharedStore.markStandbyRequested() else {
            ShuoshuoSharedStore.updateStatus(.error, message: "App Group 不可用，请检查键盘完全访问权限和 App Group 配置。")
            keyboardModel.reload()
            return
        }
        // 关键：写持久 autoStart 标志，主 App 任何方式被打开都会消费它恢复待机。
        // 不再依赖 deep link 参数 —— iOS 经常拦截键盘的 extensionContext.open()，
        // 但用户手动从主屏点 App 图标进入也能触发恢复待机闭环。
        ShuoshuoSharedStore.markAutoStartRecordingRequested()
        ShuoshuoSharedStore.clearKeyboardDeferredRecordingRequested()
        ShuoshuoSharedStore.appendDebugLog("keyboard open app phase=\(keyboardModel.status?.phase.rawValue ?? "nil") heartbeat=\(ShuoshuoSharedStore.standbyHeartbeatTimestamp()) autoStart=1")
        ShuoshuoSharedStore.updateStatus(.requested, message: "正在打开 说说 完成授权并开始录音。")

        let hostBundleId = HostAppReturner.currentForegroundHostBundleIds().first
        let candidateHost = hostBundleId.flatMap(ReturnTargetResolver.hostKey(forBundleId:))
        let session = VoiceSession(
            sessionId: UUID().uuidString,
            createdAt: Date().timeIntervalSince1970,
            triggerSource: "keyboard",
            candidateHost: candidateHost,
            locale: textDocumentProxy.documentInputMode?.primaryLanguage,
            selectedText: nil
        )
        ShuoshuoSharedStore.saveVoiceSession(session)

        // 在拉起主 App 之前，先把当前前台宿主 app 的 bundleId 记下，
        // 主 App 待机就绪后优先用 LSApplicationWorkspace 私用 API 把它拉回前台。
        if let hostBundleId {
            ShuoshuoSharedStore.recordHostBundleId(hostBundleId)
            ShuoshuoSharedStore.appendDebugLog("keyboard captured host bundleId=\(hostBundleId) candidateHost=\(candidateHost ?? "nil") sessionId=\(session.sessionId)")
        } else {
            ShuoshuoSharedStore.clearHostBundleId()
            ShuoshuoSharedStore.appendDebugLog("keyboard captured host bundleId=<none> sessionId=\(session.sessionId)")
        }

        // autoStart=1 告诉主 App：起完待机后返回，真正录音等键盘重新出现在输入框后开始。
        guard let url = URL(string: "shuoshuo://record?autoStart=1&sessionId=\(session.sessionId)") else { return }
        ShuoshuoSharedStore.appendDebugLog("keyboard request host app launch build=\(Self.bundleVersion) url=\(url.absoluteString)")

        // 先启动观察，再请求跳转。键盘扩展里的 open 回调不可靠，不能把兜底挂在回调之后。
        waitForAppActivation(checkCount: 0, maxChecks: 8, interval: 0.6)
        openContainingApp(url)
    }

    private func startDeferredRecordingIfNeeded() {
        guard ShuoshuoSharedStore.canDirectStartRecording(),
              ShuoshuoSharedStore.consumeKeyboardDeferredRecordingRequested() else {
            return
        }
        ShuoshuoSharedStore.appendDebugLog("keyboard deferred autoStart after return")
        ShuoshuoSharedStore.markRecordingRequested()
        ShuoshuoSharedStore.updateStatus(.requested, message: "已回到输入框，正在开始录音。")
        keyboardModel.reload()
    }

    /// 轮询等待 App 激活：检查 standby heartbeat 是否已刷新。
    /// 如果 App 激活了，键盘 UI 会自动通过 reload() 看到新状态。
    /// 如果一直没激活，最终提示用户手动打开。
    private func waitForAppActivation(checkCount: Int, maxChecks: Int, interval: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { [weak self] in
            guard let self else { return }
            self.keyboardModel.reload()
            if ShuoshuoSharedStore.hasFreshAppActivity() {
                // App 已激活：可能是待机，也可能已直接进入录音。
                return
            }
            let nextCount = checkCount + 1
            if nextCount >= maxChecks {
                ShuoshuoSharedStore.updateStatus(.requested, message: "说说 正在启动，请稍候或手动打开 说说。")
                self.keyboardModel.reload()
                return
            }
            self.waitForAppActivation(checkCount: nextCount, maxChecks: maxChecks, interval: interval)
        }
    }

    private func clearCurrentInput() {
        var remainingDeletes = 500
        while remainingDeletes > 0,
              let before = textDocumentProxy.documentContextBeforeInput,
              !before.isEmpty {
            textDocumentProxy.deleteBackward()
            remainingDeletes -= 1
        }
    }

    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.keyboardModel.reload()
            self?.autoInsertIfNeeded()
        }
    }

    private func openContainingApp(_ url: URL) {
        let didUseResponder = openViaResponderChain(url)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard !ShuoshuoSharedStore.hasFreshAppActivity(maxAge: 2) else { return }
            let didUseApplication = self?.openViaApplicationRuntime(url) ?? false
            ShuoshuoSharedStore.appendDebugLog("keyboard launch attempts responder=\(didUseResponder) application=\(didUseApplication)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard !ShuoshuoSharedStore.hasFreshAppActivity(maxAge: 2) else { return }
            self?.extensionContext?.open(url) { success in
                ShuoshuoSharedStore.appendDebugLog("keyboard extensionContext.open completed success=\(success)")
            }
        }
    }

    private func openViaResponderChain(_ url: URL) -> Bool {
        let selector = NSSelectorFromString("openURL:")
        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector) {
                ShuoshuoSharedStore.appendDebugLog("keyboard openURL responder=\(type(of: current))")
                current.perform(selector, with: url)
                return true
            }
            responder = current.next
        }
        ShuoshuoSharedStore.appendDebugLog("keyboard openURL responder not found; fallback extensionContext")
        return false
    }

    private func openViaApplicationRuntime(_ url: URL) -> Bool {
        guard let applicationClass = NSClassFromString("UIApplication") as? NSObject.Type else {
            ShuoshuoSharedStore.appendDebugLog("keyboard UIApplication class unavailable")
            return false
        }
        let sharedSelector = NSSelectorFromString("sharedApplication")
        guard applicationClass.responds(to: sharedSelector),
              let unmanagedApplication = applicationClass.perform(sharedSelector),
              let application = unmanagedApplication.takeUnretainedValue() as? NSObject else {
            ShuoshuoSharedStore.appendDebugLog("keyboard sharedApplication unavailable")
            return false
        }
        let modernOpenSelector = NSSelectorFromString("openURL:options:completionHandler:")
        if application.responds(to: modernOpenSelector),
           let implementation = application.method(for: modernOpenSelector) {
            typealias ModernOpenURL = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
            let open = unsafeBitCast(implementation, to: ModernOpenURL.self)
            ShuoshuoSharedStore.appendDebugLog("keyboard UIApplication.openURL options runtime")
            open(application, modernOpenSelector, url as NSURL, [:] as NSDictionary, nil)
            return true
        }

        let openSelector = NSSelectorFromString("openURL:")
        guard application.responds(to: openSelector),
              let implementation = application.method(for: openSelector) else {
            ShuoshuoSharedStore.appendDebugLog("keyboard UIApplication.openURL unavailable")
            return false
        }
        typealias LegacyOpenURL = @convention(c) (AnyObject, Selector, NSURL) -> Bool
        let open = unsafeBitCast(implementation, to: LegacyOpenURL.self)
        ShuoshuoSharedStore.appendDebugLog("keyboard UIApplication.openURL runtime")
        let accepted = open(application, openSelector, url as NSURL)
        ShuoshuoSharedStore.appendDebugLog("keyboard UIApplication.openURL accepted=\(accepted)")
        return true
    }

    private static var bundleVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version)(\(build))"
    }

    private func autoInsertIfNeeded() {
        // 流式阶段：边收边显示为 marked text，让用户立即看到模型在写。
        // marked text 在用户看来是"占位文本"，最终 unmarkText 时会被替换成真正的插入文本。
        if let result = ShuoshuoSharedStore.loadResult(),
           result.isStreaming,
           !result.polishedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           // 只在还没自动插入过最终结果时显示流式预览。
           !didAutoInsertCurrentResult,
           // 同一文本不重复调 setMarkedText，避免光标抖动；同一时间戳也不重复。
           displayedStreamingText != result.polishedText {
            let resultTimestamp = result.updatedAt.timeIntervalSince1970
            if resultTimestamp > displayedStreamingTimestamp {
                textDocumentProxy.setMarkedText(result.polishedText, selectedRange: NSRange(location: result.polishedText.count, length: 0))
                displayedStreamingText = result.polishedText
                displayedStreamingTimestamp = resultTimestamp
            }
            return
        }

        guard !didAutoInsertCurrentResult,
              ShuoshuoSharedStore.shouldAutoInsertLatestResult(),
              let result = ShuoshuoSharedStore.loadResult(),
              !result.isStreaming,
              !result.polishedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        // 如果之前已经把流式 partial 通过 setMarkedText 显示出来，
        // 走 setMarkedText("") + unmarkText 的 marked 路径替换：避免出现"marked 文本 + 又 insertText 一次"的双倍插入。
        if displayedStreamingText != nil {
            textDocumentProxy.setMarkedText(result.polishedText, selectedRange: NSRange(location: result.polishedText.count, length: 0))
            textDocumentProxy.unmarkText()
        } else {
            textDocumentProxy.insertText(result.polishedText)
        }
        displayedStreamingText = nil
        displayedStreamingTimestamp = 0

        ShuoshuoSharedStore.recordInsertedText(result.polishedText)
        ShuoshuoSharedStore.markLatestResultInserted()
        if ShuoshuoSharedStore.hasFreshStandbyHeartbeat() {
            ShuoshuoSharedStore.updateStatus(.standby, message: "已插入整理结果，语音待机中。")
        } else {
            ShuoshuoSharedStore.updateStatus(.done, message: "已自动插入整理结果。")
        }
        didAutoInsertCurrentResult = true
        keyboardModel.reload()
    }

    /// 被动观察：键盘重新激活时，比对之前插入的文本和宿主 App 当前文本。
    /// 如果用户在切走期间改了几个字，提取改动片段入"待确认词对"队列。
    /// 只做一次：比对后立即清除记录，避免重复触发。
    private func checkForPassiveObservation() {
        guard let inserted = ShuoshuoSharedStore.loadLastInsertedText() else { return }
        ShuoshuoSharedStore.clearLastInsertedText()

        guard let before = textDocumentProxy.documentContextBeforeInput,
              !before.isEmpty else { return }

        // 取 inserted 末尾 n 个字符在 before 里搜索，定位我们插入的文本。
        let minLen = min(8, inserted.count)
        let suffix = String(inserted.suffix(minLen))
        guard let range = before.range(of: suffix, options: .backwards) else { return }

        // 往前补齐完整段落。
        var start = range.lowerBound
        let prefixLen = inserted.count - minLen
        if prefixLen > 0 {
            let beforeStart = before.index(start, offsetBy: -prefixLen, limitedBy: before.startIndex) ?? before.startIndex
            let candidate = String(before[beforeStart..<start])
            let insertedPrefix = String(inserted.prefix(prefixLen))
            if candidate.hasSuffix(insertedPrefix) { start = beforeStart }
        }

        let currentSegment = String(before[start...])
        guard currentSegment != inserted else { return }

        // 找 first/last diff 边界，提取改动片段。
        let a = Array(inserted), b = Array(currentSegment)
        let limit = min(a.count, b.count)
        var first = 0
        while first < limit, a[first] == b[first] { first += 1 }
        guard first < limit else { return }

        var lastA = a.count - 1, lastB = b.count - 1
        while lastA > first, lastB > first, a[lastA] == b[lastB] { lastA -= 1; lastB -= 1 }

        let orig = String(a[first...lastA])
        let corr = String(b[first...lastB])
        let context = String(before.suffix(40))
        PersonalDictionary.addPending(original: orig, corrected: corr, context: context)
    }
}
