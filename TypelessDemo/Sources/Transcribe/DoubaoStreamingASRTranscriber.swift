import Foundation

struct DoubaoStreamingASRConfig: Equatable {
    var apiKey: String
    var authMode: DoubaoAuthMode
    var appID: String
    var accessToken: String
    var mode: DoubaoASRMode
    var resourceID: String
    var language: ASRLanguage
    var enableDDC: Bool
    var hotwordTableName: String

    var endpoint: String {
        mode.endpoint
    }
}

/// 豆包流式语音识别入口。
/// 通过火山引擎 WebSocket 二进制协议发送 16kHz mono PCM 音频包，并解析返回文本。
///
/// 两种使用方式：
/// 1. 真流式（推荐，P0 路径）：录音开始前 `startSession`、tap 回调里同步 `appendPCM`、停止时 `finish` 拿文本。
/// 2. 文件兜底（recovery 重试 + 单元测试）：`transcribe(fileURL:)` 内部走 startSession → 切片 → finish。
final class DoubaoStreamingASRTranscriber: StreamingTranscriber {
    let displayName = "豆包流式语音识别 2.0"

    private let config: DoubaoStreamingASRConfig
    private let session: URLSession
    private let stateLock = NSLock()
    private var currentSession: ActiveSession?

    init(config: DoubaoStreamingASRConfig, session: URLSession? = nil) {
        self.config = config
        if let session {
            self.session = session
        } else {
            // 底层请求超时：键盘扩展被 iOS 挂起时 Task.sleep 协程不调度，withTimeout 会失效。
            // 通过 URLSessionConfiguration.timeoutIntervalForRequest 让卡死的 receive() 在恢复后
            // 立刻报 URLError.timedOut，比依赖 Swift 协程计时器更可靠。设 20s，短于 finish() 的 30s 兜底。
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 60
            cfg.waitsForConnectivity = false
            self.session = URLSession(configuration: cfg)
        }
    }

    deinit {
        // 析构时不再调 cancelSession（涉及 Task / NSLock 在 deinit 隔离规则严格），
        // 业务侧保证在 finish/cancel 后才丢弃 transcriber。
    }

    // MARK: - StreamingTranscriber

    /// 建 WebSocket，立刻发布 currentSession（让 appendPCM 在 TLS 握手期间就能 buffer 音频），
    /// fullClientRequest + audio packets 由 sendTask 顺序发送，由 URLSession 内部排队等握手完成。
    /// **不再 await TLS 握手**——startSession 返回得非常快（< 1ms），UI 可以立刻进入 .recording 状态。
    /// 连接失败/超时会通过 sendTask / receiveTask 在 finish() 阶段抛出。
    func startSession(locale _: String) async throws {
        cancelSession()
        try validateCredentials()
        guard let endpoint = URL(string: config.endpoint) else {
            throw TranscriberError.unavailable("豆包 WebSocket 地址无效：\(config.endpoint)")
        }

        var request = URLRequest(url: endpoint)
        applyHeaders(to: &request)
        let task = session.webSocketTask(with: request)
        task.resume()

        let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .unbounded)
        let fullClientPayload = try makeFullClientRequest(sequence: 1)

        let sendTask = Task<Void, Error> { [task] in
            // 第一帧：fullClientRequest。URLSessionWebSocketTask.send 会在内部等握手完成再发。
            try await task.send(.data(fullClientPayload))
            var sequence: Int32 = 2
            for await chunk in stream {
                if Task.isCancelled { return }
                try await task.send(.data(DoubaoBinaryFrame.audioPacket(payload: chunk, sequence: sequence)))
                sequence &+= 1
            }
            if Task.isCancelled { return }
            // stream 自然结束 → 发空 payload + 负 sequence 通知 server 录音结束。
            try await task.send(.data(DoubaoBinaryFrame.audioPacket(payload: Data(), sequence: -sequence)))
        }

        let receiveTask = Task<String, Error> { [task] in
            var latestText = ""
            var frameCount = 0
            var consecutiveBadFrames = 0
            let maxConsecutiveBadFrames = 20
            while !Task.isCancelled {
                let message = try await task.receive()
                frameCount += 1
                switch message {
                case .data(let data):
                    let frame = try DoubaoBinaryFrame.parse(data)
                    let payloadPreview = String(data: frame.payload.prefix(300), encoding: .utf8)
                        ?? "<binary \(frame.payload.count)B>"
                    let extractedText = DoubaoResponseTextExtractor.extractText(from: frame.payload)
                    let shouldLogFrame = frameCount <= 3 ||
                        frameCount.isMultiple(of: 20) ||
                        frame.isFinal ||
                        frame.messageType == .error ||
                        !(extractedText?.isEmpty ?? true)
                    if shouldLogFrame {
                        ShuoshuoSharedStore.appendDebugLog(
                            "doubao asr frame#\(frameCount) type=\(frame.messageType) flags=\(frame.flags) " +
                            "seq=\(frame.sequence ?? -1) isFinal=\(frame.isFinal) payload=\(payloadPreview)"
                        )
                    }
                    if frame.messageType == .error {
                        let detail = String(data: frame.payload, encoding: .utf8) ?? "未知错误"
                        throw TranscriberError.failed("豆包 ASR 服务端错误：\(detail)")
                    }
                    // 帧解析熔断：连续 maxConsecutiveBadFrames 帧返回非 JSON payload（二进制乱码），
                    // 说明服务端会话异常（响应帧布局错位 / 半死状态）。主动抛错走文件兜底，避免���等 final 帧。
                    if !DoubaoResponseTextExtractor.isParseablePayload(from: frame.payload) {
                        consecutiveBadFrames += 1
                        if consecutiveBadFrames >= maxConsecutiveBadFrames {
                            throw TranscriberError.failed(
                                "豆包 ASR 连续 \(consecutiveBadFrames) 帧返回非 JSON 响应，疑似服务端会话异常"
                            )
                        }
                        continue
                    }
                    consecutiveBadFrames = 0
                    if let text = extractedText, !text.isEmpty {
                        latestText = text
                    }
                    if frame.isFinal {
                        ShuoshuoSharedStore.appendDebugLog(
                            "doubao asr final reached frames=\(frameCount) textChars=\(latestText.count)"
                        )
                        return latestText
                    }
                case .string(let string):
                    if let text = DoubaoResponseTextExtractor.extractText(from: Data(string.utf8)) {
                        latestText = text
                    }
                    ShuoshuoSharedStore.appendDebugLog(
                        "doubao asr string frame#\(frameCount) len=\(string.count)"
                    )
                @unknown default:
                    continue
                }
            }
            throw CancellationError()
        }

        stateLock.lock()
        currentSession = ActiveSession(
            task: task,
            continuation: continuation,
            sendTask: sendTask,
            receiveTask: receiveTask
        )
        stateLock.unlock()

        ShuoshuoSharedStore.appendDebugLog("doubao asr session started endpoint=\(endpoint.absoluteString)")
    }

    /// 同步、线程安全、非阻塞。在 audio tap 线程上调用。
    func appendPCM(_ pcm: Data) {
        guard !pcm.isEmpty else { return }
        stateLock.lock()
        let cont = currentSession?.continuation
        stateLock.unlock()
        cont?.yield(pcm)
    }

    /// 关 stream → 等 send drain → 等 final 帧。30s 总超时。
    func finish() async throws -> String {
        stateLock.lock()
        let session = currentSession
        currentSession = nil
        stateLock.unlock()

        guard let session else {
            throw TranscriberError.failed("豆包 ASR 会话未启动")
        }

        session.continuation.finish()

        do {
            try await withFinishTimeout(seconds: 15) {
                try await session.sendTask.value
            }
            let text = try await withFinishTimeout(seconds: 30) {
                try await session.receiveTask.value
            }
            session.task.cancel(with: .normalClosure, reason: nil)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw TranscriberError.failed("豆包 ASR 没有返回有效文本")
            }
            return text
        } catch {
            session.sendTask.cancel()
            session.receiveTask.cancel()
            session.task.cancel(with: .normalClosure, reason: nil)
            throw error
        }
    }

    /// 幂等，任何阶段都可安全调用。
    func cancelSession() {
        stateLock.lock()
        let session = currentSession
        currentSession = nil
        stateLock.unlock()
        guard let session else { return }
        session.continuation.finish()
        session.sendTask.cancel()
        session.receiveTask.cancel()
        session.task.cancel(with: .normalClosure, reason: nil)
    }

    // MARK: - 文件兜底路径（recovery + 单元测试）

    func transcribe(fileURL: URL, locale: String) async throws -> String {
        cancelSession()
        try await startSession(locale: locale)

        let pcmAudio = try PCM16MonoWAV.readPCMData(from: fileURL)
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? -1
        ShuoshuoSharedStore.appendDebugLog("doubao asr file fallback fileBytes=\(fileSize) pcmBytes=\(pcmAudio.count)")
        guard !pcmAudio.isEmpty else {
            cancelSession()
            throw TranscriberError.failed("录音文件为空（文件 \(fileSize) 字节，PCM 0 字节）")
        }

        let chunkSize = 6_400 // 16kHz * 16bit * 1ch * 200ms
        var offset = 0
        while offset < pcmAudio.count {
            let end = min(offset + chunkSize, pcmAudio.count)
            appendPCM(pcmAudio.subdata(in: offset..<end))
            offset = end
        }

        return try await finish()
    }

    // MARK: - 内部辅助

    private struct ActiveSession: @unchecked Sendable {
        let task: URLSessionWebSocketTask
        let continuation: AsyncStream<Data>.Continuation
        let sendTask: Task<Void, Error>
        let receiveTask: Task<String, Error>
    }

    private func validateCredentials() throws {
        switch config.authMode {
        case .appIDAndAccessToken:
            guard !config.appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !config.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TranscriberError.unavailable("未配置豆包 App ID 或 Access Token")
            }
        case .apiKey:
            guard !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TranscriberError.unavailable("未配置豆包 X-Api-Key")
            }
        }
    }

    private func applyHeaders(to request: inout URLRequest) {
        let requestID = UUID().uuidString
        switch config.authMode {
        case .appIDAndAccessToken:
            request.setValue(config.appID, forHTTPHeaderField: "X-Api-App-Key")
            request.setValue(config.accessToken, forHTTPHeaderField: "X-Api-Access-Key")
        case .apiKey:
            request.setValue(config.apiKey, forHTTPHeaderField: "X-Api-Key")
        }
        request.setValue(config.resourceID, forHTTPHeaderField: "X-Api-Resource-Id")
        request.setValue(requestID, forHTTPHeaderField: "X-Api-Request-Id")
        request.setValue(requestID, forHTTPHeaderField: "X-Api-Connect-Id")
        request.setValue("-1", forHTTPHeaderField: "X-Api-Sequence")
    }

    private func makeFullClientRequest(sequence: Int32) throws -> Data {
        var request: [String: Any] = [
            "user": [
                "uid": "shuoshuo-ios",
                "platform": "iOS",
                "app_version": "0.1"
            ],
            "audio": [
                "format": "pcm",
                "codec": "raw",
                "rate": 16_000,
                "bits": 16,
                "channel": 1
            ],
            "request": [
                "model_name": config.asrModelName,
                "enable_itn": true,
                "enable_punc": true,
                "enable_ddc": config.enableDDC,
                "result_type": "full",
                "show_utterances": true
            ]
        ]

        if let language = config.doubaoLanguageValue {
            var audio = request["audio"] as? [String: Any] ?? [:]
            audio["language"] = language
            request["audio"] = audio
        }

        // 热词表：通过火山引擎控制台上传词表文件，每个请求引用一张词表。
        // 个人词典的热词通过 LLM Polish 层 prompt 注入做兜底（见 PolishPrompt）。
        if !config.hotwordTableName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var requestPayload = request["request"] as? [String: Any] ?? [:]
            requestPayload["corpus"] = [
                "boosting_table_name": config.hotwordTableName
            ]
            request["request"] = requestPayload
        }

        let payload = try JSONSerialization.data(withJSONObject: request)
        return DoubaoBinaryFrame.fullClientRequest(payload: payload, sequence: sequence)
    }

    private func withConnectTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @Sendable @escaping () async throws -> T
    ) async throws -> T {
        try await withTimeout(seconds: seconds, label: "连接超时", operation: operation)
    }

    private func withFinishTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @Sendable @escaping () async throws -> T
    ) async throws -> T {
        try await withTimeout(seconds: seconds, label: "等待结果超时", operation: operation)
    }

    private func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        label: String,
        operation: @Sendable @escaping () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw TranscriberError.failed("豆包 ASR \(label)")
            }
            guard let value = try await group.next() else {
                throw TranscriberError.failed("豆包 ASR 无响应")
            }
            group.cancelAll()
            return value
        }
    }
}

private extension DoubaoStreamingASRConfig {
    var asrModelName: String {
        "bigmodel"
    }

    var doubaoLanguageValue: String? {
        switch language {
        case .auto:
            return nil
        case .zh:
            return "zh-CN"
        case .en:
            return "en-US"
        }
    }
}

private enum DoubaoMessageType: UInt8 {
    case fullClientRequest = 0x1
    case audioOnlyRequest = 0x2
    case fullServerResponse = 0x9
    case error = 0xF
}

private enum DoubaoBinaryFrame {
    struct Parsed {
        var messageType: DoubaoMessageType
        var flags: UInt8
        var sequence: Int32?
        var payload: Data

        var isFinal: Bool {
            if let sequence, sequence < 0 { return true }
            return flags == 0x2 || flags == 0x3
        }
    }

    static func fullClientRequest(payload: Data, sequence: Int32) -> Data {
        var data = Data([0x11, 0x11, 0x10, 0x00])
        data.appendInt32BE(sequence)
        data.appendUInt32BE(UInt32(payload.count))
        data.append(payload)
        return data
    }

    static func audioPacket(payload: Data, sequence: Int32) -> Data {
        let flags: UInt8 = sequence < 0 ? 0x3 : 0x1
        var data = Data([0x11, 0x20 | flags, 0x00, 0x00])
        data.appendInt32BE(sequence)
        data.appendUInt32BE(UInt32(payload.count))
        data.append(payload)
        return data
    }

    static func parse(_ data: Data) throws -> Parsed {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else {
            throw TranscriberError.failed("豆包 ASR 响应包过短")
        }

        let headerSize = Int(bytes[0] & 0x0F) * 4
        guard headerSize >= 4, bytes.count >= headerSize + 4 else {
            throw TranscriberError.failed("豆包 ASR 响应 Header 无效")
        }

        let typeValue = bytes[1] >> 4
        let flags = bytes[1] & 0x0F
        guard let messageType = DoubaoMessageType(rawValue: typeValue) else {
            throw TranscriberError.failed("豆包 ASR 未知消息类型：\(typeValue)")
        }

        let serialization = bytes[2] >> 4
        let compression = bytes[2] & 0x0F
        guard serialization == 0 || serialization == 1 else {
            throw TranscriberError.failed("豆包 ASR 不支持的序列化方式：\(serialization)")
        }
        guard compression == 0 else {
            throw TranscriberError.failed("豆包 ASR 返回了压缩 payload，当前客户端尚未启用解压")
        }

        if messageType == .error {
            return try parseError(bytes: bytes, headerSize: headerSize, flags: flags)
        }

        return try parseServerResponse(bytes: bytes, headerSize: headerSize, flags: flags, messageType: messageType)
    }

    private static func parseServerResponse(
        bytes: [UInt8],
        headerSize: Int,
        flags: UInt8,
        messageType: DoubaoMessageType
    ) throws -> Parsed {
        let candidateOffsets = responseCandidateOffsets(headerSize: headerSize, flags: flags)
        for candidate in candidateOffsets where bytes.count >= candidate.payloadSizeOffset + 4 {
            let payloadSize = Int(bytes.readUInt32BE(at: candidate.payloadSizeOffset))
            let payloadStart = candidate.payloadSizeOffset + 4
            if payloadSize >= 0, bytes.count >= payloadStart + payloadSize {
                return .init(
                    messageType: messageType,
                    flags: flags,
                    sequence: candidate.sequence,
                    payload: Data(bytes[payloadStart..<(payloadStart + payloadSize)])
                )
            }
        }

        throw TranscriberError.failed(debugPayloadError(bytes: bytes, headerSize: headerSize, flags: flags))
    }

    private static func parseError(bytes: [UInt8], headerSize: Int, flags: UInt8) throws -> Parsed {
        let candidateOffsets = responseCandidateOffsets(headerSize: headerSize, flags: flags)
        for candidate in candidateOffsets where bytes.count >= candidate.payloadSizeOffset + 8 {
            let errorCode = bytes.readUInt32BE(at: candidate.payloadSizeOffset)
            let payloadSizeOffset = candidate.payloadSizeOffset + 4
            let payloadSize = Int(bytes.readUInt32BE(at: payloadSizeOffset))
            let payloadStart = payloadSizeOffset + 4
            if payloadSize >= 0, bytes.count >= payloadStart + payloadSize {
                let payload = Data(bytes[payloadStart..<(payloadStart + payloadSize)])
                let detail = String(data: payload, encoding: .utf8) ?? "未知错误"
                let enriched = Data("code=\(errorCode), \(detail)".utf8)
                return .init(messageType: .error, flags: flags, sequence: candidate.sequence, payload: enriched)
            }
        }

        throw TranscriberError.failed(debugPayloadError(bytes: bytes, headerSize: headerSize, flags: flags))
    }

    private struct ResponseOffsetCandidate {
        var sequence: Int32?
        var payloadSizeOffset: Int
    }

    private static func responseCandidateOffsets(headerSize: Int, flags: UInt8) -> [ResponseOffsetCandidate] {
        var candidates: [ResponseOffsetCandidate] = []
        if flags == 0x1 || flags == 0x2 || flags == 0x3 {
            candidates.append(.init(sequence: nil, payloadSizeOffset: headerSize + 4))
        }
        candidates.append(.init(sequence: nil, payloadSizeOffset: headerSize))
        return candidates
    }

    private static func debugPayloadError(bytes: [UInt8], headerSize: Int, flags: UInt8) -> String {
        let prefix = bytes.prefix(24).map { String(format: "%02X", $0) }.joined(separator: " ")
        return "豆包 ASR 响应 payload 不完整：bytes=\(bytes.count), headerSize=\(headerSize), flags=\(flags), prefix=\(prefix)"
    }
}

private enum PCM16MonoWAV {
    static func readPCMData(from url: URL) throws -> Data {
        let data = try Data(contentsOf: url)
        let bytes = [UInt8](data)
        guard bytes.count > 44 else {
            return data
        }
        var offset = 12
        while offset + 8 <= bytes.count {
            let chunkID = String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii)
            let chunkSize = Int(bytes.readUInt32LE(at: offset + 4))
            let payloadStart = offset + 8
            let payloadEnd = min(payloadStart + chunkSize, bytes.count)
            if chunkID == "data" {
                return Data(bytes[payloadStart..<payloadEnd])
            }
            offset = payloadStart + chunkSize + (chunkSize % 2)
        }
        return data
    }
}

private enum DoubaoResponseTextExtractor {
    static func extractText(from payload: Data) -> String? {
        guard !payload.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: payload) else {
            return nil
        }
        let texts = collectTexts(from: json)
        guard !texts.isEmpty else { return nil }
        return texts.joined(separator: "")
    }

    /// 区分"合法 JSON 但 text 为空"（流式 ASR 正常积累阶段）与"二进制乱码"（服务端帧异常）。
    /// 空 payload 视为可解析（控制帧/心跳），不参与熔断计数。
    static func isParseablePayload(from payload: Data) -> Bool {
        guard !payload.isEmpty else { return true }
        return (try? JSONSerialization.jsonObject(with: payload)) != nil
    }

    private static func collectTexts(from value: Any) -> [String] {
        if let dictionary = value as? [String: Any] {
            var texts: [String] = []
            if let text = dictionary["text"] as? String, !text.isEmpty {
                texts.append(text)
            }
            if let text = dictionary["result"] as? String, !text.isEmpty {
                texts.append(text)
            }
            for child in dictionary.values {
                texts.append(contentsOf: collectTexts(from: child))
            }
            return texts
        }
        if let array = value as? [Any] {
            return array.flatMap { collectTexts(from: $0) }
        }
        return []
    }
}

private extension Data {
    mutating func appendUInt32BE(_ value: UInt32) {
        append(contentsOf: [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ])
    }

    mutating func appendInt32BE(_ value: Int32) {
        appendUInt32BE(UInt32(bitPattern: value))
    }
}

private extension Array where Element == UInt8 {
    func readUInt32BE(at offset: Int) -> UInt32 {
        (UInt32(self[offset]) << 24)
        | (UInt32(self[offset + 1]) << 16)
        | (UInt32(self[offset + 2]) << 8)
        | UInt32(self[offset + 3])
    }

    func readInt32BE(at offset: Int) -> Int32 {
        Int32(bitPattern: readUInt32BE(at: offset))
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset])
        | (UInt32(self[offset + 1]) << 8)
        | (UInt32(self[offset + 2]) << 16)
        | (UInt32(self[offset + 3]) << 24)
    }
}
