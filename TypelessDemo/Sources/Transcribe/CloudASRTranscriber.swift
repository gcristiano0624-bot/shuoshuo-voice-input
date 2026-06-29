import Foundation

/// 云端 ASR 转写器。
/// 第一版支持 OpenAI-compatible `/audio/transcriptions` 协议。
final class CloudASRTranscriber: Transcriber {
    let displayName: String

    private let model: SpeechRecognitionModel
    private let client: OpenAICompatibleASRClient

    init(model: SpeechRecognitionModel, baseURL: String, apiKey: String) {
        self.model = model
        self.client = OpenAICompatibleASRClient(baseURL: baseURL, apiKey: apiKey)
        self.displayName = "云端 ASR (\(model.rawValue))"
    }

    func transcribe(fileURL: URL, locale: String) async throws -> String {
        guard model.isOpenAICompatibleASR else {
            throw TranscriberError.unavailable("\(model.rawValue) 需要专用协议，当前版本尚未接入")
        }
        return try await client.transcribe(
            fileURL: fileURL,
            model: model.asrModelID,
            language: locale
        )
    }
}
