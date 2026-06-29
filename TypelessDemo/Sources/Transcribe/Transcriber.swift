import Foundation

/// 转写服务统一协议。两种实现：
/// - AppleTranscriber：基于 SFSpeechRecognizer（端侧、零依赖、模拟器可跑、支持中文）
/// - WhisperKitTranscriber：基于 WhisperKit（生产级端侧 Whisper，需添加 SPM 依赖后启用）
protocol Transcriber: AnyObject {
    /// 将音频文件转写为原始文本。
    func transcribe(fileURL: URL, locale: String) async throws -> String
    var displayName: String { get }
}

enum TranscriberError: LocalizedError {
    case unavailable(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let m): return "转写引擎不可用：\(m)"
        case .failed(let m): return "转写失败：\(m)"
        }
    }
}

/// 支持"边录边发"的流式 ASR。录音开始前调 `startSession`、录音中同步推 PCM、停止时 `finish` 拿最终文本。
/// 实现必须：
/// - `appendPCM` 同步、线程安全、非阻塞（会被 AVAudioEngine tap 回调线程直接调用）
/// - `startSession` 幂等
/// - `cancelSession` 幂等，可在任意状态调用
protocol StreamingTranscriber: Transcriber, AnyObject {
    func startSession(locale: String) async throws
    func appendPCM(_ pcm: Data)
    func finish() async throws -> String
    func cancelSession()
}
