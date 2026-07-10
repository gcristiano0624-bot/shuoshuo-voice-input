import Foundation

struct VoiceSession: Codable, Equatable {
    var sessionId: String
    var createdAt: TimeInterval
    var triggerSource: String
    var candidateHost: String?
    var hostPID: Int32?
    var locale: String?
    var selectedText: String?
}

struct KnownAppTarget: Equatable {
    var hostKey: String
    var scheme: String
}

struct ReturnTargetResolver {
    static let defaultTargets: [KnownAppTarget] = [
        KnownAppTarget(hostKey: "weixin", scheme: "weixin://"),
        KnownAppTarget(hostKey: "qq", scheme: "mqq://"),
        KnownAppTarget(hostKey: "dingtalk", scheme: "dingtalk://"),
        KnownAppTarget(hostKey: "feishu", scheme: "feishu://"),
        KnownAppTarget(hostKey: "slack", scheme: "slack://"),
        KnownAppTarget(hostKey: "telegram", scheme: "tg://"),
        KnownAppTarget(hostKey: "weibo", scheme: "weibo://"),
        KnownAppTarget(hostKey: "douyin", scheme: "snssdk1233://"),
        KnownAppTarget(hostKey: "xiaohongshu", scheme: "xhsdiscover://"),
        KnownAppTarget(hostKey: "bilibili", scheme: "bilibili://"),
        KnownAppTarget(hostKey: "mail", scheme: "message://"),
        KnownAppTarget(hostKey: "notes", scheme: "mobilenotes://")
    ]

    var knownTargets: [KnownAppTarget] = Self.defaultTargets

    func resolve(session: VoiceSession?) -> URL? {
        guard let host = session?.candidateHost?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !host.isEmpty,
              let target = knownTargets.first(where: { $0.hostKey == host }) else {
            return nil
        }
        return URL(string: target.scheme)
    }

    static func hostKey(forBundleId bundleId: String) -> String? {
        let normalized = bundleId.lowercased()
        if normalized == "com.tencent.xin" { return "weixin" }
        if normalized == "com.tencent.mqq" { return "qq" }
        if normalized == "com.laiwang.dingtalk" { return "dingtalk" }
        if normalized == "com.bytedance.ee.lark" { return "feishu" }
        if normalized == "com.tinyspeck.chatlyio" { return "slack" }
        if normalized == "ph.telegra.telegram" { return "telegram" }
        if normalized == "com.sina.weibo" { return "weibo" }
        if normalized == "com.ss.iphone.ugc.aweme" { return "douyin" }
        if normalized == "com.xingin.discover" { return "xiaohongshu" }
        if normalized == "tv.danmaku.bilianime" { return "bilibili" }
        if normalized == "com.apple.mobilemail" { return "mail" }
        if normalized == "com.apple.mobilenotes" { return "notes" }
        return nil
    }

    static func hostKey(forProcessName processName: String) -> String? {
        let normalized = processName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty else { return nil }
        if normalized.contains("wechat") || normalized.contains("weixin") || normalized == "微信" { return "weixin" }
        if normalized.contains("mobileqq") || normalized == "qq" { return "qq" }
        if normalized.contains("dingtalk") { return "dingtalk" }
        if normalized.contains("lark") || normalized.contains("feishu") { return "feishu" }
        if normalized.contains("slack") { return "slack" }
        if normalized.contains("telegram") { return "telegram" }
        if normalized.contains("weibo") { return "weibo" }
        if normalized.contains("aweme") || normalized.contains("douyin") { return "douyin" }
        if normalized.contains("xiaohongshu") || normalized.contains("xhs") || normalized.contains("discover") { return "xiaohongshu" }
        if normalized.contains("bili") { return "bilibili" }
        if normalized.contains("mail") { return "mail" }
        if normalized.contains("mobilenotes") || normalized == "notes" { return "notes" }
        return nil
    }
}
