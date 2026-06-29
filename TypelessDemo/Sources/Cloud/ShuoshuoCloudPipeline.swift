import Foundation

/// 云端三模型编排中的 LLM 部分。
/// - fast：单次强模型直出（省掉快速清洗往返，速度最快，默认模式）。
/// - smart / advanced：保留快速清洗 + 高级重写两步，适合长内容/复杂场景。
/// ASR 模型选择目前作为配置保留；实际音频转写仍由 DictationViewModel 中的本地 Transcriber 完成。
///
/// 实现 StreamingPolisher：fast 模式和 smart/advanced 的最终生成阶段都会把
/// LLM 流式输出 chunk 通过 onPartial 回调到外层，让键盘"边出边写"。
final class ShuoshuoCloudPipeline: StreamingPolisher {
    let displayName = "云端三模型编排 (OpenAI 兼容)"

    private let config: OpenAICompatibleConfig
    private let client: OpenAICompatibleClient

    init(config: OpenAICompatibleConfig) {
        self.config = config
        self.client = OpenAICompatibleClient(baseURL: config.baseURL, apiKey: config.apiKey)
    }

    /// 录音开始时调用：用最小请求把 TLS + HTTP/2 连接建好放进连接池，
    /// 等转写完成时直接复用，省掉 200–500ms 握手时间。
    /// 按 pipelineMode 预热第一个会被调用的模型：
    /// - fast：直接走 pro 模型；
    /// - smart/advanced：先走 quick 模型清洗；
    func warmUp() async {
        let model: String
        switch config.pipelineMode {
        case .fast:
            model = safeProModel()
        case .smart, .advanced:
            model = config.quickModel
        }
        await client.warmUp(model: model)
    }

    func polish(rawTranscript: String, scene: PolishScene) async throws -> String {
        try await polish(rawTranscript: rawTranscript, scene: scene, onPartial: nil)
    }

    func polish(
        rawTranscript: String,
        scene: PolishScene,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        try await polish(rawTranscript: rawTranscript, scene: scene, onPartial: onPartial as ((String) -> Void)?)
    }

    private func polish(
        rawTranscript: String,
        scene: PolishScene,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> String {
        let raw = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return rawTranscript }
        let preparedRaw = PolishTextPostProcessor.prepareForModel(raw)
        ShuoshuoSharedStore.appendDebugLog("cloud polish config host=\(hostDescription) mode=\(config.pipelineMode.rawValue) quick=\(config.quickModel) pro=\(config.proModel) streaming=\(onPartial != nil)")

        switch config.pipelineMode {
        case .fast:
            // 单次强模型直出：一次调用拿到最终文本，省掉一次往返。
            let result = try await runSingleModel(raw: preparedRaw, scene: scene, onPartial: onPartial)
            return PolishTextPostProcessor.finalize(result, rawFallback: raw, scene: scene)
        case .smart, .advanced:
            // 快速清洗阶段不走流式回调：用户期待的是最终整理稿，清洗稿没有意义。
            let quick = try await runQuickModel(raw: preparedRaw, scene: scene)
            if shouldUseProModel(raw: raw, quick: quick, scene: scene) {
                let pro: String
                do {
                    pro = try await runProModel(raw: preparedRaw, quick: quick, scene: scene, onPartial: onPartial)
                } catch {
                    ShuoshuoSharedStore.appendDebugLog("pro polish failed fallback quick model=\(safeProModel()) error=\(error.localizedDescription)")
                    return PolishTextPostProcessor.finalize(quick, rawFallback: raw, scene: scene)
                }
                return PolishTextPostProcessor.finalize(pro, rawFallback: raw, scene: scene)
            }
            return PolishTextPostProcessor.finalize(quick, rawFallback: raw, scene: scene)
        }
    }

    /// 单次强模型直出：用高级模型 + 完整整理 prompt 一次生成最终文本。
    private func runSingleModel(
        raw: String,
        scene: PolishScene,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> String {
        try await client.chat(
            model: safeProModel(),
            messages: [
                .init(role: "system", content: "你是 说说风格的中文语音输入整理助手。直接输出整理后可直接发送的最终文本：无任何解释、标题或前缀；正确分段、空行、标点；待办/步骤/要点用“1. ”或“- ”序号条目，每条一行；修正 ASR 同音错字；中文全角标点。"),
                .init(role: "user", content: PolishPrompt.build(raw: raw, scene: scene))
            ],
            temperature: 0.3,
            maxTokens: maxTokens(for: raw, floor: 512),
            timeout: 30,
            onChunk: onPartial
        )
    }

    private func runQuickModel(raw: String, scene: PolishScene) async throws -> String {
        try await client.chat(
            model: config.quickModel,
            messages: [
                .init(role: "system", content: "你是低延迟语音输入清洗模型，输出简洁、准确、无解释。"),
                .init(role: "user", content: PolishPrompt.quickClean(raw: raw, scene: scene))
            ],
            temperature: 0.2,
            maxTokens: maxTokens(for: raw, floor: 400),
            timeout: 25
        )
    }

    private func runProModel(
        raw: String,
        quick: String,
        scene: PolishScene,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> String {
        try await client.chat(
            model: safeProModel(),
            messages: [
                .init(role: "system", content: "你是 说说风格的高级语音内容整理模型，擅长理解大段口述并输出结构清晰的最终文本。"),
                .init(role: "user", content: PolishPrompt.proRewrite(raw: raw, quickCleaned: quick, scene: scene))
            ],
            temperature: 0.35,
            maxTokens: maxTokens(for: raw, floor: 512),
            timeout: 60,
            onChunk: onPartial
        )
    }

    /// 根据输入长度估算输出 token 上限，防止模型拖长拖慢；中文按 ~1.5 字/token 粗估。
    private func maxTokens(for input: String, floor: Int) -> Int {
        let estimated = Int(Double(input.count) * 1.8)
        return min(2048, max(floor, estimated))
    }

    private func shouldUseProModel(raw: String, quick: String, scene: PolishScene) -> Bool {
        switch config.pipelineMode {
        case .fast:
            return false
        case .advanced:
            return true
        case .smart:
            return isComplex(raw: raw, quick: quick, scene: scene)
        }
    }

    private func isComplex(raw: String, quick: String, scene: PolishScene) -> Bool {
        if scene == .email || scene == .notes { return true }
        if raw.count >= 180 || quick.count >= 160 { return true }
        if PolishTextPostProcessor.hasObviousDuplication(raw) || PolishTextPostProcessor.hasObviousDuplication(quick) {
            return true
        }

        let complexityMarkers = ["总结", "整理", "归纳", "邮件", "要点", "步骤", "计划", "方案", "帮我回复"]
        return complexityMarkers.contains { raw.contains($0) || quick.contains($0) }
    }

    private func safeProModel() -> String {
        let base = config.baseURL.lowercased()
        let pro = config.proModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.contains("api.openai.com"), pro.contains("deepseek") || pro.contains("qwen") || pro.contains("gemini") || pro.contains("mimo") {
            return config.quickModel
        }
        return pro.isEmpty ? config.quickModel : pro
    }

    private var hostDescription: String {
        URL(string: config.baseURL)?.host ?? config.baseURL
    }
}
