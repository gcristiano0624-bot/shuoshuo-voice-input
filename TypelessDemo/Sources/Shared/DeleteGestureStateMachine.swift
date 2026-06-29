import Foundation

enum DeleteGestureAction: Equatable {
    case none
    case deleteOne
    case clearAll
}

struct DeleteGestureStateMachine {
    private enum Phase {
        case idle
        case pressing
        case repeating
        case clearArmed
        case cancelled
    }

    private static let armThreshold = -44.0
    private static let disarmThreshold = -24.0
    private static let horizontalCancelThreshold = 78.0

    private var phase: Phase = .idle
    private var hasRepeated = false

    var isTracking: Bool { phase != .idle }

    var isPromptVisible: Bool {
        switch phase {
        case .pressing, .repeating, .clearArmed: return true
        case .idle, .cancelled: return false
        }
    }

    var isClearArmed: Bool { phase == .clearArmed }

    mutating func begin() {
        phase = .pressing
        hasRepeated = false
    }

    mutating func markRepeating() {
        guard phase == .pressing else { return }
        phase = .repeating
        hasRepeated = true
    }

    mutating func update(horizontal: Double, vertical: Double) {
        guard phase != .idle, phase != .cancelled else { return }
        if abs(horizontal) >= Self.horizontalCancelThreshold {
            phase = .cancelled
            return
        }
        if phase == .clearArmed {
            if vertical > Self.disarmThreshold {
                phase = hasRepeated ? .repeating : .pressing
            }
        } else if vertical <= Self.armThreshold {
            phase = .clearArmed
        }
    }

    mutating func cancel() {
        phase = .cancelled
    }

    mutating func end() -> DeleteGestureAction {
        let action: DeleteGestureAction
        switch phase {
        case .clearArmed:
            action = .clearAll
        case .pressing where !hasRepeated:
            action = .deleteOne
        case .idle, .pressing, .repeating, .cancelled:
            action = .none
        }
        phase = .idle
        hasRepeated = false
        return action
    }
}
