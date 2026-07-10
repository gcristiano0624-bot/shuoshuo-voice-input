import SwiftUI
import UIKit
import ObjectiveC

final class KeyboardViewController: UIInputViewController {
    private var hostingController: UIHostingController<ShuoshuoKeyboardView>?
    private let keyboardModel = ShuoshuoKeyboardViewModel()
    private var didAutoInsertCurrentResult = false
    private var refreshTimer: Timer?
    private var didLogHostDetectionDiagnostics = false
    private var detectedHostPID: Int32?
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

        // 已经在请求打开 App，但超过 2s 没响应，允许重试。
        if keyboardModel.status?.phase == .requested {
            let statusAge = Date().timeIntervalSince1970 - (keyboardModel.status?.updatedAt.timeIntervalSince1970 ?? 0)
            if statusAge < 2 {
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

        // 在打开主 App 之前，通过 LSApplicationWorkspace 获取当前前台宿主的 bundleId
        // 主 App 待机就绪后需要用这个 bundleId 返回到宿主
        ShuoshuoSharedStore.beginHostAppLaunchAttempt()
        detectedHostPID = nil
        var detectedHostKey: String?
        if let hostBundleId = currentForegroundHostBundleId() {
            ShuoshuoSharedStore.recordHostBundleId(hostBundleId)
            detectedHostKey = ReturnTargetResolver.hostKey(forBundleId: hostBundleId)
            ShuoshuoSharedStore.appendDebugLog("keyboard recorded host bundleId=\(hostBundleId) hostKey=\(detectedHostKey ?? "nil")")
        } else if let hostPID = detectedHostPID,
                  let hostBundleId = HostAppReturner.bundleIdentifier(forProcessId: hostPID) {
            ShuoshuoSharedStore.recordHostBundleId(hostBundleId)
            detectedHostKey = ReturnTargetResolver.hostKey(forBundleId: hostBundleId)
            ShuoshuoSharedStore.appendDebugLog("keyboard resolved host PID=\(hostPID) bundleId=\(hostBundleId) hostKey=\(detectedHostKey ?? "nil")")
        } else if let hostPID = detectedHostPID,
                  let processName = HostAppReturner.processName(forProcessId: hostPID) {
            detectedHostKey = ReturnTargetResolver.hostKey(forProcessName: processName)
            ShuoshuoSharedStore.appendDebugLog("keyboard resolved host PID=\(hostPID) processName=\(processName) hostKey=\(detectedHostKey ?? "nil")")
        } else {
            ShuoshuoSharedStore.appendDebugLog("keyboard could not detect host bundleId")
        }
        if let detectedHostPID {
            ShuoshuoSharedStore.recordHostProcessId(detectedHostPID)
        }

        let session = VoiceSession(
            sessionId: UUID().uuidString,
            createdAt: Date().timeIntervalSince1970,
            triggerSource: "keyboard",
            candidateHost: detectedHostKey,
            hostPID: detectedHostPID,
            locale: textDocumentProxy.documentInputMode?.primaryLanguage,
            selectedText: nil
        )
        ShuoshuoSharedStore.saveVoiceSession(session)
        ShuoshuoSharedStore.appendDebugLog("keyboard saved session sessionId=\(session.sessionId)")

        // autoStart=1 告诉主 App：拉起后立即开启待机+启动录音+灵动岛，短暂延迟后回跳宿主
        guard let url = URL(string: "shuoshuo://record?autoStart=1&sessionId=\(session.sessionId)") else { return }
        ShuoshuoSharedStore.appendDebugLog("keyboard request host app launch build=\(Self.bundleVersion) url=\(url.absoluteString)")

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
        ShuoshuoSharedStore.appendDebugLog("keyboard openContainingApp url=\(url.absoluteString)")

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
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard !ShuoshuoSharedStore.hasFreshAppActivity(maxAge: 2) else { return }
            let success = self?.openViaLSApplicationWorkspace(bundleId: "com.hugoguan.shuoshuo") ?? false
            ShuoshuoSharedStore.appendDebugLog("keyboard LSApplicationWorkspace fallback returned=\(success)")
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

    private func openViaLSApplicationWorkspace(bundleId: String) -> Bool {
        guard let workspace = lsApplicationWorkspace() else { return false }

        if workspace.responds(to: NSSelectorFromString("openApplicationWithBundleID:")) {
            let selector = NSSelectorFromString("openApplicationWithBundleID:")
            let implementation = workspace.method(for: selector)
            typealias OpenFunc = @convention(c) (AnyObject, Selector, NSString) -> Bool
            let openFunc = unsafeBitCast(implementation, to: OpenFunc.self)
            let result = openFunc(workspace, selector, bundleId as NSString)
            ShuoshuoSharedStore.appendDebugLog("keyboard LSApplicationWorkspace openApplicationWithBundleID=\(bundleId) returned=\(result)")
            return result
        } else {
            ShuoshuoSharedStore.appendDebugLog("keyboard LSApplicationWorkspace openApplicationWithBundleID unavailable")
            return false
        }
    }

    private func currentForegroundHostBundleId() -> String? {
        let excludedBundleIds = Set([
            Bundle.main.bundleIdentifier ?? "",
            "com.hugoguan.shuoshuo",
            "com.hugoguan.shuoshuo.keyboard",
            "com.apple.springboard",
            "com.apple.splashboard",
            "com.apple.uikit"
        ])

        if let bundleId = hostBundleIdFromKeyboardRuntime(excluding: excludedBundleIds) {
            ShuoshuoSharedStore.appendDebugLog("keyboard runtime host bundleId=\(bundleId)")
            return bundleId
        }

        guard let workspace = lsApplicationWorkspace() else { return nil }

        if let bundleId = getFrontmostApplicationBundleId(workspace: workspace) {
            if isAcceptableHostBundleId(bundleId, excluding: excludedBundleIds) {
                ShuoshuoSharedStore.appendDebugLog("keyboard frontmostApplication bundleId=\(bundleId)")
                return bundleId
            }
        }

        if let bundleId = getActiveApplicationBundleId(workspace: workspace) {
            if isAcceptableHostBundleId(bundleId, excluding: excludedBundleIds) {
                ShuoshuoSharedStore.appendDebugLog("keyboard activeApplication bundleId=\(bundleId)")
                return bundleId
            }
        }

        let selector = NSSelectorFromString("runningApplications")
        guard workspace.responds(to: selector),
              let apps = workspace.perform(selector)?.takeUnretainedValue() as? [NSObject] else {
            ShuoshuoSharedStore.appendDebugLog("keyboard runningApplications selector failed responds=\(workspace.responds(to: selector))")
            return nil
        }

        ShuoshuoSharedStore.appendDebugLog("keyboard runningApplications count=\(apps.count)")

        for (index, app) in apps.enumerated() {
            if let bundleId = app.safeBundleIdentifier(), !bundleId.isEmpty {
                if !isAcceptableHostBundleId(bundleId, excluding: excludedBundleIds) { continue }
                ShuoshuoSharedStore.appendDebugLog("keyboard app[\(index)] bundleId=\(bundleId)")
                return bundleId
            }
        }

        ShuoshuoSharedStore.appendDebugLog("keyboard no host candidates found")
        return nil
    }

    private func hostBundleIdFromKeyboardRuntime(excluding excludedBundleIds: Set<String>) -> String? {
        let roots = hostDetectionRootObjects()
        logHostDetectionDiagnosticsIfNeeded(roots: roots)

        var visited = Set<ObjectIdentifier>()
        for root in roots {
            if let bundleId = extractHostBundleId(
                from: root.object,
                source: root.source,
                excluding: excludedBundleIds,
                visited: &visited
            ) {
                return bundleId
            }
        }

        if let bundleId = hostBundleIdFromAuditToken(in: roots, excluding: excludedBundleIds) {
            ShuoshuoSharedStore.appendDebugLog("keyboard auditToken host bundleId=\(bundleId)")
            return bundleId
        }

        if let application = sharedApplicationObject(),
           let bundleId = extractHostBundleId(
            from: application,
            source: "UIApplication.sharedApplication",
            excluding: excludedBundleIds,
            visited: &visited
           ) {
            return bundleId
        }

        ShuoshuoSharedStore.appendDebugLog("keyboard runtime host bundleId unavailable")
        return nil
    }

    private func hostBundleIdFromAuditToken(
        in roots: [(source: String, object: NSObject)],
        excluding excludedBundleIds: Set<String>
    ) -> String? {
        var visited = Set<ObjectIdentifier>()
        for root in roots {
            if let bundleId = extractHostBundleIdFromAuditToken(
                from: root.object,
                source: root.source,
                excluding: excludedBundleIds,
                visited: &visited
            ) {
                return bundleId
            }
        }
        return nil
    }

    private func extractHostBundleIdFromAuditToken(
        from object: NSObject,
        source: String,
        excluding excludedBundleIds: Set<String>,
        depth: Int = 0,
        visited: inout Set<ObjectIdentifier>
    ) -> String? {
        let identifier = ObjectIdentifier(object)
        guard !visited.contains(identifier), depth <= 3 else { return nil }
        visited.insert(identifier)

        for (name, token) in auditTokenIvarValues(from: object).prefix(4) {
            let tokenSource = "\(source).ivar:\(name)"
            guard let signingIdentifier = applicationIdentifier(fromAuditToken: token) else {
                ShuoshuoSharedStore.appendDebugLog("keyboard auditToken appId unavailable source=\(tokenSource)")
                continue
            }
            ShuoshuoSharedStore.appendDebugLog("keyboard auditToken appId=\(signingIdentifier) source=\(tokenSource)")
            if isAcceptableHostBundleId(signingIdentifier, excluding: excludedBundleIds) {
                return signingIdentifier
            }
        }

        let nestedSelectorNames = [
            "hostApplication",
            "_hostApplication",
            "clientApplicationInfo",
            "_clientApplicationInfo",
            "applicationInfo",
            "_applicationInfo",
            "context",
            "_context",
            "extensionContext",
            "_extensionContext",
            "inputItems",
            "_inputItems",
            "serviceConnection",
            "_serviceConnection",
            "session",
            "_session",
            "configuration",
            "_configuration"
        ]
        for selectorName in nestedSelectorNames {
            guard let value = objectValue(from: object, selectorName: selectorName) else { continue }
            for nested in nestedObjects(from: value).prefix(6) {
                if let bundleId = extractHostBundleIdFromAuditToken(
                    from: nested,
                    source: "\(source).\(selectorName)",
                    excluding: excludedBundleIds,
                    depth: depth + 1,
                    visited: &visited
                ) {
                    return bundleId
                }
            }
        }

        for (name, nested) in objectIvarChildren(from: object).prefix(8) {
            if let bundleId = extractHostBundleIdFromAuditToken(
                from: nested,
                source: "\(source).ivar:\(name)",
                excluding: excludedBundleIds,
                depth: depth + 1,
                visited: &visited
            ) {
                return bundleId
            }
        }

        return nil
    }

    private func hostDetectionRootObjects() -> [(source: String, object: NSObject)] {
        var roots: [(String, NSObject)] = []
        var seen = Set<ObjectIdentifier>()

        func append(_ source: String, _ object: NSObject?) {
            guard let object else { return }
            let identifier = ObjectIdentifier(object)
            guard !seen.contains(identifier) else { return }
            seen.insert(identifier)
            roots.append((source, object))
        }

        append("keyboard.self", self)
        append("keyboard.view", view)
        append("keyboard.inputView", inputView)
        append("keyboard.view.window", view.window)
        append("keyboard.inputView.window", inputView?.window)
        append("keyboard.extensionContext", extensionContext)
        append("keyboard.textDocumentProxy", textDocumentProxy as? NSObject)

        var responder: UIResponder? = self
        var index = 0
        while let current = responder {
            append("responder[\(index)] \(type(of: current))", current)
            responder = current.next
            index += 1
        }
        return roots
    }

    private func sharedApplicationObject() -> NSObject? {
        guard let applicationClass = NSClassFromString("UIApplication") as? NSObject.Type else { return nil }
        let selector = NSSelectorFromString("sharedApplication")
        guard applicationClass.responds(to: selector),
              let unmanagedApplication = applicationClass.perform(selector),
              let application = unmanagedApplication.takeUnretainedValue() as? NSObject else {
            return nil
        }
        return application
    }

    private func extractHostBundleId(
        from object: NSObject,
        source: String,
        excluding excludedBundleIds: Set<String>,
        depth: Int = 0,
        visited: inout Set<ObjectIdentifier>
    ) -> String? {
        let identifier = ObjectIdentifier(object)
        guard !visited.contains(identifier), depth <= 3 else { return nil }
        visited.insert(identifier)

        let directSelectorNames = [
            "bundleIdentifier",
            "_bundleIdentifier",
            "applicationIdentifier",
            "_applicationIdentifier",
            "applicationBundleIdentifier",
            "_applicationBundleIdentifier",
            "containingBundleIdentifier",
            "_containingBundleIdentifier",
            "bundleID",
            "_bundleID",
            "hostBundleID",
            "_hostBundleID",
            "__hostBundleID",
            "hostBundleIdentifier",
            "_hostBundleIdentifier",
            "__hostBundleIdentifier",
            "hostApplicationBundleIdentifier",
            "_hostApplicationBundleIdentifier",
            "applicationBundleID",
            "_applicationBundleID",
            "bundleIDString",
            "_bundleIDString"
        ]

        for (key, value) in kvcHostIdentifierValues(from: object, candidateKeys: directSelectorNames) {
            if let bundleId = normalizedBundleIdentifier(from: value as AnyObject),
               isAcceptableHostBundleId(bundleId, excluding: excludedBundleIds) {
                ShuoshuoSharedStore.appendDebugLog("keyboard host bundleId=\(bundleId) source=\(source).kvc:\(key)")
                return bundleId
            }
            if shouldLogHostIvarValue(key), let debugValue = debugString(from: value as AnyObject) {
                ShuoshuoSharedStore.appendDebugLog("keyboard host kvc candidate source=\(source).kvc:\(key) value=\(debugValue)")
            }
        }

        for selectorName in directSelectorNames {
            guard let value = objectValue(from: object, selectorName: selectorName) else { continue }
            if let bundleId = normalizedBundleIdentifier(from: value),
               isAcceptableHostBundleId(bundleId, excluding: excludedBundleIds) {
                ShuoshuoSharedStore.appendDebugLog("keyboard host bundleId=\(bundleId) source=\(source).\(selectorName)")
                return bundleId
            }
        }

        for text in diagnosticTexts(from: object) {
            if let bundleId = knownHostBundleId(in: text, excluding: excludedBundleIds) {
                ShuoshuoSharedStore.appendDebugLog("keyboard host bundleId=\(bundleId) source=\(source).diagnosticText")
                return bundleId
            }
        }

        for (name, value) in objectIvarValues(from: object).prefix(16) {
            let ivarSource = "\(source).ivar:\(name)"
            if let bundleId = normalizedBundleIdentifier(from: value) {
                if isAcceptableHostBundleId(bundleId, excluding: excludedBundleIds) {
                    ShuoshuoSharedStore.appendDebugLog("keyboard host bundleId=\(bundleId) source=\(ivarSource)")
                    return bundleId
                }
                ShuoshuoSharedStore.appendDebugLog("keyboard host ivar candidate rejected source=\(ivarSource) value=\(bundleId)")
            } else if shouldLogHostIvarValue(name), let debugValue = debugString(from: value) {
                ShuoshuoSharedStore.appendDebugLog("keyboard host ivar value source=\(ivarSource) value=\(debugValue)")
            }
        }

        for (name, value) in primitiveHostIvarValues(from: object).prefix(8) {
            ShuoshuoSharedStore.appendDebugLog("keyboard host primitive ivar source=\(source).ivar:\(name) value=\(value)")
            if name.lowercased().contains("hostpid"), let pid = Int32(value), pid > 1 {
                detectedHostPID = pid
            }
        }

        let nestedSelectorNames = [
            "applicationInfo",
            "_applicationInfo",
            "clientApplicationInfo",
            "_clientApplicationInfo",
            "client",
            "_client",
            "hostApplication",
            "_hostApplication",
            "containingApplication",
            "_containingApplication",
            "hostedWindowDelegate",
            "_hostedWindowDelegate",
            "remoteContentParent",
            "_remoteContentParent",
            "hostingHandle",
            "_hostingHandle",
            "context",
            "_context",
            "extensionContext",
            "_extensionContext",
            "inputItems",
            "_inputItems",
            "inputItem",
            "_inputItem",
            "inputViewController",
            "_inputViewController",
            "viewController",
            "_viewController",
            "serviceViewController",
            "_serviceViewController",
            "serviceConnection",
            "_serviceConnection",
            "sceneHost",
            "_sceneHost",
            "sceneSession",
            "_sceneSession",
            "session",
            "_session",
            "configuration",
            "_configuration",
            "process",
            "_process",
            "bundle",
            "_bundle",
            "application",
            "_application",
            "scene",
            "_scene"
        ]
        for selectorName in nestedSelectorNames {
            guard let value = objectValue(from: object, selectorName: selectorName) else { continue }
            for nested in nestedObjects(from: value).prefix(8) {
                let nestedSource = "\(source).\(selectorName)"
                if let bundleId = extractHostBundleId(
                    from: nested,
                    source: nestedSource,
                    excluding: excludedBundleIds,
                    depth: depth + 1,
                    visited: &visited
                ) {
                    return bundleId
                }
                if depth <= 1 {
                    ShuoshuoSharedStore.appendDebugLog("keyboard nested host probe source=\(nestedSource) class=\(type(of: nested))")
                }
            }
        }

        for (name, nested) in objectIvarChildren(from: object).prefix(12) {
            let nestedSource = "\(source).ivar:\(name)"
            if let bundleId = extractHostBundleId(
                from: nested,
                source: nestedSource,
                excluding: excludedBundleIds,
                depth: depth + 1,
                visited: &visited
            ) {
                return bundleId
            }
            if depth <= 1 {
                ShuoshuoSharedStore.appendDebugLog("keyboard ivar host probe source=\(nestedSource) class=\(type(of: nested))")
            }
        }

        return nil
    }

    private func kvcHostIdentifierValues(from object: NSObject, candidateKeys: [String]) -> [(key: String, value: Any)] {
        var count: UInt32 = 0
        guard let ivars = class_copyIvarList(object_getClass(object), &count) else { return [] }
        defer { free(ivars) }

        var ivarNames = Set<String>()
        for index in 0..<Int(count) {
            guard let rawName = ivar_getName(ivars[index]) else { continue }
            ivarNames.insert(String(cString: rawName))
        }

        var values: [(String, Any)] = []
        for key in candidateKeys where ivarNames.contains(key) || ivarNames.contains("_\(key)") {
            guard shouldLogHostIvarValue(key) else { continue }
            if let value = object.value(forKey: key) {
                values.append((key, value))
            }
        }
        return values
    }

    private func objectValue(from object: NSObject, selectorName: String) -> AnyObject? {
        let selector = NSSelectorFromString(selectorName)
        guard object.responds(to: selector),
              let implementation = object.method(for: selector) else {
            return nil
        }
        typealias ObjectGetter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        let getter = unsafeBitCast(implementation, to: ObjectGetter.self)
        return getter(object, selector)?.takeUnretainedValue()
    }

    private func normalizedBundleIdentifier(from value: AnyObject) -> String? {
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return isNullPlaceholder(trimmed) ? nil : trimmed
        }
        guard let object = value as? NSObject else { return nil }
        for selectorName in ["bundleIdentifier", "_bundleIdentifier", "applicationIdentifier", "_applicationIdentifier", "bundleID", "_bundleID"] {
            guard let nestedValue = objectValue(from: object, selectorName: selectorName) else { continue }
            if let string = nestedValue as? String {
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !isNullPlaceholder(trimmed) { return trimmed }
            }
        }
        return nil
    }

    private func nestedObjects(from value: AnyObject) -> [NSObject] {
        if let object = value as? NSObject {
            if let array = object as? [NSObject] {
                return array
            }
            if let array = object as? NSArray {
                return array.compactMap { $0 as? NSObject }
            }
            return [object]
        }
        return []
    }

    private func objectIvarChildren(from object: NSObject) -> [(name: String, object: NSObject)] {
        var count: UInt32 = 0
        guard let ivars = class_copyIvarList(object_getClass(object), &count) else { return [] }
        defer { free(ivars) }

        var children: [(String, NSObject)] = []
        for index in 0..<Int(count) {
            let ivar = ivars[index]
            guard let encoding = ivar_getTypeEncoding(ivar),
                  String(cString: encoding).hasPrefix("@"),
                  let rawName = ivar_getName(ivar) else {
                continue
            }
            guard let nested = object_getIvar(object, ivar) as? NSObject else { continue }
            children.append((String(cString: rawName), nested))
        }
        return children
    }

    private func objectIvarValues(from object: NSObject) -> [(name: String, value: AnyObject)] {
        var count: UInt32 = 0
        guard let ivars = class_copyIvarList(object_getClass(object), &count) else { return [] }
        defer { free(ivars) }

        var values: [(String, AnyObject)] = []
        for index in 0..<Int(count) {
            let ivar = ivars[index]
            guard let encoding = ivar_getTypeEncoding(ivar),
                  String(cString: encoding).hasPrefix("@"),
                  let rawName = ivar_getName(ivar),
                  let value = object_getIvar(object, ivar) as AnyObject? else {
                continue
            }
            values.append((String(cString: rawName), value))
        }
        return values
    }

    private func primitiveHostIvarValues(from object: NSObject) -> [(name: String, value: String)] {
        var count: UInt32 = 0
        guard let ivars = class_copyIvarList(object_getClass(object), &count) else { return [] }
        defer { free(ivars) }

        let objectPointer = Unmanaged.passUnretained(object).toOpaque()
        var values: [(String, String)] = []
        for index in 0..<Int(count) {
            let ivar = ivars[index]
            guard let rawName = ivar_getName(ivar),
                  let rawEncoding = ivar_getTypeEncoding(ivar) else {
                continue
            }
            let name = String(cString: rawName)
            guard shouldLogHostIvarValue(name) else { continue }
            let encoding = String(cString: rawEncoding)
            let address = objectPointer.advanced(by: ivar_getOffset(ivar))
            if encoding == "i" {
                values.append((name, String(address.assumingMemoryBound(to: Int32.self).pointee)))
            } else if encoding == "q" {
                values.append((name, String(address.assumingMemoryBound(to: Int64.self).pointee)))
            } else if encoding == "I" {
                values.append((name, String(address.assumingMemoryBound(to: UInt32.self).pointee)))
            } else if encoding == "Q" {
                values.append((name, String(address.assumingMemoryBound(to: UInt64.self).pointee)))
            } else if encoding == "B" {
                values.append((name, String(address.assumingMemoryBound(to: Bool.self).pointee)))
            }
        }
        return values
    }

    private func auditTokenIvarValues(from object: NSObject) -> [(name: String, token: audit_token_t)] {
        var count: UInt32 = 0
        guard let ivars = class_copyIvarList(object_getClass(object), &count) else { return [] }
        defer { free(ivars) }

        let objectPointer = Unmanaged.passUnretained(object).toOpaque()
        var values: [(String, audit_token_t)] = []
        for index in 0..<Int(count) {
            let ivar = ivars[index]
            guard let rawName = ivar_getName(ivar),
                  let rawEncoding = ivar_getTypeEncoding(ivar) else {
                continue
            }
            let name = String(cString: rawName)
            let encoding = String(cString: rawEncoding)
            guard name.lowercased().contains("audittoken") ||
                    encoding.lowercased().contains("audit_token") ||
                    encoding.lowercased().contains("audittoken") else {
                continue
            }
            let address = objectPointer.advanced(by: ivar_getOffset(ivar))
            var token = audit_token_t()
            withUnsafeMutableBytes(of: &token) { tokenBytes in
                let sourceBytes = UnsafeRawBufferPointer(start: address, count: tokenBytes.count)
                tokenBytes.copyBytes(from: sourceBytes)
            }
            guard !isZeroAuditToken(token) else {
                ShuoshuoSharedStore.appendDebugLog("keyboard auditToken zero source=ivar:\(name) encoding=\(encoding)")
                continue
            }
            ShuoshuoSharedStore.appendDebugLog("keyboard auditToken captured source=ivar:\(name) encoding=\(encoding)")
            values.append((name, token))
        }
        return values
    }

    private func isZeroAuditToken(_ token: audit_token_t) -> Bool {
        withUnsafeBytes(of: token) { bytes in
            !bytes.contains { $0 != 0 }
        }
    }

    private func applicationIdentifier(fromAuditToken token: audit_token_t) -> String? {
        guard let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW) else {
            ShuoshuoSharedStore.appendDebugLog("keyboard auditToken Security dlopen failed")
            return nil
        }
        defer { dlclose(handle) }

        guard let createSymbol = dlsym(handle, "SecTaskCreateWithAuditToken") else {
            ShuoshuoSharedStore.appendDebugLog("keyboard auditToken SecTaskCreateWithAuditToken unavailable")
            return nil
        }
        guard let copySymbol = dlsym(handle, "SecTaskCopySigningIdentifier") else {
            ShuoshuoSharedStore.appendDebugLog("keyboard auditToken SecTaskCopySigningIdentifier unavailable")
            return nil
        }
        guard let entitlementSymbol = dlsym(handle, "SecTaskCopyValueForEntitlement") else {
            ShuoshuoSharedStore.appendDebugLog("keyboard auditToken SecTaskCopyValueForEntitlement unavailable")
            return nil
        }

        typealias CreateTask = @convention(c) (CFAllocator?, audit_token_t) -> Unmanaged<AnyObject>?
        typealias CopySigningIdentifier = @convention(c) (AnyObject, CFDictionary?) -> Unmanaged<CFString>?
        typealias CopyValueForEntitlement = @convention(c) (AnyObject, CFString, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<AnyObject>?
        let createTask = unsafeBitCast(createSymbol, to: CreateTask.self)
        let copySigningIdentifier = unsafeBitCast(copySymbol, to: CopySigningIdentifier.self)
        let copyValueForEntitlement = unsafeBitCast(entitlementSymbol, to: CopyValueForEntitlement.self)
        guard let task = createTask(kCFAllocatorDefault, token)?.takeRetainedValue() else {
            ShuoshuoSharedStore.appendDebugLog("keyboard auditToken SecTaskCreateWithAuditToken returned nil")
            return nil
        }

        if let signingIdentifier = copySigningIdentifier(task, nil)?.takeRetainedValue() as String? {
            let normalized = signingIdentifier.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            if !normalized.isEmpty {
                ShuoshuoSharedStore.appendDebugLog("keyboard auditToken signingIdentifier=\(normalized)")
                return normalized
            }
        } else {
            ShuoshuoSharedStore.appendDebugLog("keyboard auditToken signingIdentifier nil")
        }

        let entitlementKeys = [
            "application-identifier",
            "com.apple.application-identifier"
        ]
        for key in entitlementKeys {
            var error: Unmanaged<CFError>?
            guard let value = copyValueForEntitlement(task, key as CFString, &error)?.takeRetainedValue() else {
                if let errorDescription = error?.takeRetainedValue().localizedDescription {
                    ShuoshuoSharedStore.appendDebugLog("keyboard auditToken entitlement \(key) nil error=\(errorDescription)")
                } else {
                    ShuoshuoSharedStore.appendDebugLog("keyboard auditToken entitlement \(key) nil")
                }
                continue
            }
            guard let rawIdentifier = value as? String else {
                ShuoshuoSharedStore.appendDebugLog("keyboard auditToken entitlement \(key) type=\(type(of: value))")
                continue
            }
            if let bundleId = bundleIdentifier(fromApplicationIdentifier: rawIdentifier) {
                ShuoshuoSharedStore.appendDebugLog("keyboard auditToken entitlement \(key)=\(rawIdentifier) bundleId=\(bundleId)")
                return bundleId
            }
            ShuoshuoSharedStore.appendDebugLog("keyboard auditToken entitlement \(key) unusable=\(rawIdentifier)")
        }

        return nil
    }

    private func bundleIdentifier(fromApplicationIdentifier identifier: String) -> String? {
        let normalized = identifier.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        if normalized.hasPrefix("com.") || normalized.hasPrefix("net.") || normalized.hasPrefix("org.") {
            return normalized
        }
        guard let dot = normalized.firstIndex(of: ".") else { return nil }
        let bundleStart = normalized.index(after: dot)
        guard bundleStart < normalized.endIndex else { return nil }
        let bundleId = String(normalized[bundleStart...])
        return bundleId.contains(".") ? bundleId : nil
    }

    private func shouldLogHostIvarValue(_ name: String) -> Bool {
        let lowercased = name.lowercased()
        return lowercased.contains("host") ||
            lowercased.contains("bundle") ||
            lowercased.contains("pid") ||
            lowercased.contains("audit")
    }

    private func debugString(from value: AnyObject) -> String? {
        let text: String
        if let string = value as? String {
            text = string
        } else if let number = value as? NSNumber {
            text = number.stringValue
        } else {
            text = String(describing: value)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(120))
    }

    private func diagnosticTexts(from object: NSObject) -> [String] {
        var texts = [String(describing: object)]
        let debugText = String(reflecting: object)
        if debugText != texts[0] {
            texts.append(debugText)
        }
        return texts
    }

    private func knownHostBundleId(in text: String, excluding excludedBundleIds: Set<String>) -> String? {
        let lowercased = text.lowercased()
        for bundleId in knownHostBundleIds {
            if lowercased.contains(bundleId),
               isAcceptableHostBundleId(bundleId, excluding: excludedBundleIds) {
                return bundleId
            }
        }
        return nil
    }

    private var knownHostBundleIds: [String] {
        [
            "com.tencent.xin",
            "com.tencent.mqq",
            "com.laiwang.dingtalk",
            "com.bytedance.ee.lark",
            "com.tinyspeck.chatlyio",
            "ph.telegra.telegram",
            "com.sina.weibo",
            "com.ss.iphone.ugc.aweme",
            "com.xingin.discover",
            "tv.danmaku.bilianime",
            "com.apple.mobilemail",
            "com.apple.mobilenotes"
        ]
    }

    private func isAcceptableHostBundleId(_ bundleId: String, excluding excludedBundleIds: Set<String>) -> Bool {
        let normalized = bundleId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !isNullPlaceholder(normalized) else { return false }
        guard normalized.contains(".") else { return false }
        guard !normalized.contains("viewservice") else { return false }
        guard !normalized.hasPrefix("com.hugoguan.shuoshuo") else { return false }
        return !excludedBundleIds.contains(normalized)
    }

    private func isNullPlaceholder(_ string: String) -> Bool {
        let normalized = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty ||
            normalized == "null" ||
            normalized == "(null)" ||
            normalized == "<null>" ||
            normalized == "nil" ||
            normalized == "<nil>"
    }

    private func logHostDetectionDiagnosticsIfNeeded(roots: [(source: String, object: NSObject)]) {
        guard !didLogHostDetectionDiagnostics else { return }
        didLogHostDetectionDiagnostics = true
        let chain = roots
            .map { "\($0.source)=\(type(of: $0.object))" }
            .joined(separator: " -> ")
        ShuoshuoSharedStore.appendDebugLog("keyboard host probe roots=\(chain)")

        for root in roots.prefix(12) {
            let ivars = interestingIvarNames(on: root.object).prefix(12).joined(separator: ",")
            if !ivars.isEmpty {
                ShuoshuoSharedStore.appendDebugLog("keyboard \(root.source) ivars=\(ivars)")
            }
        }

        for root in roots.prefix(12) {
            let object = root.object
            let selectors = interestingSelectorNames(on: object).prefix(16).joined(separator: ",")
            if !selectors.isEmpty {
                ShuoshuoSharedStore.appendDebugLog("keyboard \(root.source) selectors=\(selectors)")
            }
        }
        if let application = sharedApplicationObject() {
            let selectors = interestingSelectorNames(on: application).prefix(16).joined(separator: ",")
            ShuoshuoSharedStore.appendDebugLog("keyboard UIApplication.shared selectors=\(selectors)")
        } else {
            ShuoshuoSharedStore.appendDebugLog("keyboard UIApplication.shared unavailable for diagnostics")
        }
    }

    private func interestingSelectorNames(on object: NSObject) -> [String] {
        var count: UInt32 = 0
        guard let methodList = class_copyMethodList(object_getClass(object), &count) else { return [] }
        defer { free(methodList) }

        let keywords = ["bundle", "identifier", "host", "application", "scene", "workspace", "context", "remote", "client", "service", "session", "input", "process", "handle"]
        var names: [String] = []
        for index in 0..<Int(count) {
            let selector = method_getName(methodList[index])
            let name = NSStringFromSelector(selector)
            let lowercased = name.lowercased()
            if keywords.contains(where: { lowercased.contains($0) }) {
                names.append(name)
            }
        }
        return Array(Set(names)).sorted()
    }

    private func interestingIvarNames(on object: NSObject) -> [String] {
        var count: UInt32 = 0
        guard let ivars = class_copyIvarList(object_getClass(object), &count) else { return [] }
        defer { free(ivars) }

        let keywords = ["bundle", "identifier", "host", "application", "scene", "context", "remote", "client", "service", "session", "input", "process", "handle"]
        var names: [String] = []
        for index in 0..<Int(count) {
            guard let rawName = ivar_getName(ivars[index]) else { continue }
            let name = String(cString: rawName)
            let lowercased = name.lowercased()
            if keywords.contains(where: { lowercased.contains($0) }) {
                names.append(name)
            }
        }
        return Array(Set(names)).sorted()
    }

    private func getFrontmostApplicationBundleId(workspace: NSObject) -> String? {
        let selector = NSSelectorFromString("frontmostApplication")
        if workspace.responds(to: selector),
           let app = workspace.perform(selector)?.takeUnretainedValue() as? NSObject {
            let bundleId = app.safeBundleIdentifier()
            ShuoshuoSharedStore.appendDebugLog("keyboard frontmostApplication raw=\(bundleId ?? "nil")")
            return bundleId
        }
        ShuoshuoSharedStore.appendDebugLog("keyboard frontmostApplication unavailable")
        return nil
    }

    private func getActiveApplicationBundleId(workspace: NSObject) -> String? {
        let selector = NSSelectorFromString("_frontmostApplication")
        if workspace.responds(to: selector),
           let app = workspace.perform(selector)?.takeUnretainedValue() as? NSObject {
            let bundleId = app.safeBundleIdentifier()
            ShuoshuoSharedStore.appendDebugLog("keyboard _frontmostApplication raw=\(bundleId ?? "nil")")
            return bundleId
        }
        ShuoshuoSharedStore.appendDebugLog("keyboard _frontmostApplication unavailable")
        return nil
    }

    private func lsApplicationWorkspace() -> NSObject? {
        guard let cls = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type else {
            ShuoshuoSharedStore.appendDebugLog("keyboard LSApplicationWorkspace class unavailable")
            return nil
        }
        let defaultSelector = NSSelectorFromString("defaultWorkspace")
        guard cls.responds(to: defaultSelector) else {
            ShuoshuoSharedStore.appendDebugLog("keyboard LSApplicationWorkspace defaultWorkspace unavailable")
            return nil
        }
        guard let workspace = cls.perform(defaultSelector)?.takeUnretainedValue() as? NSObject else {
            ShuoshuoSharedStore.appendDebugLog("keyboard LSApplicationWorkspace instance nil")
            return nil
        }
        return workspace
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

private extension NSObject {
    func safeBundleIdentifier() -> String? {
        let selector = NSSelectorFromString("bundleIdentifier")
        guard responds(to: selector),
              let implementation = method(for: selector) else {
            return nil
        }
        typealias ObjectGetter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        let getter = unsafeBitCast(implementation, to: ObjectGetter.self)
        if let direct = getter(self, selector)?.takeUnretainedValue() as? String,
           !direct.isEmpty {
            return direct
        }
        return nil
    }
}
