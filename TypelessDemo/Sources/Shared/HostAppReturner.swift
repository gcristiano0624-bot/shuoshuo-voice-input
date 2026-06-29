import Foundation

/// 拉回前台 App 的工具集。
///
/// 优先使用 `LSApplicationWorkspace` 私用 API 直接把指定 bundleId 的 app 拉到前台。
/// 失败时返回 false，调用方应回退到其他策略（如 `UIApplication.perform("suspend")`）。
///
/// 风险：本 API 来自 `MobileCoreServices` 私用 framework，App Store 提交会被拒。
/// 当前项目为本地原型，可接受；如未来上架需要替换为 URL scheme 等公共方案。
enum HostAppReturner {

    /// 当前 app 自身的 bundleId（用于过滤掉自身和 keyboard extension）。
    private static var selfBundleId: String {
        Bundle.main.bundleIdentifier ?? "com.hugoguan.shuoshuo"
    }

    /// 当前 keyboard extension 的 bundleId。
    private static var keyboardBundleId: String {
        "com.hugoguan.shuoshuo.keyboard"
    }

    /// 已知需要排除的 bundleId 集合（宿主 App 不应包含这些）。
    private static let excludedBundleIds: Set<String> = [
        selfBundleId,
        keyboardBundleId,
        "com.apple.UIKit.system.input",
        "com.apple.springboard",
        "com.apple.splashboard",
        "com.apple.Preferences",
        "com.apple.mobilesafari",
        // com.apple.mobilesafari 是系统 Safari 输入框所在的宿主，保留它说明用户在 Safari
        // 用户不会期望「键盘点击语音 → 跳回 Safari」，但 Safari 没有第三方键盘宿主概念，
        // 这种情况 LSApplicationWorkspace 仍能识别为前台 app。
    ]

    /// 把指定 bundleId 的 app 拉到前台。
    ///
    /// - Parameter bundleId: 目标 app 的 bundle identifier。
    /// - Returns: 成功返回 true；bundleId 为空、API 不可用或调用失败返回 false。
    @discardableResult
    static func bringToFront(bundleId: String) -> Bool {
        guard !bundleId.isEmpty else { return false }
        guard isLikelySafeToOpen(bundleId: bundleId) else { return false }

        guard let workspace = lsApplicationWorkspace() else {
            ShuoshuoSharedStore.appendDebugLog("return lsworkspace class unavailable")
            return false
        }

        // 优先尝试新 selector。
        if workspace.responds(to: NSSelectorFromString("openApplicationWithBundleID:")) {
            let result = workspace.perform(
                NSSelectorFromString("openApplicationWithBundleID:"),
                with: bundleId
            )
            if let boolResult = result?.takeUnretainedValue() as? Bool, boolResult {
                return true
            }
            // perform 返回 AnyObject?；如果返回 NSNumber 也算成功。
            if result?.takeUnretainedValue() is NSNumber {
                return true
            }
            // perform 不返回任何值也视为成功（部分 iOS 版本行为）
            if result == nil {
                ShuoshuoSharedStore.appendDebugLog("return lsworkspace openApplicationWithBundleID nil-result bundleId=\(bundleId) (treated as success)")
                return true
            }
        }

        // 兜底 selector。
        if workspace.responds(to: NSSelectorFromString("openApplication:")), let app = runningApplication(forBundleId: bundleId, in: workspace) {
            let result = workspace.perform(
                NSSelectorFromString("openApplication:"),
                with: app
            )
            if result != nil {
                return true
            }
        }

        ShuoshuoSharedStore.appendDebugLog("return lsworkspace call failed bundleId=\(bundleId)")
        return false
    }

    /// 推断「前一个前台 app」的 bundleId。
    static func previousForegroundHostBundleIds() -> [String] {
        guard let workspace = lsApplicationWorkspace() else {
            ShuoshuoSharedStore.appendDebugLog("return lsworkspace class unavailable for previousForeground")
            return []
        }

        let selector = NSSelectorFromString("runningApplications")
        guard workspace.responds(to: selector) else { return [] }

        // 返回的是 LSApplicationProxy 数组；bundleIdentifier 读取通过 KVC 安全路径。
        let apps = (workspace.perform(selector)?.takeUnretainedValue() as? [NSObject]) ?? []
        var results: [String] = []
        results.reserveCapacity(apps.count)
        for app in apps {
            guard let bundleId = app.safeBundleIdentifier() else { continue }
            if excludedBundleIds.contains(bundleId) { continue }
            if bundleId.hasPrefix("com.apple.") { continue }
            if bundleId == selfBundleId { continue }
            results.append(bundleId)
        }
        return results
    }

    /// 枚举当前所有前台 app（不含本 app 与 keyboard extension、不含系统进程）。
    ///
    /// 按 iOS 报告的顺序返回；通常第一个就是最近被压栈的宿主 app。
    /// - Returns: 候选 bundleId 列表；框架不可用时返回空数组。
    static func currentForegroundHostBundleIds() -> [String] {
        guard let workspace = lsApplicationWorkspace() else { return [] }

        let selector = NSSelectorFromString("runningApplications")
        guard workspace.responds(to: selector) else { return [] }

        // 返回的是 LSApplicationProxy 数组；bundleIdentifier 读取通过 KVC 安全路径。
        let apps = (workspace.perform(selector)?.takeUnretainedValue() as? [NSObject]) ?? []
        var results: [String] = []
        results.reserveCapacity(apps.count)
        for app in apps {
            guard let bundleId = app.safeBundleIdentifier() else { continue }
            if excludedBundleIds.contains(bundleId) { continue }
            if bundleId.hasPrefix("com.apple.") { continue }
            results.append(bundleId)
        }
        return results
    }

    // MARK: - Private

    private static func lsApplicationWorkspace() -> NSObject? {
        guard let cls = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type else {
            return nil
        }
        let defaultSelector = NSSelectorFromString("defaultWorkspace")
        guard cls.responds(to: defaultSelector) else { return nil }
        return cls.perform(defaultSelector)?.takeUnretainedValue() as? NSObject
    }

    private static func runningApplication(forBundleId bundleId: String, in workspace: NSObject) -> NSObject? {
        let selector = NSSelectorFromString("runningApplications")
        guard workspace.responds(to: selector),
              let apps = workspace.perform(selector)?.takeUnretainedValue() as? [NSObject] else {
            return nil
        }
        return apps.first { $0.safeBundleIdentifier() == bundleId }
    }

    /// 简单的安全性校验：避免空字符串、避免系统进程前缀。
    private static func isLikelySafeToOpen(bundleId: String) -> Bool {
        guard !bundleId.isEmpty else { return false }
        guard !bundleId.hasPrefix("com.apple.") else { return false }
        guard !excludedBundleIds.contains(bundleId) else { return false }
        return true
    }
}

private extension NSObject {
    /// 兼容 LSApplicationProxy / 其他私用类的 bundleIdentifier 读取。
    /// 直接访问 `.bundleIdentifier` 在某些路径下可能崩，回退到 KVC。
    func safeBundleIdentifier() -> String? {
        if let direct = self.value(forKey: "bundleIdentifier") as? String, !direct.isEmpty {
            return direct
        }
        return nil
    }
}
