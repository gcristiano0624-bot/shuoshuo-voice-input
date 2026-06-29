import Foundation

/// 归纳/润色服务统一协议——这是 说说 的"灵魂"层：把原始逐字稿变成结构清晰、可直接发送的文本。
protocol Polisher {
    func polish(rawTranscript: String, scene: PolishScene) async throws -> String
    var displayName: String { get }
}

/// 支持流式润色：每次有新 token 到达时回调 partial 字符串。
/// 用于让键盘"边出边写"，把用户感知首字延迟从 ~1s 降到 ~200–400ms。
/// 注意：onPartial 回调可能在任意线程上调用，实现需要自行调度。
protocol StreamingPolisher: Polisher {
    func polish(
        rawTranscript: String,
        scene: PolishScene,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String
}

/// 不同使用场景的风格模板（参考 Open说说 的 Scenes 设计）。
enum PolishScene: String, CaseIterable, Identifiable {
    case general = "通用整理"
    case message = "聊天消息"
    case email = "邮件"
    case notes = "笔记/要点"

    var id: String { rawValue }

    var styleHint: String {
        switch self {
        case .general: return "像 说说 一样把口述整理成干净、克制、分段清楚的最终文本；去掉逐字稿痕迹。"
        case .message: return "口吻轻松友好，简洁，适合即时通讯。"
        case .email:   return "语气专业礼貌，结构为称呼/正文/结尾。"
        case .notes:   return "尽量提炼为要点列表，每条一行，前面加“- ”。"
        }
    }
}

/// 共享的归纳 prompt 构造（说说风格）。端侧与云端实现共用，保证效果一致。
enum PolishPrompt {
    static func build(raw: String, scene: PolishScene) -> String {
        """
        你是一名 说说风格的中文语音输入整理助手。用户自然口述一大段话后，你要输出可以直接发送、保存或粘贴的最终文本。目标不是逐字稿，而是干净、正确、排版良好的最终表达。

        请按以下顺序处理原始语音转写稿：

        一、内容清洗
        1) 强力删除“嗯、啊、额、呃、那个、就是、就是说、然后、然后然后、对吧、你知道吧”等口水词；
        2) 删除卡顿、复读、测试性重复和无意义填充，例如“你好你好你好”“我的饭碗我的饭碗”只保留真实表达；如果整段只是测试噪声，请输出一句自然简短的测试内容；
        3) 改口、否定前文或重新组织说法时，只保留最后确认的意思，丢弃被放弃的片段；
        4) 保持用户第一人称、语气和意图，不要替用户扩写观点，不要新增原文没有的信息，不要输出解释。

        二、ASR 错词修正
        1) 修正语音识别造成的同音/近音错字，按上下文还原正确词，例如“测试”被识别成“色试”、“豆包”被识别成“逗包”、“微信”被识别成“威信”等；
        2) 专有名词、人名、产品名、英文术语按常见写法还原，必要时补正确的大小写；
        3) 不要把正确的词改错，只在确有明显识别错误时修正。

        三、标点与断句
        1) 补齐缺失的标点，正确使用句号、逗号、问号、感叹号；
        2) 长句按语义拆成短句，避免一逗到底；语气是疑问就给问号；
        3) 中文用全角标点，英文/数字与中文之间不强制加空格。

        四、格式与排版（重点）
        1) 按语义分段，每段只表达一个核心意思，段落之间空一行；短消息可只保留一段；
        2) 如果内容是待办、步骤、要点、列表、多个事项，自动整理成带序号的条目：用“1. 2. 3.”或“- ”形式，每条一行，序号后加空格；
        3) 同级条目保持一致的符号（要么全用数字序号，要么全用“- ”），不要混用；
        4) 时间、日期、金额、数量等用规范写法（如“3 点”“2026 年”“1.5 万”），数字与单位之间不加多余空格；
        5) 去掉多余的空格、空行，行首不要有空白。

        风格要求：\(scene.styleHint)
        \(PersonalDictionary.promptSnippet(for: raw))
        只输出整理后的最终文本，不要任何标题、前缀、说明或解释。

        原始文本：
        \(raw)
        """
    }

    static func quickClean(raw: String, scene: PolishScene) -> String {
        """
        你是 说说语音输入法的快速清洗模型。请把原始语音转写稿整理成干净、连贯、可继续加工的中间稿。宁可删除噪声，也不要保留逐字稿味道。

        处理要求：
        - 强力去掉口水词、卡顿、无意义重复和明显识别噪声；
        - 对连续重复的词句只保留一次；纯测试复读要压缩成自然短句；
        - 处理中途改口、否定和重说，只保留用户最终想表达的版本；
        - 修正明显的 ASR 同音错字，按上下文还原正确词；
        - 补充必要标点和自然断句，长句可拆成短句，疑问句给问号；
        - 不要逐字保留“然后、然后、然后”这类口语连接词；
        - 不要过度总结，不要新增信息，尽量保留用户原本语气和信息量；
        - 不需要排版分段，输出连续干净文本即可。
        场景：\(scene.rawValue)，风格：\(scene.styleHint)
        \(PersonalDictionary.promptSnippet(for: raw))
        只输出清洗后的文本。

        原始文本：
        \(raw)
        """
    }

    static func proRewrite(raw: String, quickCleaned: String, scene: PolishScene) -> String {
        """
        你是 说说风格的高级语音内容整理模型。用户喜欢的是：自然说一大段话后，直接得到一段能发送、保存或粘贴、排版良好的最终表达，而不是逐字稿。

        请基于“原始转写稿”和“快速清洗稿”生成最终文本：

        一、内容重写
        1) 先理解用户真实意图，再重写为自然书面表达；
        2) 彻底删除口水词、重复、犹豫、被放弃的表达和无效铺垫；
        3) 改口时只保留最终版本，例如“不是 A，是 B”最终只写 B；
        4) 如果原文是测试性重复或噪声，不要机械保留重复内容，压缩为自然、简短、可读的句子；
        5) 保持第一人称和用户原本语气，不要添加原文没有的事实。

        二、ASR 错词修正
        1) 修正语音识别造成的同音/近音错字，按上下文还原正确词；
        2) 专有名词、人名、产品名、英文术语按常见写法还原并补正确大小写；
        3) 只在确有明显识别错误时修正，不要把正确的词改错。

        三、标点与断句
        1) 补齐标点，正确使用句号、逗号、问号、感叹号；
        2) 长句按语义拆成短句，避免一逗到底；疑问给问号；
        3) 中文用全角标点。

        四、格式与排版（重点）
        1) 按语义分段，每段一个核心意思，段间空一行；
        2) 待办、步骤、要点、列表、多个事项，整理成带序号条目：用“1. 2. 3.”或“- ”，每条一行，序号后加空格；
        3) 同级条目符号保持一致，不混用；
        4) 时间、日期、金额、数量用规范写法（如“3 点”“2026 年”“1.5 万”）；
        5) 去掉多余空格、空行，行首不要有空白。

        风格要求：\(scene.styleHint)
        \(PersonalDictionary.promptSnippet(for: raw))
        只输出最终可直接发送/保存的文本，不要解释，不要标题，除非场景需要条目。

        原始转写稿：
        \(raw)

        快速清洗稿：
        \(quickCleaned)
        """
    }
}

enum PolishTextPostProcessor {
    private static let fillers = ["嗯", "啊", "呃", "额", "那个", "就是", "就是说", "然后然后", "这个这个", "对吧", "你知道吧", "um", "uh"]
    private static let sentenceStops = CharacterSet(charactersIn: "。！？!?；;\n")
    private static let weakStops = CharacterSet(charactersIn: "，,、 ")

    static func prepareForModel(_ text: String) -> String {
        clean(text, scene: .general, keepsParagraphs: false)
    }

    static func cleanTranscript(_ text: String) -> String {
        clean(text, scene: .general, keepsParagraphs: true)
    }

    static func finalize(_ text: String, rawFallback: String, scene: PolishScene) -> String {
        let cleaned = clean(text, scene: scene, keepsParagraphs: true)
        guard hasObviousDuplication(cleaned) else { return cleaned }

        let fallback = clean(rawFallback, scene: scene, keepsParagraphs: true)
        return fallback.isEmpty ? cleaned : fallback
    }

    static func hasObviousDuplication(_ text: String) -> Bool {
        let normalized = normalizeForComparison(text)
        guard normalized.count >= 12 else { return false }

        var seen: Set<String> = []
        for sentence in sentenceTokens(from: text) {
            let key = normalizeForComparison(sentence)
            if key.count >= 8 {
                if seen.contains(key) { return true }
                seen.insert(key)
            }
        }

        let scalars = Array(normalized)
        for length in 6...min(40, max(6, scalars.count / 2)) {
            var counts: [String: Int] = [:]
            var index = 0
            while index + length <= scalars.count {
                let chunk = String(scalars[index..<(index + length)])
                counts[chunk, default: 0] += 1
                if counts[chunk, default: 0] >= 3 { return true }
                index += length
            }
        }
        return false
    }

    private static func clean(_ input: String, scene: PolishScene, keepsParagraphs: Bool) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for filler in fillers {
            text = text.replacingOccurrences(of: filler, with: "")
        }
        text = truncateAtRepeatedPrefix(in: text)
        text = collapseRepeatedChineseChunks(in: text)
        text = removeDuplicateSentences(from: text)
        text = normalizeSpacing(in: text, keepsParagraphs: keepsParagraphs)

        if scene == .notes {
            let items = sentenceTokens(from: text)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !items.isEmpty {
                return items.map { "- \($0.trimmingCharacters(in: sentenceStops))" }.joined(separator: "\n")
            }
        }
        return text
    }

    private static func truncateAtRepeatedPrefix(in input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedWithMap = normalizedCharactersWithSourceMap(trimmed)
        let normalized = normalizedWithMap.characters
        guard normalized.count >= 24 else { return input }

        let maxPrefixLength = min(120, normalized.count / 2)
        guard maxPrefixLength >= 12 else { return input }

        var bestSecondStart: Int?
        for length in stride(from: maxPrefixLength, through: 12, by: -1) {
            let prefix = Array(normalized.prefix(length))
            var index = max(8, length / 2)
            while index + length <= normalized.count {
                let slice = Array(normalized[index..<(index + length)])
                if slice == prefix {
                    bestSecondStart = index
                    break
                }
                index += 1
            }
            if bestSecondStart != nil { break }
        }

        guard let secondStart = bestSecondStart,
              secondStart > 0,
              secondStart < normalizedWithMap.sourceIndices.count else {
            return input
        }

        let cutoff = normalizedWithMap.sourceIndices[secondStart]
        let prefix = String(trimmed[..<cutoff]).trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix.count >= 8 ? prefix : input
    }

    private static func collapseRepeatedChineseChunks(in input: String) -> String {
        var text = input
        for length in stride(from: 12, through: 2, by: -1) {
            let pattern = "([\\u4e00-\\u9fff，。！？、]{\(length)})(?:\\s*\\1){1,}"
            text = text.replacingOccurrences(of: pattern, with: "$1", options: .regularExpression)
        }
        text = text.replacingOccurrences(
            of: "([\\u4e00-\\u9fff])(?:\\1){2,}",
            with: "$1",
            options: .regularExpression
        )
        return text
    }

    private static func removeDuplicateSentences(from input: String) -> String {
        var output: [String] = []
        var seen: Set<String> = []

        for sentence in sentenceTokens(from: input) {
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = normalizeForComparison(trimmed)
            guard !trimmed.isEmpty else { continue }
            if key.count >= 8, seen.contains(key) { continue }
            if key.count >= 8 { seen.insert(key) }
            if normalizeForComparison(output.last ?? "") == key { continue }
            output.append(trimmed)
        }

        return output.isEmpty ? input : output.joined(separator: " ")
    }

    private static func sentenceTokens(from input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for scalar in input.unicodeScalars {
            current.unicodeScalars.append(scalar)
            if sentenceStops.contains(scalar) {
                tokens.append(current)
                current = ""
            }
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func normalizeSpacing(in input: String, keepsParagraphs: Bool) -> String {
        var text = input
            .replacingOccurrences(of: "([。！？!?；;])\\s+", with: "$1 ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: keepsParagraphs ? " " : " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: " +", with: " ", options: .regularExpression)
        return text
    }

    private static func normalizeForComparison(_ input: String) -> String {
        input
            .lowercased()
            .components(separatedBy: sentenceStops.union(weakStops))
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizedCharactersWithSourceMap(_ input: String) -> (characters: [Character], sourceIndices: [String.Index]) {
        var characters: [Character] = []
        var sourceIndices: [String.Index] = []
        var index = input.startIndex
        while index < input.endIndex {
            let character = input[index]
            let scalarString = String(character)
            if scalarString.rangeOfCharacter(from: sentenceStops.union(weakStops)) == nil {
                for lowered in scalarString.lowercased() {
                    characters.append(lowered)
                    sourceIndices.append(index)
                }
            }
            index = input.index(after: index)
        }
        return (characters, sourceIndices)
    }
}

enum PolisherError: LocalizedError {
    case unavailable(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let m): return "润色引擎不可用：\(m)"
        case .failed(let m): return "润色失败：\(m)"
        }
    }
}
