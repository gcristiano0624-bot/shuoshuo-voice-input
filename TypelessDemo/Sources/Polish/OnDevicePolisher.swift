import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// 端侧润色实现。
/// - iOS 26+ 且设备支持 Apple Intelligence 时，使用系统自带端侧 LLM（FoundationModels），完全本地、零成本。
/// - 否则自动降级为 RuleBasedPolisher（纯规则清理），保证 Demo 在任何设备/模拟器上都能产出结果。
final class OnDevicePolisher: Polisher {
    let displayName = "端侧 (Apple Intelligence / 规则降级)"

    private let fallback = RuleBasedPolisher()

    func polish(rawTranscript: String, scene: PolishScene) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                do {
                    let session = LanguageModelSession()
                    let prompt = PolishPrompt.build(raw: rawTranscript, scene: scene)
                    let response = try await session.respond(to: prompt)
                    let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty {
                        return try await fallback.polish(rawTranscript: rawTranscript, scene: scene)
                    }
                    return PolishTextPostProcessor.finalize(text, rawFallback: rawTranscript, scene: scene)
                } catch {
                    // 端侧模型出错时降级，不打断用户体验
                    return try await fallback.polish(rawTranscript: rawTranscript, scene: scene)
                }
            default:
                break
            }
        }
        #endif
        return try await fallback.polish(rawTranscript: rawTranscript, scene: scene)
    }
}

/// 无 LLM 时的规则清理兜底：去填充词、压缩重复空白、基础断句。
/// 不能替代 LLM 的"归纳理解"，仅保证流程闭环、有可见产出。
final class RuleBasedPolisher: Polisher {
    let displayName = "规则清理 (兜底)"

    func polish(rawTranscript: String, scene: PolishScene) async throws -> String {
        PolishTextPostProcessor.finalize(rawTranscript, rawFallback: rawTranscript, scene: scene)
    }
}
