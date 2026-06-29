enum AudioStandbyRecoveryPolicy {
    enum Action: Equatable {
        case prepareNew
        case reuse
        case rebuild
    }

    static func action(isPrepared: Bool, isEngineRunning: Bool) -> Action {
        if !isPrepared { return .prepareNew }
        return isEngineRunning ? .reuse : .rebuild
    }
}
