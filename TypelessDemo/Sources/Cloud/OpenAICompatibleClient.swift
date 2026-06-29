import Foundation

/// 最小 OpenAI-compatible Chat Completions client。
/// 兼容 OpenAI、DeepSeek、Groq、OpenRouter、Ollama 以及提供兼容端点的国内模型网关。
/// 默认走流式（stream:true）以尽早拿到首字、降低感知延迟；若服务商不返回 SSE 则自动回退整包解析。
final class OpenAICompatibleClient {
    struct Message: Codable {
        let role: String
        let content: String
    }

    private struct ChatRequest: Codable {
        let model: String
        let temperature: Double
        let messages: [Message]
        let max_tokens: Int?
        let stream: Bool
        // DeepSeek 的思考模式开关。其他 OpenAI 兼容服务商会忽略未知字段，
        // 所以统一带在请求里不会破坏兼容性。
        let thinking: ThinkingConfig?
    }

    private struct ThinkingConfig: Codable {
        let type: String
    }

    private struct ChatResponse: Codable {
        struct Choice: Codable {
            struct ResponseMessage: Codable {
                let content: String
            }

            let message: ResponseMessage
        }

        let choices: [Choice]
    }

    private struct StreamChunk: Codable {
        struct Choice: Codable {
            struct Delta: Codable {
                // 普通模型把答案放这里
                let content: String?
                // DeepSeek 推理模型把思考放这里，最终答案才进 content
                let reasoning_content: String?
            }
            let delta: Delta
        }
        let choices: [Choice]
    }

    private let baseURL: String
    private let apiKey: String
    private let session: URLSession

    init(baseURL: String, apiKey: String, session: URLSession = .shared) {
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    /// 预热 LLM 连接：发一个最小请求，让 URLSession 建立 TLS + HTTP/2 流并放入连接池，
    /// 后续真正的 polish 调用直接复用，省掉 200–500ms 的 TLS 握手。
    /// 设计要点：
    /// - 不抛错，调用方无需 try：失败静默吞，预热不应影响主流程。
    /// - 不读响应体，HTTP 头返回就 cancel：保留连接的同时把 token 成本压到最低。
    /// - 超时设短（5s）：握手成功就够；服务端慢也不要拖到录音之后。
    func warmUp(model: String) async {
        guard !apiKey.isEmpty,
              let url = URL(string: endpointURL()) else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(to: &request)
        request.httpBody = try? JSONEncoder().encode(
            ChatRequest(
                model: model,
                temperature: 0,
                messages: [Message(role: "user", content: ".")],
                max_tokens: 1,
                stream: false,
                thinking: ThinkingConfig(type: "disabled")
            )
        )

        do {
            // 拿到响应头就立刻丢弃 body 流，连接保留在连接池里供后续复用。
            let (bytes, _) = try await session.bytes(for: request)
            bytes.task.cancel()
        } catch {
            // 静默吞错。预热失败不影响录音；真正调用时会按常规路径报错。
        }
    }

    /// 一次 chat completions 调用。
    /// - 默认流式：边生成边读 SSE `delta.content`，累计后返回完整文本。
    /// - `maxTokens` 限制输出长度，防止模型拖长拖慢。
    /// - `disableThinking`：针对 DeepSeek-v4 等默认开启思考的模型，传 true 关闭思考，
    ///   既加速又避免只返回 reasoning_content 没有 content 的问题。
    /// - `onChunk`：流式响应中每收到一段 `delta.content` 时回调累计文本，让外层
    ///   边收边把部分结果推到 App Group / UI。若服务端没有走 SSE（整包返回），不触发。
    func chat(
        model: String,
        messages: [Message],
        temperature: Double,
        maxTokens: Int? = nil,
        disableThinking: Bool = true,
        timeout: TimeInterval = 45,
        onChunk: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        guard !apiKey.isEmpty else {
            throw PolisherError.unavailable("未配置云端 API Key")
        }
        guard let url = URL(string: endpointURL()) else {
            throw PolisherError.unavailable("Base URL 无效")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // 流式响应需要逐行读取，显式要求 SSE。
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request)
        request.httpBody = try JSONEncoder().encode(
            ChatRequest(
                model: model,
                temperature: temperature,
                messages: messages,
                max_tokens: maxTokens,
                stream: true,
                thinking: disableThinking ? ThinkingConfig(type: "disabled") : nil
            )
        )

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PolisherError.failed("云端模型无响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let bodyData = try await collectData(from: bytes)
            let body = String(data: bodyData, encoding: .utf8) ?? "无响应正文"
            throw PolisherError.failed(normalizedErrorMessage(statusCode: http.statusCode, body: body))
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.contains("text/event-stream") || contentType.contains("stream") {
            return try await parseStream(bytes: bytes, onChunk: onChunk)
        }

        // 服务商忽略了 stream:true，返回整包 JSON。
        let bodyData = try await collectData(from: bytes)
        return try decodeFull(body: bodyData)
    }

    private func parseStream(
        bytes: URLSession.AsyncBytes,
        onChunk: (@Sendable (String) -> Void)?
    ) async throws -> String {
        var content = ""
        var reasoning = ""
        var rawLineCount = 0
        var dataLineCount = 0

        for try await line in bytes.lines {
            rawLineCount += 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty { continue }
            if payload == "[DONE]" { break }
            dataLineCount += 1
            guard let data = payload.data(using: .utf8) else { continue }
            if let chunk = try? JSONDecoder().decode(StreamChunk.self, from: data),
               let delta = chunk.choices.first?.delta {
                if let c = delta.content, !c.isEmpty {
                    content += c
                    onChunk?(content)
                }
                if let r = delta.reasoning_content { reasoning += r }
            }
        }

        let result = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.isEmpty {
            ShuoshuoSharedStore.appendDebugLog("llm stream empty content rawLines=\(rawLineCount) dataLines=\(dataLineCount) reasoningChars=\(reasoning.count)")
            // 推理模型若只回了思考、答案为空，给出可定位的报错而不是泛泛的"为空"
            if !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw PolisherError.failed("云端模型只返回了思考内容没有最终答案（reasoning \(reasoning.count) 字，content 为空），可尝试换非推理模型或在 prompt 里要求直接输出。")
            }
            throw PolisherError.failed("云端模型流式响应为空（rawLines=\(rawLineCount) dataLines=\(dataLineCount)）")
        }
        return result
    }

    private func decodeFull(body: Data) throws -> String {
        do {
            let decoded = try JSONDecoder().decode(ChatResponse.self, from: body)
            guard let content = decoded.choices.first?.message.content else {
                throw PolisherError.failed("云端模型响应为空")
            }
            return content.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch let error as PolisherError {
            throw error
        } catch {
            throw PolisherError.failed("云端模型响应解析失败：\(error.localizedDescription)")
        }
    }

    private func collectData(from bytes: URLSession.AsyncBytes) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
        }
        return data
    }

    private func applyAuthHeaders(to request: inout URLRequest) {
        if baseURL.lowercased().contains("xiaomimimo.com") {
            request.setValue(apiKey, forHTTPHeaderField: "api-key")
        } else {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
    }

    private func normalizedErrorMessage(statusCode: Int, body: String) -> String {
        if statusCode == 401, baseURL.lowercased().contains("xiaomimimo.com") {
            return "MiMo API Key 无效，或当前 Base URL 与该 Key 所属区域/套餐不匹配。请直接使用你在服务商后台可用的完整 OpenAI 兼容地址，例如 /v1 或 /v1/chat/completions。"
        }
        if statusCode == 404 || body.contains("404_NOT_FOUND") {
            return "云端模型不存在或当前账号未开通：请检查 Base URL 与模型名是否属于同一服务商。"
        }
        return "云端模型 HTTP \(statusCode)：\(body)"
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
