import AVFoundation
import Foundation

/// Keeps the containing app eligible for iOS background audio execution while
/// voice standby is enabled. The audio session stays in play-and-record mode so
/// background recording can start without a fresh session activation.
@MainActor
final class StandbyKeepAliveAudio: ObservableObject {
    @Published private(set) var isRunning = false

    private var player: AVAudioPlayer?

    enum KeepAliveError: LocalizedError {
        case invalidAudio

        var errorDescription: String? {
            switch self {
            case .invalidAudio:
                return "后台音频待机初始化失败"
            }
        }
    }

    func start() throws {
        guard !isRunning else { return }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.allowBluetooth, .defaultToSpeaker, .mixWithOthers])
        try session.setAllowHapticsAndSystemSoundsDuringRecording(AudioSessionPolicy.allowsHapticsDuringRecording)
        try? session.setPreferredSampleRate(16_000)
        try? session.setPreferredInputNumberOfChannels(1)
        try session.setActive(true)

        let player = try AVAudioPlayer(data: Self.silentWAVData())
        player.numberOfLoops = -1
        player.volume = 0.01
        player.prepareToPlay()
        guard player.play() else {
            throw KeepAliveError.invalidAudio
        }

        self.player = player
        isRunning = true
    }

    func prepareForRecording() {
        player?.stop()
        player = nil
        isRunning = false
    }

    func stop() {
        player?.stop()
        player = nil
        isRunning = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func silentWAVData() -> Data {
        let sampleRate = 8_000
        let durationSeconds = 1
        let bitsPerSample = 16
        let channels = 1
        let byteRate = sampleRate * channels * bitsPerSample / 8
        let blockAlign = channels * bitsPerSample / 8
        let dataSize = sampleRate * durationSeconds * blockAlign
        let chunkSize = 36 + dataSize

        var data = Data()
        data.appendASCII("RIFF")
        data.appendUInt32LE(UInt32(chunkSize))
        data.appendASCII("WAVE")
        data.appendASCII("fmt ")
        data.appendUInt32LE(16)
        data.appendUInt16LE(1)
        data.appendUInt16LE(UInt16(channels))
        data.appendUInt32LE(UInt32(sampleRate))
        data.appendUInt32LE(UInt32(byteRate))
        data.appendUInt16LE(UInt16(blockAlign))
        data.appendUInt16LE(UInt16(bitsPerSample))
        data.appendASCII("data")
        data.appendUInt32LE(UInt32(dataSize))
        data.append(Data(repeating: 0, count: dataSize))
        return data
    }
}

private extension Data {
    mutating func appendASCII(_ string: String) {
        append(contentsOf: string.utf8)
    }

    mutating func appendUInt16LE(_ value: UInt16) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
        append(UInt8((value >> 16) & 0xff))
        append(UInt8((value >> 24) & 0xff))
    }
}
