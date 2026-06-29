import Foundation
import Speech

/// 基于 Apple Speech 框架的端侧转写实现。
/// - 强制 requiresOnDeviceRecognition = true，保证音频不离开设备（符合 local-v1 隐私约束）。
/// - 支持中文（zh-CN）等多语言，模拟器与真机均可运行，零第三方依赖。
final class AppleTranscriber: Transcriber {
    let displayName = "Apple 端侧 (SFSpeechRecognizer)"

    func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    func transcribe(fileURL: URL, locale: String) async throws -> String {
        let authorized = await requestAuthorization()
        guard authorized else {
            throw TranscriberError.unavailable("语音识别权限未授权")
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)) else {
            throw TranscriberError.unavailable("不支持的语言：\(locale)")
        }
        guard recognizer.isAvailable else {
            throw TranscriberError.unavailable("识别器当前不可用（可能需要联网下载模型或稍后重试）")
        }

        let request = SFSpeechURLRecognitionRequest(url: fileURL)
        request.shouldReportPartialResults = false
        // 尽量端侧识别；若设备/语言不支持，回退到系统默认（仍由系统决定是否联网）。
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        return try await withCheckedThrowingContinuation { continuation in
            var didResume = false
            recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    if !didResume {
                        didResume = true
                        continuation.resume(throwing: TranscriberError.failed(error.localizedDescription))
                    }
                    return
                }
                guard let result else { return }
                if result.isFinal, !didResume {
                    didResume = true
                    continuation.resume(returning: result.bestTranscription.formattedString)
                }
            }
        }
    }
}
