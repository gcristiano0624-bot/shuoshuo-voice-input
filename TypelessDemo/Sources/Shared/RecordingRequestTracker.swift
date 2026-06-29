import Foundation

/// Tracks keyboard commands within one standby session so persisted timestamps
/// from an earlier app process cannot be replayed after relaunch.
struct RecordingRequestTracker {
    private var handledStart: TimeInterval = 0
    private var handledStop: TimeInterval = 0
    private var activeStart: TimeInterval = 0

    mutating func beginSession(existingStart: TimeInterval, existingStop: TimeInterval) {
        handledStart = existingStart
        handledStop = existingStop
        activeStart = existingStart
    }

    mutating func consumeStart(_ timestamp: TimeInterval) -> Bool {
        guard timestamp > handledStart else { return false }
        handledStart = timestamp
        activeStart = timestamp
        return true
    }

    mutating func consumeStop(_ timestamp: TimeInterval) -> Bool {
        guard timestamp > activeStart, timestamp > handledStop else { return false }
        handledStop = timestamp
        return true
    }
}
