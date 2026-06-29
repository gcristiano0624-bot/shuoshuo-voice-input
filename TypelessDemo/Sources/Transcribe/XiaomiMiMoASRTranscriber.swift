import Foundation

struct XiaomiMiMoASRConfig: Equatable {
    var baseURL: String
    var apiKey: String
    var model: String
    var language: ASRLanguage
}

final class XiaomiMiMoASRTranscriber: Transcriber {
    let displayName = "小米 MiMo-V2.5-ASR"

    private let client: XiaomiMiMoASRClient
    private let config: XiaomiMiMoASRConfig

    init(config: XiaomiMiMoASRConfig) {
        self.config = config
        self.client = XiaomiMiMoASRClient(baseURL: config.baseURL, apiKey: config.apiKey)
    }

    func transcribe(fileURL: URL, locale: String) async throws -> String {
        try await client.transcribe(
            fileURL: fileURL,
            model: config.model,
            language: config.language
        )
    }
}

final class XiaomiMiMoASRClient {
    private let baseURL: String
    private let apiKey: String
    private let session: URLSession

    init(baseURL: String, apiKey: String, session: URLSession = .shared) {
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    func transcribe(fileURL: URL, model: String, language: ASRLanguage, timeout: TimeInterval = 90) async throws -> String {
        guard !apiKey.isEmpty else {
            throw TranscriberError.unavailable("未配置小米 MiMo API Key")
        }
        guard let endpoint = URL(string: endpointURL()) else {
            throw TranscriberError.unavailable("小米 MiMo Base URL 无效")
        }

        let audioData = try Data(contentsOf: fileURL)
        let audioURL = "data:audio/wav;base64,\(audioData.base64EncodedString())"
        let payload = MiMoASRRequest(
            model: model,
            messages: [
                .init(
                    role: "user",
                    content: [
                        .init(type: "input_audio", inputAudio: .init(data: audioURL))
                    ]
                )
            ],
            asrOptions: .init(language: language.rawValue)
        )

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(apiKey, forHTTPHeaderField: "api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranscriberError.failed("小米 MiMo ASR 无响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "无响应正文"
            throw TranscriberError.failed("小米 MiMo ASR HTTP \(http.statusCode)：\(body)")
        }

        let decoded = try JSONDecoder().decode(MiMoASRResponse.self, from: data)
        guard let text = decoded.bestText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw TranscriberError.failed("小米 MiMo ASR 响应中没有可用文本")
        }
        return text
    }

    private func endpointURL() -> String {
        let normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.lowercased().hasSuffix("/chat/completions") {
            return normalized
        }
        if normalized.hasSuffix("/") {
            return normalized + "chat/completions"
        }
        return normalized + "/chat/completions"
    }
}

private struct MiMoASRRequest: Encodable {
    var model: String
    var messages: [Message]
    var asrOptions: ASROptions

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case asrOptions = "asr_options"
    }

    struct Message: Encodable {
        var role: String
        var content: [Content]
    }

    struct Content: Encodable {
        var type: String
        var inputAudio: InputAudio

        enum CodingKeys: String, CodingKey {
            case type
            case inputAudio = "input_audio"
        }
    }

    struct InputAudio: Encodable {
        var data: String
    }

    struct ASROptions: Encodable {
        var language: String
    }
}

private struct MiMoASRResponse: Decodable {
    var choices: [Choice]

    var bestText: String? {
        choices.compactMap { choice in
            choice.message.content ?? choice.message.reasoningContent
        }.first
    }

    struct Choice: Decodable {
        var message: Message
    }

    struct Message: Decodable {
        var content: String?
        var reasoningContent: String?

        enum CodingKeys: String, CodingKey {
            case content
            case reasoningContent = "reasoning_content"
        }
    }
}
