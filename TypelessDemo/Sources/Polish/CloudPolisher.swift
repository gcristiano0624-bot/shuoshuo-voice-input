import Foundation

/// 云端润色实现：调用 OpenAI 兼容的 Chat Completions 接口（用户自带 API Key / BYOK）。
/// 兼容 OpenAI、DeepSeek、Groq、Gemini(OpenAI 兼容端点)、本地 Ollama 等。
/// 注意：开启云端意味着原始文本会发送到所配置的服务商，敏感内容请使用端侧模式。
final class CloudPolisher: Polisher {
    let displayName = "云端 (OpenAI 兼容 API)"

    struct Config {
        var baseURL: String      // 例如 https://api.openai.com/v1
        var apiKey: String
        var model: String        // 例如 gpt-4o-mini / deepseek-chat / gemini-2.5-flash
    }

    private let config: Config

    init(config: Config) {
        self.config = config
    }

    func polish(rawTranscript: String, scene: PolishScene) async throws -> String {
        guard !config.apiKey.isEmpty else {
            throw PolisherError.unavailable("未配置云端 API Key")
        }
        guard let url = URL(string: endpointURL()) else {
            throw PolisherError.unavailable("Base URL 无效")
        }

        let preparedRaw = PolishTextPostProcessor.prepareForModel(rawTranscript)
        let prompt = PolishPrompt.build(raw: preparedRaw, scene: scene)
        let body: [String: Any] = [
            "model": config.model,
            "temperature": 0.3,
            "messages": [
                ["role": "system", "content": "你是专业的中文语音文本整理助手。"],
                ["role": "user", "content": prompt]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PolisherError.failed("无响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "状态码 \(http.statusCode)"
            throw PolisherError.failed("HTTP \(http.statusCode)：\(msg)")
        }

        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = json["choices"] as? [[String: Any]],
            let first = choices.first,
            let message = first["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            throw PolisherError.failed("响应解析失败")
        }
        return PolishTextPostProcessor.finalize(content, rawFallback: rawTranscript, scene: scene)
    }

    private func endpointURL() -> String {
        let normalized = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.lowercased().hasSuffix("/chat/completions") {
            return normalized
        }
        if normalized.hasSuffix("/") {
            return normalized + "chat/completions"
        }
        return normalized + "/chat/completions"
    }

    private func applyAuthHeaders(to request: inout URLRequest) {
        if config.baseURL.lowercased().contains("xiaomimimo.com") {
            request.setValue(config.apiKey, forHTTPHeaderField: "api-key")
        } else {
            request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }
    }
}
