import Foundation
import UIKit

/// 拉回宿主 app 的 URL scheme 策略。
/// 只根据 VoiceSession.candidateHost 的白名单命中结果尝试回跳；
/// 不做“微信优先/QQ 兜底”这种盲目打开，避免把用户带到错误 app。
enum URLSchemeReturner {
    @discardableResult
    static func bringHostToFrontByScheme(session: VoiceSession?) -> Bool {
        guard let url = ReturnTargetResolver().resolve(session: session) else {
            ShuoshuoSharedStore.appendDebugLog("return scheme skipped no whitelisted candidate host")
            return false
        }
        guard UIApplication.shared.canOpenURL(url) else {
            ShuoshuoSharedStore.appendDebugLog("return scheme unavailable=\(url.absoluteString)")
            return false
        }
        let opened = openURLSync(url)
        if opened {
            ShuoshuoSharedStore.appendDebugLog("return scheme opened=\(url.absoluteString) host=\(session?.candidateHost ?? "nil")")
            return true
        }
        ShuoshuoSharedStore.appendDebugLog("return scheme failed=\(url.absoluteString) host=\(session?.candidateHost ?? "nil")")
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
