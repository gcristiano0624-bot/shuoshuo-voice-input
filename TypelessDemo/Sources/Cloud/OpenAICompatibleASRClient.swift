import Foundation

/// OpenAI-compatible 音频转写客户端。
/// 使用 multipart/form-data 调用 `{baseURL}/audio/transcriptions`，适配 OpenAI Whisper、Groq Whisper 等兼容服务。
final class OpenAICompatibleASRClient {
    private let baseURL: String
    private let apiKey: String
    private let session: URLSession

    init(baseURL: String, apiKey: String, session: URLSession = .shared) {
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    func transcribe(fileURL: URL, model: String, language: String?, timeout: TimeInterval = 60) async throws -> String {
        guard !apiKey.isEmpty else {
            throw TranscriberError.unavailable("未配置云端 ASR API Key")
        }
        guard let endpoint = URL(string: endpoint(path: "audio/transcriptions")) else {
            throw TranscriberError.unavailable("云端 ASR Base URL 无效")
        }
        let audioData = try Data(contentsOf: fileURL)
        let boundary = "Boundary-\(UUID().uuidString)"

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = multipartBody(
            boundary: boundary,
            fields: [
                "model": model,
                "response_format": "json"
            ].merging(languageField(language)) { current, _ in current },
            fileFieldName: "file",
            fileName: fileURL.lastPathComponent.isEmpty ? "recording.wav" : fileURL.lastPathComponent,
            mimeType: "audio/wav",
            fileData: audioData
        )

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranscriberError.failed("云端 ASR 无响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "无响应正文"
            throw TranscriberError.failed("云端 ASR HTTP \(http.statusCode)：\(body)")
        }

        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let text = json["text"] as? String
        else {
            throw TranscriberError.failed("云端 ASR 响应解析失败")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func endpoint(path: String) -> String {
        if baseURL.hasSuffix("/") {
            return baseURL + path
        }
        return baseURL + "/" + path
    }

    private func languageField(_ locale: String?) -> [String: String] {
        guard let locale, !locale.isEmpty else { return [:] }
        // OpenAI-compatible ASR 通常接受 ISO 639-1，如 zh/en/ja。
        return ["language": String(locale.prefix(2))]
    }

    private func multipartBody(
        boundary: String,
        fields: [String: String],
        fileFieldName: String,
        fileName: String,
        mimeType: String,
        fileData: Data
    ) -> Data {
        var body = Data()
        let lineBreak = "\r\n"

        for (name, value) in fields {
            body.appendString("--\(boundary)\(lineBreak)")
            body.appendString("Content-Disposition: form-data; name=\"\(name)\"\(lineBreak + lineBreak)")
            body.appendString("\(value)\(lineBreak)")
        }

        body.appendString("--\(boundary)\(lineBreak)")
        body.appendString("Content-Disposition: form-data; name=\"\(fileFieldName)\"; filename=\"\(fileName)\"\(lineBreak)")
        body.appendString("Content-Type: \(mimeType)\(lineBreak + lineBreak)")
        body.append(fileData)
        body.appendString(lineBreak)
        body.appendString("--\(boundary)--\(lineBreak)")
        return body
    }
}

private extension Data {
    mutating func appendString(_ value: String) {
        if let data = value.data(using: .utf8) {
            append(data)
        }
    }
}
