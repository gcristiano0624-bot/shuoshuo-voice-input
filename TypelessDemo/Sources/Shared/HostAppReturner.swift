import Darwin
import Foundation
import ObjectiveC.runtime

@_silgen_name("proc_pidpath")
private func shuoshuo_proc_pidpath(_ pid: Int32, _ buffer: UnsafeMutableRawPointer!, _ bufferSize: UInt32) -> Int32

@_silgen_name("proc_name")
private func shuoshuo_proc_name(_ pid: Int32, _ buffer: UnsafeMutableRawPointer!, _ bufferSize: UInt32) -> Int32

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
        guard isValidBundleId(bundleId) else { return false }
        guard isLikelySafeToOpen(bundleId: bundleId) else {
            ShuoshuoSharedStore.appendReturnDiagnostics("bringToFront rejected unsafe bundleId=\(bundleId)")
            return false
        }

        guard let workspace = lsApplicationWorkspace() else {
            ShuoshuoSharedStore.appendReturnDiagnostics("return lsworkspace class unavailable")
            return false
        }

        ShuoshuoSharedStore.appendReturnDiagnostics("bringToFront attempting bundleId=\(bundleId)")

        // 尝试 openApplicationWithBundleID:
        if workspace.responds(to: NSSelectorFromString("openApplicationWithBundleID:")) {
            let selector = NSSelectorFromString("openApplicationWithBundleID:")
            let implementation = workspace.method(for: selector)
            typealias OpenFunc = @convention(c) (AnyObject, Selector, NSString) -> Bool
            let openFunc = unsafeBitCast(implementation, to: OpenFunc.self)
            let success = openFunc(workspace, selector, bundleId as NSString)
            ShuoshuoSharedStore.appendReturnDiagnostics("bringToFront openApplicationWithBundleID=\(bundleId) returned=\(success)")
            if success {
                return true
            }
        }

        // 兜底：openApplication:
        if workspace.responds(to: NSSelectorFromString("openApplication:")), let app = runningApplication(forBundleId: bundleId, in: workspace) {
            let selector = NSSelectorFromString("openApplication:")
            let implementation = workspace.method(for: selector)
            typealias OpenAppFunc = @convention(c) (AnyObject, Selector, NSObject) -> Bool
            let openFunc = unsafeBitCast(implementation, to: OpenAppFunc.self)
            let success = openFunc(workspace, selector, app)
            ShuoshuoSharedStore.appendReturnDiagnostics("bringToFront openApplication=\(bundleId) returned=\(success)")
            if success {
                return true
            }
        }

        ShuoshuoSharedStore.appendReturnDiagnostics("bringToFront failed bundleId=\(bundleId)")
        return false
    }

    /// 尝试触发系统记录的“返回上一个 App”导航动作。
    ///
    /// 这条路径不需要知道宿主 bundleId，适合作为键盘无法识别宿主时的最后兜底。
    /// 该能力属于 iOS 内部实现：部分系统版本可能没有 action，或 action 没有 destination。
    @discardableResult
    static func performSystemNavigationBackAction() -> Bool {
        guard let application = sharedApplicationObject() else {
            ShuoshuoSharedStore.appendReturnDiagnostics("system navigation skipped UIApplication unavailable")
            return false
        }

        guard let action = systemNavigationAction(from: application) else {
            ShuoshuoSharedStore.appendReturnDiagnostics("system navigation action unavailable")
            return false
        }

        ShuoshuoSharedStore.appendReturnDiagnostics("system navigation action class=\(type(of: action))")

        guard let destination = firstSystemNavigationDestination(from: action) else {
            ShuoshuoSharedStore.appendReturnDiagnostics("system navigation destination unavailable")
            return false
        }

        ShuoshuoSharedStore.appendReturnDiagnostics("system navigation destination class=\(type(of: destination))")

        let selector = NSSelectorFromString("sendResponseForDestination:")
        guard action.responds(to: selector) else {
            ShuoshuoSharedStore.appendReturnDiagnostics("system navigation sendResponse unavailable")
            return false
        }

        let implementation = action.method(for: selector)
        typealias SendResponseFunc = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        let sendResponse = unsafeBitCast(implementation, to: SendResponseFunc.self)
        sendResponse(action, selector, destination)
        ShuoshuoSharedStore.appendReturnDiagnostics("system navigation sendResponse requested")
        return true
    }

    static func previousForegroundHostBundleIds() -> [String] {
        guard let workspace = lsApplicationWorkspace() else {
            ShuoshuoSharedStore.appendDebugLog("return lsworkspace class unavailable for previousForeground")
            return []
        }

        let selector = NSSelectorFromString("runningApplications")
        guard workspace.responds(to: selector) else {
            ShuoshuoSharedStore.appendDebugLog("previousForeground runningApplications unavailable")
            return []
        }

        let apps = (workspace.perform(selector)?.takeUnretainedValue() as? [NSObject]) ?? []
        ShuoshuoSharedStore.appendDebugLog("previousForeground runningApplications count=\(apps.count)")
        var results: [String] = []
        results.reserveCapacity(apps.count)
        for app in apps {
            guard let bundleId = app.safeBundleIdentifier() else { continue }
            guard isValidBundleId(bundleId) else { continue }
            if excludedBundleIds.contains(bundleId) { continue }
            results.append(bundleId)
        }
        return results
    }

    static func currentForegroundHostBundleIds() -> [String] {
        guard let workspace = lsApplicationWorkspace() else {
            ShuoshuoSharedStore.appendDebugLog("currentForeground lsworkspace unavailable")
            return []
        }

        let selector = NSSelectorFromString("runningApplications")
        guard workspace.responds(to: selector) else {
            ShuoshuoSharedStore.appendDebugLog("currentForeground runningApplications unavailable")
            return []
        }

        let apps = (workspace.perform(selector)?.takeUnretainedValue() as? [NSObject]) ?? []
        ShuoshuoSharedStore.appendDebugLog("currentForeground runningApplications count=\(apps.count)")
        var results: [String] = []
        results.reserveCapacity(apps.count)
        for app in apps {
            guard let bundleId = app.safeBundleIdentifier() else { continue }
            guard isValidBundleId(bundleId) else { continue }
            if excludedBundleIds.contains(bundleId) { continue }
            results.append(bundleId)
        }
        return results
    }

    static func allRunningApplications() -> [String] {
        guard let workspace = lsApplicationWorkspace() else {
            ShuoshuoSharedStore.appendDebugLog("allRunning lsworkspace unavailable")
            return []
        }

        let selector = NSSelectorFromString("runningApplications")
        guard workspace.responds(to: selector) else {
            ShuoshuoSharedStore.appendDebugLog("allRunning runningApplications unavailable")
            return []
        }

        let apps = (workspace.perform(selector)?.takeUnretainedValue() as? [NSObject]) ?? []
        ShuoshuoSharedStore.appendDebugLog("allRunning runningApplications count=\(apps.count)")
        var results: [String] = []
        results.reserveCapacity(apps.count)
        for app in apps {
            guard let bundleId = app.safeBundleIdentifier(), isValidBundleId(bundleId) else { continue }
            results.append(bundleId)
        }
        return results
    }

    static func bundleIdentifier(forProcessId pid: Int32) -> String? {
        guard pid > 1 else { return nil }
        if let bundleId = bundleIdentifierFromRunningApplications(pid: pid) {
            ShuoshuoSharedStore.appendReturnDiagnostics("pid resolve runningApplications pid=\(pid) bundleId=\(bundleId)")
            return bundleId
        }
        if let bundleId = bundleIdentifierFromProcessPath(pid: pid) {
            ShuoshuoSharedStore.appendReturnDiagnostics("pid resolve proc_pidpath pid=\(pid) bundleId=\(bundleId)")
            return bundleId
        }
        ShuoshuoSharedStore.appendReturnDiagnostics("pid resolve failed pid=\(pid)")
        return nil
    }

    static func processName(forProcessId pid: Int32) -> String? {
        guard pid > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: 256)
        let result = buffer.withUnsafeMutableBufferPointer { pointer -> Int32 in
            guard let baseAddress = pointer.baseAddress else { return 0 }
            return shuoshuo_proc_name(pid, UnsafeMutableRawPointer(baseAddress), UInt32(pointer.count))
        }
        guard result > 0 else {
            ShuoshuoSharedStore.appendReturnDiagnostics("pid resolve proc_name unavailable pid=\(pid) result=\(result)")
            return nil
        }
        let name = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        ShuoshuoSharedStore.appendReturnDiagnostics("pid resolve proc_name pid=\(pid) name=\(name)")
        return name
    }

    // MARK: - Private

    private static func lsApplicationWorkspace() -> NSObject? {
        guard let cls = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type else {
            ShuoshuoSharedStore.appendDebugLog("LSApplicationWorkspace class unavailable")
            return nil
        }
        let defaultSelector = NSSelectorFromString("defaultWorkspace")
        guard cls.responds(to: defaultSelector) else {
            ShuoshuoSharedStore.appendDebugLog("LSApplicationWorkspace defaultWorkspace unavailable")
            return nil
        }
        let workspace = cls.perform(defaultSelector)?.takeUnretainedValue() as? NSObject
        if workspace == nil {
            ShuoshuoSharedStore.appendDebugLog("LSApplicationWorkspace instance nil")
        }
        return workspace
    }

    private static func sharedApplicationObject() -> NSObject? {
        guard let cls = NSClassFromString("UIApplication") as? NSObject.Type else { return nil }
        let selector = NSSelectorFromString("sharedApplication")
        guard cls.responds(to: selector) else { return nil }
        return cls.perform(selector)?.takeUnretainedValue() as? NSObject
    }

    private static func systemNavigationAction(from application: NSObject) -> NSObject? {
        let selectors = [
            "_systemNavigationAction",
            "systemNavigationAction"
        ]

        for selectorName in selectors {
            let selector = NSSelectorFromString(selectorName)
            guard application.responds(to: selector) else { continue }
            if let action = application.perform(selector)?.takeUnretainedValue() as? NSObject {
                ShuoshuoSharedStore.appendDebugLog("system navigation action source=\(selectorName)")
                return action
            }
        }

        return nil
    }

    private static func firstSystemNavigationDestination(from action: NSObject) -> NSObject? {
        let selectorNames = [
            "destinations",
            "_destinations"
        ]

        for selectorName in selectorNames {
            let selector = NSSelectorFromString(selectorName)
            guard action.responds(to: selector) else { continue }
            if let destinations = action.perform(selector)?.takeUnretainedValue() as? [NSObject],
               let destination = destinations.first {
                ShuoshuoSharedStore.appendDebugLog("system navigation destination source=\(selectorName) count=\(destinations.count)")
                return destination
            }
            if let destination = action.perform(selector)?.takeUnretainedValue() as? NSObject {
                ShuoshuoSharedStore.appendDebugLog("system navigation destination source=\(selectorName)")
                return destination
            }
        }

        if let ivar = class_getInstanceVariable(type(of: action), "_destinations"),
           let destinations = object_getIvar(action, ivar) as? [NSObject],
           let destination = destinations.first {
            ShuoshuoSharedStore.appendDebugLog("system navigation destination source=ivar:_destinations count=\(destinations.count)")
            return destination
        }

        return nil
    }

    private static func runningApplication(forBundleId bundleId: String, in workspace: NSObject) -> NSObject? {
        let selector = NSSelectorFromString("runningApplications")
        guard workspace.responds(to: selector),
              let apps = workspace.perform(selector)?.takeUnretainedValue() as? [NSObject] else {
            return nil
        }
        return apps.first { $0.safeBundleIdentifier() == bundleId }
    }

    private static func bundleIdentifierFromRunningApplications(pid: Int32) -> String? {
        guard let workspace = lsApplicationWorkspace() else { return nil }
        let selector = NSSelectorFromString("runningApplications")
        guard workspace.responds(to: selector),
              let apps = workspace.perform(selector)?.takeUnretainedValue() as? [NSObject] else {
            ShuoshuoSharedStore.appendDebugLog("pid resolve runningApplications unavailable")
            return nil
        }

        for app in apps {
            guard processIdentifier(from: app) == pid,
                  let bundleId = app.safeBundleIdentifier(),
                  isValidBundleId(bundleId) else {
                continue
            }
            return bundleId
        }
        ShuoshuoSharedStore.appendDebugLog("pid resolve runningApplications no match pid=\(pid) count=\(apps.count)")
        return nil
    }

    private static func processIdentifier(from object: NSObject) -> Int32? {
        for selectorName in ["processIdentifier", "pid", "_pid"] {
            let selector = NSSelectorFromString(selectorName)
            guard object.responds(to: selector),
                  let implementation = object.method(for: selector) else {
                continue
            }
            typealias IntGetter = @convention(c) (AnyObject, Selector) -> Int32
            let getter = unsafeBitCast(implementation, to: IntGetter.self)
            let pid = getter(object, selector)
            if pid > 1 { return pid }
        }
        return nil
    }

    private static func bundleIdentifierFromProcessPath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let result = buffer.withUnsafeMutableBufferPointer { pointer -> Int32 in
            guard let baseAddress = pointer.baseAddress else { return 0 }
            return shuoshuo_proc_pidpath(pid, UnsafeMutableRawPointer(baseAddress), UInt32(pointer.count))
        }
        guard result > 0 else {
            ShuoshuoSharedStore.appendDebugLog("pid resolve proc_pidpath unavailable pid=\(pid) result=\(result)")
            return nil
        }

        let path = String(cString: buffer)
        ShuoshuoSharedStore.appendDebugLog("pid resolve path pid=\(pid) path=\(path)")
        guard let appBundleURL = appBundleURL(fromProcessPath: path) else { return nil }
        guard let bundle = Bundle(url: appBundleURL),
              let bundleId = bundle.bundleIdentifier,
              isValidBundleId(bundleId) else {
            ShuoshuoSharedStore.appendDebugLog("pid resolve bundle invalid path=\(appBundleURL.path)")
            return nil
        }
        return bundleId
    }

    private static func appBundleURL(fromProcessPath path: String) -> URL? {
        let components = path.split(separator: "/").map(String.init)
        guard let appIndex = components.firstIndex(where: { $0.hasSuffix(".app") }) else {
            return nil
        }
        let bundlePath = "/" + components.prefix(appIndex + 1).joined(separator: "/")
        return URL(fileURLWithPath: bundlePath)
    }

    private static func isLikelySafeToOpen(bundleId: String) -> Bool {
        guard isValidBundleId(bundleId) else { return false }
        guard !excludedBundleIds.contains(bundleId) else { return false }
        return true
    }

    private static func isValidBundleId(_ bundleId: String) -> Bool {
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
