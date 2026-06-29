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
        UIApplication.shared.open(url, options: [:]) { success in
            ShuoshuoSharedStore.appendDebugLog("return scheme completed=\(success) url=\(url.absoluteString) host=\(session?.candidateHost ?? "nil")")
        }
        ShuoshuoSharedStore.appendDebugLog("return scheme requested=\(url.absoluteString) host=\(session?.candidateHost ?? "nil")")
        return true
    }
}
