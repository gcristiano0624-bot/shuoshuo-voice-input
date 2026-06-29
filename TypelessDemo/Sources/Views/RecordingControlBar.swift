import SwiftUI

struct RecordingControlBar: View {
    let isRecording: Bool
    let isBusy: Bool
    let elapsedText: String
    let level: Float
    let action: () -> Void

    @State private var isPulsing = false

    var body: some View {
        VStack(spacing: 8) {
            if isRecording {
                HStack(spacing: 7) {
                    Circle()
                        .fill(.red)
                        .frame(width: 8, height: 8)
                        .opacity(isPulsing ? 0.35 : 1)
                    Text("REC")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.red)
                    Text(elapsedText)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            Button(action: action) {
                ZStack {
                    if isRecording {
                        Capsule()
                            .stroke(Color.red.opacity(0.52), lineWidth: 2)
                            .frame(width: 184, height: 66)
                            .scaleEffect(isPulsing ? 1.18 : 1)
                            .opacity(isPulsing ? 0 : 0.75)
                    }

                    controlContent
                        .frame(width: isRecording ? 184 : 72, height: isRecording ? 66 : 72)
                        .background(controlBackground)
                        .clipShape(isRecording ? AnyShape(Capsule()) : AnyShape(Circle()))
                        .shadow(
                            color: isRecording ? .red.opacity(0.42) : .black.opacity(0.18),
                            radius: isRecording ? 14 : 4,
                            y: isRecording ? 4 : 2
                        )
                }
                .frame(width: 220, height: 82)
            }
            .buttonStyle(RecordingPressStyle())
            .disabled(isBusy)

            Text(isRecording ? "再次点击结束录音" : "按一下开始说话")
                .font(.caption.weight(isRecording ? .semibold : .regular))
                .foregroundStyle(isRecording ? Color.red : Color.secondary)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(isRecording ? Color.red.opacity(0.055) : Color.clear)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: isRecording)
        .onAppear { updatePulse() }
        .onChange(of: isRecording) { _, _ in updatePulse() }
    }

    @ViewBuilder
    private var controlContent: some View {
        if isBusy {
            ProgressView().tint(.white)
        } else if isRecording {
            HStack(spacing: 18) {
                HStack(spacing: 4) {
                    ForEach(Array([0.56, 0.82, 1.0, 0.82, 0.56].enumerated()), id: \.offset) { _, scale in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(.white)
                            .frame(width: 4, height: 8 + CGFloat(level) * 30 * scale)
                    }
                }
                RoundedRectangle(cornerRadius: 3)
                    .fill(.white)
                    .frame(width: 19, height: 19)
            }
            .animation(.easeOut(duration: 0.12), value: level)
        } else {
            Image(systemName: "mic.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    private var controlBackground: some ShapeStyle {
        if isRecording {
            return AnyShapeStyle(
                LinearGradient(colors: [Color(red: 1, green: 0.24, blue: 0.20), .red], startPoint: .top, endPoint: .bottom)
            )
        }
        return AnyShapeStyle(Color.accentColor)
    }

    private func updatePulse() {
        isPulsing = false
        guard isRecording else { return }
        withAnimation(.easeOut(duration: 1.15).repeatForever(autoreverses: false)) {
            isPulsing = true
        }
    }
}

private struct RecordingPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
