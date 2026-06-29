import Foundation

#if canImport(WhisperKit)
import WhisperKit

/// 基于 WhisperKit 的生产级端侧转写。
/// 启用方式：在 project.yml 中取消 WhisperKit package 与 dependency 的注释，
/// 重新运行 `xcodegen generate`，本文件即自动参与编译。
final class WhisperKitTranscriber: Transcriber {
    let displayName = "WhisperKit 端侧 (Whisper)"

    private var pipe: WhisperKit?
    private let modelName: String

    /// modelName 例如 "openai_whisper-large-v3-v20240930_626MB"（中文建议用 large 系列以保证准确率）。
    init(modelName: String = "openai_whisper-base") {
        self.modelName = modelName
    }

    private func ensureLoaded() async throws {
        if pipe != nil { return }
        do {
            let config = WhisperKitConfig(model: modelName)
            pipe = try await WhisperKit(config)
        } catch {
            throw TranscriberError.unavailable("WhisperKit 模型加载失败：\(error.localizedDescription)")
        }
    }

    func transcribe(fileURL: URL, locale: String) async throws -> String {
        try await ensureLoaded()
        guard let pipe else { throw TranscriberError.unavailable("WhisperKit 未初始化") }
        do {
            let lang = String(locale.prefix(2))   // zh-CN -> zh
            let options = DecodingOptions(language: lang)
            let results = try await pipe.transcribe(audioPath: fileURL.path, decodeOptions: options)
            return results.map { $0.text }.joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            throw TranscriberError.failed(error.localizedDescription)
        }
    }
}
#endif
