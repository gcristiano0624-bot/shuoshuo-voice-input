import Foundation
import ActivityKit

struct VoiceActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var status: VoiceStatus
        var transcriptPreview: String
        var duration: TimeInterval
        var level: Float

        enum VoiceStatus: String, Codable, Hashable {
            case starting
            case recording
            case transcribing
            case polishing
            case completed
            case failed
        }
    }

    var sessionId: String
}
