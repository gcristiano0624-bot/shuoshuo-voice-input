import Foundation
import ActivityKit

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    private var activity: Activity<VoiceActivityAttributes>?
    private var currentSessionId: String?

    private init() {}

    var isActive: Bool { activity != nil }

    func start(sessionId: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            ShuoshuoSharedStore.appendDebugLog("live activity not enabled by user")
            return
        }
        end()

        let attributes = VoiceActivityAttributes(sessionId: sessionId)
        let state = VoiceActivityAttributes.ContentState(
            status: .starting,
            transcriptPreview: "",
            duration: 0,
            level: 0
        )
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: .init(state: state, staleDate: nil),
                pushType: nil
            )
            currentSessionId = sessionId
            ShuoshuoSharedStore.appendDebugLog("live activity started sessionId=\(sessionId)")
        } catch {
            ShuoshuoSharedStore.appendDebugLog("live activity start failed: \(error.localizedDescription)")
        }
    }

    func updateRecording(duration: TimeInterval, level: Float) {
        update(status: .recording, preview: "", duration: duration, level: level)
    }

    func updateTranscribing(preview: String) {
        update(status: .transcribing, preview: preview, duration: 0, level: 0)
    }

    func updatePolishing(preview: String) {
        update(status: .polishing, preview: preview, duration: 0, level: 0)
    }

    func complete(preview: String) {
        update(status: .completed, preview: preview, duration: 0, level: 0)
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            end()
        }
    }

    func fail(message: String) {
        update(status: .failed, preview: message, duration: 0, level: 0)
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            end()
        }
    }

    func end() {
        guard let activity else { return }
        let id = activity.id
        Task {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        ShuoshuoSharedStore.appendDebugLog("live activity end id=\(id)")
        self.activity = nil
        currentSessionId = nil
    }

    private func update(
        status: VoiceActivityAttributes.ContentState.VoiceStatus,
        preview: String,
        duration: TimeInterval,
        level: Float
    ) {
        guard let activity else { return }
        let state = VoiceActivityAttributes.ContentState(
            status: status,
            transcriptPreview: preview,
            duration: duration,
            level: min(1, max(0, level))
        )
        Task {
            await activity.update(.init(state: state, staleDate: nil))
        }
    }
}
