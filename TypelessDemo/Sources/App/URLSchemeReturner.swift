import Foundation
import UIKit

/// 拉回宿主 app 的 URL scheme 策略。
///
/// 思路：iOS 18+ 之后 `perform("suspend")` 行为已变（直接回桌面）。
/// 而 `UIApplication.open(_:)` 是公共 API，iOS **保证**会切到能处理对应 scheme 的 app。
///
/// 由于公共 API 拿不到"前一个 app 是哪个"，我们用一个简单策略：
/// 1. 先用 `preferredReturnScheme`（默认 weixin://）尝试
/// 2. 失败再尝试 `fallbackSchemes`
/// 3. 任意一个成功即返回 true
///
/// 缺点：如果用户之前的 app 不在列表里，会**错误地**把列表里第一个 app 拉到前台。
/// 但对中文用户，微信在 90%+ 的输入场景里。
///
/// 只能在主 App 进程里调用（依赖 UIApplication.shared）。
enum URLSchemeReturner {

    /// 用户可配置的"首选返回 app"。
    /// 默认 `weixin://`（中文用户最高频的输入场景）。
    /// 未来可在设置页让用户改。
    static var preferredReturnScheme: String = "weixin://"

    /// 用户可配置的"备用返回 app scheme 列表"。
    static let fallbackSchemes: [String] = [
        "mqq://",          // QQ
        "dingtalk://",     // 钉钉
        "feishu://",       // 飞书
        "slack://",        // Slack
        "tg://",           // Telegram
        "weibo://",        // 微博
        "snssdk1233://",   // 抖音
        "xhsdiscover://",  // 小红书
        "bilibili://",     // B 站
        "message://",      // 邮件
        "mobilenotes://",  // 备忘录
    ]

    /// 尝试用 URL scheme 把宿主 app 拉回前台。
    @discardableResult
    static func bringHostToFrontByScheme() -> Bool {
        var candidates: [String] = []
        if !preferredReturnScheme.isEmpty {
            candidates.append(preferredReturnScheme)
        }
        candidates.append(contentsOf: fallbackSchemes)
        // 去重但保持顺序
        var seen = Set<String>()
        candidates = candidates.filter { scheme in
            let normalized = scheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalized.isEmpty || seen.contains(normalized) { return false }
            seen.insert(normalized)
            return true
        }

        for scheme in candidates {
            guard let url = URL(string: scheme) else { continue }
            // canOpenURL 需要 Info.plist LSApplicationQueriesSchemes 声明
            guard UIApplication.shared.canOpenURL(url) else { continue }

            // 同步等待回调
            let opened = openURLSync(url)
            if opened {
                ShuoshuoSharedStore.appendDebugLog("return scheme opened=\(scheme)")
                return true
            }
        }
        ShuoshuoSharedStore.appendDebugLog("return scheme none worked tried=\(candidates.count)")
        return false
    }

    /// 同步等待 openURL 完成回调。
    /// - Returns: iOS 是否成功切到目标 app。true = 切到了，false = 切失败。
    private static func openURLSync(_ url: URL) -> Bool {
        let semaphore = DispatchSemaphore(value: 0)
        var opened: Bool = false
        UIApplication.shared.open(url, options: [:]) { success in
            opened = success
            semaphore.signal()
        }
        // 限时等待 0.4s。openURL 实际是毫秒级返回。
        _ = semaphore.wait(timeout: .now() + 0.4)
        return opened
    }
}
