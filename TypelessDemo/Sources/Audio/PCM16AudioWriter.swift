import AVFoundation
import Foundation

/// Thread-safe synchronous converter/writer for buffers received by an audio tap.
/// A tap buffer must never escape its callback because AVAudioEngine may reuse it.
final class PCM16AudioWriter: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: AVAudioConverter
    private let targetFormat: AVAudioFormat
    private var audioFile: AVAudioFile?
    private var writtenFrames = 0

    /// 每片转换后同步回调一份 16-bit PCM 字节（target 格式）。
    /// 在 tap 回调线程上调用，实现必须线程安全且非阻塞（禁止 await / 阻塞 IO）。
    var onConvertedChunk: ((Data) -> Void)?

    init(inputFormat: AVAudioFormat, targetFormat: AVAudioFormat) throws {
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw WriterError.converterUnavailable
        }
        self.converter = converter
        self.targetFormat = targetFormat
    }

    func start(outputURL: URL) throws {
        lock.lock()
        defer { lock.unlock() }

        converter.reset()
        writtenFrames = 0
        audioFile = try AVAudioFile(
            forWriting: outputURL,
            settings: targetFormat.settings,
            commonFormat: targetFormat.commonFormat,
            interleaved: targetFormat.isInterleaved
        )
    }

    /// Must be called synchronously from the AVAudioEngine tap callback.
    func write(_ inputBuffer: AVAudioPCMBuffer) throws {
        var pendingChunks: [Data] = []
        try lockedWrite(inputBuffer, pendingChunks: &pendingChunks)
        guard !pendingChunks.isEmpty, let sink = onConvertedChunk else { return }
        for chunk in pendingChunks {
            sink(chunk)
        }
    }

    private func lockedWrite(_ inputBuffer: AVAudioPCMBuffer, pendingChunks: inout [Data]) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let audioFile else { return }

        var consumed = false
        let ratio = targetFormat.sampleRate / inputBuffer.format.sampleRate
        let capacity = max(1, AVAudioFrameCount(ceil(Double(inputBuffer.frameLength) * ratio)) + 64)

        while true {
            guard let outputBuffer = AVAudioPCMBuffer(
                pcmFormat: targetFormat,
                frameCapacity: capacity
            ) else {
                throw WriterError.bufferAllocationFailed
            }

            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return inputBuffer
            }

            if let conversionError { throw conversionError }
            if outputBuffer.frameLength > 0 {
                try audioFile.write(from: outputBuffer)
                writtenFrames += Int(outputBuffer.frameLength)
                if onConvertedChunk != nil, let chunk = Self.copyInt16Bytes(from: outputBuffer) {
                    pendingChunks.append(chunk)
                }
            }
            if status != .haveData { break }
        }
    }

    private static func copyInt16Bytes(from buffer: AVAudioPCMBuffer) -> Data? {
        guard let channelData = buffer.int16ChannelData else { return nil }
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0 else { return nil }
        let byteCount = frames * channels * MemoryLayout<Int16>.size
        // 仅支持 mono interleaved Int16 输出（与 targetFormat 一致）。
        return Data(bytes: channelData[0], count: byteCount)
    }

    @discardableResult
    func stop() throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let audioFile else { return writtenFrames }

        while true {
            guard let outputBuffer = AVAudioPCMBuffer(
                pcmFormat: targetFormat,
                frameCapacity: 4_096
            ) else {
                throw WriterError.bufferAllocationFailed
            }
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                outStatus.pointee = .endOfStream
                return nil
            }
            if let conversionError { throw conversionError }
            if outputBuffer.frameLength > 0 {
                try audioFile.write(from: outputBuffer)
                writtenFrames += Int(outputBuffer.frameLength)
            }
            if status == .endOfStream || outputBuffer.frameLength == 0 { break }
        }

        self.audioFile = nil
        return writtenFrames
    }

    private enum WriterError: LocalizedError {
        case converterUnavailable
        case bufferAllocationFailed

        var errorDescription: String? {
            switch self {
            case .converterUnavailable: return "无法创建音频格式转换器"
            case .bufferAllocationFailed: return "无法分配音频转换缓冲区"
            }
        }
    }
}
