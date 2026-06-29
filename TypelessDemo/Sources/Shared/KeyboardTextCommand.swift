import Foundation

enum KeyboardLayoutMetrics {
    static let voiceToSendSpacing: CGFloat = 32
    static let actionSurfaceHeight: CGFloat = 192
    static let keyboardHeight: CGFloat = 252
}

enum KeyboardTextCommand: Equatable {
    case insertText(String)
    case markedText(String, selectedLocation: Int)

    static let send: KeyboardTextCommand = .insertText("\n")
    static let lineBreak: KeyboardTextCommand = .markedText("\n", selectedLocation: 1)
}
