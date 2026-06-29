import Foundation

/// 个人词典条目。
/// pinyin 来自搜狗词库导入或用户手动填写；prompt 注入时可辅助 LLM 判断。
struct PersonalTerm: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var canonical: String
    var aliases: [String]
    var pinyin: String?
    var isManual: Bool       // true=用户手动/确认学习，false=CSV 导入
    var createdAt: Date

    init(
        canonical: String,
        aliases: [String] = [],
        pinyin: String? = nil,
        isManual: Bool = true,
        id: UUID = UUID(),
        createdAt: Date = Date()
    ) {
        self.id = id
        self.canonical = canonical
        self.aliases = aliases
        self.pinyin = pinyin
        self.isManual = isManual
        self.createdAt = createdAt
    }
}

/// 键盘被动观察到的"疑似用户修正"，等待主 App 里用户确认后入词典。
struct PendingTerm: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var original: String     // 说说 插入的文本
    var corrected: String    // 用户改后的文本
    var context: String      // 读到的前后文（用于 UI 辅助判断）
    var detectedAt: Date

    init(original: String, corrected: String, context: String, id: UUID = UUID(), detectedAt: Date = Date()) {
        self.id = id
        self.original = original
        self.corrected = corrected
        self.context = context
        self.detectedAt = detectedAt
    }
}

/// 个人词典存储。
/// 大词库（~9 万条）不适合放 UserDefaults，改用 App Group 容器内的 JSON 文件。
/// prompt 注入有上限（promptCap），手动/确认项优先，CSV 导入项靠后。
enum PersonalDictionary {
    private static let termsFileName = "personalDictionary.json"
    private static let pendingFileName = "personalDictionary.pending.json"

    // MARK: - Storage (App Group file)

    private static var containerURL: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: ShuoshuoSharedStore.appGroupID
        )
    }

    private static var termsFileURL: URL? {
        containerURL?.appendingPathComponent(termsFileName)
    }

    private static var pendingFileURL: URL? {
        containerURL?.appendingPathComponent(pendingFileName)
    }

    // MARK: - Terms CRUD

    static var terms: [PersonalTerm] {
        guard let url = termsFileURL, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([PersonalTerm].self, from: data)) ?? []
    }

    static func save(_ terms: [PersonalTerm]) {
        guard let url = termsFileURL,
              let data = try? JSONEncoder().encode(terms) else { return }
        try? data.write(to: url, options: .atomic)
    }

    @discardableResult
    static func add(canonical: String, aliases: [String] = [], pinyin: String? = nil, isManual: Bool = true) -> PersonalTerm {
        let trimmed = canonical.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return PersonalTerm(canonical: canonical, aliases: aliases)
        }
        var current = terms
        if let idx = current.firstIndex(where: { $0.canonical == trimmed }) {
            let merged = current[idx].aliases + aliases
            current[idx].aliases = Array(Set(merged)).filter { !$0.isEmpty }
            if current[idx].pinyin == nil, let pinyin { current[idx].pinyin = pinyin }
            if isManual { current[idx].isManual = true }
            save(current)
            return current[idx]
        }
        let term = PersonalTerm(canonical: trimmed, aliases: aliases, pinyin: pinyin, isManual: isManual)
        current.append(term)
        save(current)
        return term
    }

    static func remove(_ term: PersonalTerm) {
        save(terms.filter { $0.id != term.id })
    }

    static func remove(at offsets: IndexSet, from sorted: [PersonalTerm]) {
        let toRemove = Set(offsets.map { sorted[$0].id })
        save(terms.filter { !toRemove.contains($0.id) })
    }

    static var totalCount: Int { terms.count }

    // MARK: - Pending queue (键盘被动观察写入，主 App 读取确认)

    static var pendingTerms: [PendingTerm] {
        guard let url = pendingFileURL, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([PendingTerm].self, from: data)) ?? []
    }

    static func savePending(_ items: [PendingTerm]) {
        guard let url = pendingFileURL,
              let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// 键盘被动观察调用：去重后入待确认队列。最多保留 100 条，旧的丢弃。
    static func addPending(original: String, corrected: String, context: String = "") {
        let o = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = corrected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !o.isEmpty, !c.isEmpty, o != c else { return }
        var queue = pendingTerms
        // 去重：同 original+corrected 只保留最早一条。
        guard !queue.contains(where: { $0.original == o && $0.corrected == c }) else { return }
        queue.append(PendingTerm(original: o, corrected: c, context: context))
        // 超限截断，保留最新 100 条。
        if queue.count > 100 { queue = Array(queue.suffix(100)) }
        savePending(queue)
    }

    static var pendingCount: Int { pendingTerms.count }

    /// 批量确认：把 pending 中选中的条目入词典，从队列移除。
    static func confirmPending(_ items: [PendingTerm]) {
        for item in items {
            add(canonical: item.corrected, aliases: [item.original], isManual: true)
        }
        let confirmedIDs = Set(items.map { $0.id })
        savePending(pendingTerms.filter { !confirmedIDs.contains($0.id) })
    }

    static func dismissPending(_ items: [PendingTerm]) {
        let dismissIDs = Set(items.map { $0.id })
        savePending(pendingTerms.filter { !dismissIDs.contains($0.id) })
    }

    static func clearPending() {
        savePending([])
    }

    // MARK: - CSV / TXT Import

    struct ImportError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// 解析搜狗词库 CSV（词语,拼音,词频）或简单 TXT（每行一个词）。
    /// 只取第一列（词语）和第二列（拼音），忽略表头和空行。
    static func parseCSV(_ text: String) -> [(word: String, pinyin: String?)] {
        var results: [(String, String?)] = []
        let lines = text.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            // 跳过表头行
            if trimmed.hasPrefix("词语") || trimmed.hasPrefix("词,") { continue }
            let cols = trimmed.components(separatedBy: ",")
            guard let word = cols.first, !word.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let pinyin = cols.count >= 2 ? cols[1].trimmingCharacters(in: .whitespaces) : nil
            results.append((word, pinyin))
        }
        return results
    }

    /// 批量导入（去重、合并）。
    @discardableResult
    static func importTerms(_ parsed: [(word: String, pinyin: String?)]) -> Int {
        var current = terms
        var existingMap: [String: Int] = [:]
        for (i, t) in current.enumerated() { existingMap[t.canonical] = i }
        var added = 0
        for item in parsed {
            let w = item.word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !w.isEmpty else { continue }
            if let idx = existingMap[w] {
                if current[idx].pinyin == nil, let p = item.pinyin { current[idx].pinyin = p }
            } else {
                current.append(PersonalTerm(canonical: w, pinyin: item.pinyin, isManual: false))
                existingMap[w] = current.count - 1
                added += 1
            }
        }
        if added > 0 { save(current) }
        return added
    }

    /// 从文件 URL 导入（由 UIDocumentPicker 回调提供）。
    static func importFrom(url: URL) throws -> Int {
        guard url.startAccessingSecurityScopedResource() else {
            throw ImportError(message: "无法访问该文件，请重试或选择其他文件。")
        }
        defer { url.stopAccessingSecurityScopedResource() }
        let text = try String(contentsOf: url, encoding: .utf8)
        let parsed = parseCSV(text)
        guard !parsed.isEmpty else {
            throw ImportError(message: "文件内容为空或格式不正确。支持 CSV（词语,拼音,词频）或 TXT（每行一个词）。")
        }
        return importTerms(parsed)
    }

    // MARK: - Prompt injection (按需匹配，无上限)

    /// 扫描 ASR 原始文本，找出 canonical 或 alias 出现在文本中的词条。
    /// 只有"词典里的词或其误识变体在文本里确实出现了"才会被注入。
    static func matchedTerms(in text: String) -> [PersonalTerm] {
        let ns = text as NSString
        return terms.filter { term in
            if ns.range(of: term.canonical).location != NSNotFound { return true }
            return term.aliases.contains { ns.range(of: $0).location != NSNotFound }
        }
    }

    /// 根据 ASR 原始文本生成 prompt 片段。只注入匹配到的词条，未匹配的不浪费 token。
    /// 空结果返回空串，调用方据此决定是否拼接。
    static func promptSnippet(for rawText: String) -> String {
        let matched = matchedTerms(in: rawText)
        guard !matched.isEmpty else { return "" }
        let lines = matched.map { t -> String in
            if t.aliases.isEmpty {
                return "- \(t.canonical)"
            }
            return "- \(t.canonical)（易误识：\(t.aliases.joined(separator: "、"))）"
        }.joined(separator: "\n")
        return """
        五、个人词典（高优先级，必须遵守）
        以下专有名词按指定写法还原；识别到其同音/近音变体时一律改为指定写法。只在这些词或其变体出现时修正，不要主动插入未出现的词。
        \(lines)
        """
    }
}
