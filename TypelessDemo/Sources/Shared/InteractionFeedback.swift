import Foundation

enum AudioSessionPolicy {
    static let allowsHapticsDuringRecording = true
}

enum InteractionFeedbackKind: Equatable {
    case heavyImpact
    case rigidImpact
    case successNotification
    case warningNotification
}

struct InteractionFeedbackPulse: Equatable {
    let kind: InteractionFeedbackKind
    let intensity: Float
    let delay: TimeInterval
}

enum InteractionFeedbackPattern {
    case voiceStart
    case voiceStop
    case deleteSingle
    case deleteRepeatStart
    case deleteRepeatTick
    case clearAll
    case busy

    var pulses: [InteractionFeedbackPulse] {
        switch self {
        case .voiceStart:
            return [
                .init(kind: .heavyImpact, intensity: 1, delay: 0),
                .init(kind: .rigidImpact, intensity: 1, delay: 0.075)
            ]
        case .voiceStop:
            return [
                .init(kind: .rigidImpact, intensity: 1, delay: 0),
                .init(kind: .successNotification, intensity: 1, delay: 0.09)
            ]
        case .deleteSingle:
            return [.init(kind: .rigidImpact, intensity: 1, delay: 0)]
        case .deleteRepeatStart:
            return [.init(kind: .heavyImpact, intensity: 0.95, delay: 0)]
        case .deleteRepeatTick:
            return [.init(kind: .rigidImpact, intensity: 0.72, delay: 0)]
        case .clearAll:
            return [
                .init(kind: .heavyImpact, intensity: 1, delay: 0),
                .init(kind: .warningNotification, intensity: 1, delay: 0.08)
            ]
        case .busy:
            return [.init(kind: .warningNotification, intensity: 1, delay: 0)]
        }
    }
}

#if canImport(UIKit)
import UIKit

enum InteractionFeedback {
    static func play(_ pattern: InteractionFeedbackPattern) {
        pattern.pulses.forEach { pulse in
            let work = { perform(pulse) }
            if pulse.delay == 0 {
                work()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + pulse.delay, execute: work)
            }
        }
    }

    private static func perform(_ pulse: InteractionFeedbackPulse) {
        switch pulse.kind {
        case .heavyImpact:
            impact(style: .heavy, intensity: pulse.intensity)
        case .rigidImpact:
            impact(style: .rigid, intensity: pulse.intensity)
        case .successNotification:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warningNotification:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    private static func impact(style: UIImpactFeedbackGenerator.FeedbackStyle, intensity: Float) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred(intensity: CGFloat(intensity))
    }
}
#endif
