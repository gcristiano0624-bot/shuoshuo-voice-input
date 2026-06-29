import SwiftUI
import UIKit

final class ShuoshuoKeyboardViewModel: ObservableObject {
    @Published var status: ShuoshuoSharedStatus?
    @Published var audioLevel: Float = 0

    init() {
        reload()
    }

    func reload() {
        status = ShuoshuoSharedStore.loadStatus()
        if status?.phase == .recording {
            audioLevel = ShuoshuoSharedStore.loadAudioLevel()
        } else {
            audioLevel = 0
        }
    }
}

struct ShuoshuoKeyboardView: View {
    @ObservedObject var model: ShuoshuoKeyboardViewModel

    var onInsert: (String) -> Void
    var onDelete: () -> Void
    var onClear: () -> Void
    var onRequestRecording: () -> Void
    var onSend: () -> Void
    var onLineBreak: () -> Void

    @State private var didRequestRecording = false
    @State private var deleteTimer: Timer?
    @State private var longPressWorkItem: DispatchWorkItem?
    @State private var isRepeatingDelete = false
    @State private var deleteGestureState = DeleteGestureStateMachine()
    @State private var ripplePhase: CGFloat = 0
    @State private var repeatDeleteCount = 0
    @State private var isDeletePressed = false

    var body: some View {
        VStack(spacing: 12) {
            header
            actionSurface
        }
        .onReceive(Timer.publish(every: 0.12, on: .main, in: .common).autoconnect()) { _ in
            model.reload()
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(red: 0.81, green: 0.81, blue: 0.86))
        .onDisappear {
            stopRepeatingDelete()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            brandMark
            Text("说说")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(.black.opacity(0.86))

            Spacer()
        }
    }

    private var brandMark: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.88))
            Circle()
                .trim(from: 0.18, to: 0.82)
                .stroke(Color.white.opacity(0.78), style: StrokeStyle(lineWidth: 3.0, lineCap: .round))
                .rotationEffect(.degrees(24))
                .padding(4)
            Circle()
                .fill(Color.white.opacity(0.92))
                .frame(width: 4.5, height: 4.5)
                .offset(x: 5, y: -6)
        }
        .frame(width: 24, height: 24)
        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
        .accessibilityHidden(true)
    }

    private var actionSurface: some View {
        ZStack {
            VStack(spacing: 8) {
                recordingHeader

                Button {
                    InteractionFeedback.play(voiceFeedbackPattern)
                    didRequestRecording = true
                    onRequestRecording()
                    model.reload()
                } label: {
                    voiceButtonContent
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("语音输入")

                Button(action: onSend) {
                    Text("发送")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.72))
                        .frame(width: 118, height: 34)
                        .background(Color.black.opacity(0.08), in: Capsule())
                }
                .buttonStyle(PressableButtonStyle())
                .padding(.top, KeyboardLayoutMetrics.voiceToSendSpacing - 8)
            }

            HStack {
                Spacer()
                VStack(spacing: 8) {
                    deleteButton
                    lineBreakButton
                }
                .offset(y: 10)
            }
        }
        .frame(height: KeyboardLayoutMetrics.actionSurfaceHeight)
        .background(
            model.status?.phase == .recording ? Color.red.opacity(0.09) : Color.clear,
            in: RoundedRectangle(cornerRadius: 22)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .stroke(model.status?.phase == .recording ? Color.red.opacity(0.18) : Color.clear, lineWidth: 1)
        }
        .animation(.easeOut(duration: 0.2), value: model.status?.phase)
    }

    private var lineBreakButton: some View {
        Button(action: onLineBreak) {
            Image(systemName: "arrow.turn.down.left")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.black.opacity(0.58))
                .frame(width: 44, height: 44)
                .background(Color.black.opacity(0.06), in: Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("换行")
    }

    private var deleteButton: some View {
        Image(systemName: "delete.left")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.black.opacity(0.58))
            .frame(width: 52, height: 52)
            .background(Color.black.opacity(isDeletePressed ? 0.16 : 0.06), in: Circle())
            .scaleEffect(isDeletePressed ? 0.91 : 1)
            .animation(.easeOut(duration: 0.08), value: isDeletePressed)
            .contentShape(Rectangle())
            .gesture(deleteGesture)
            .overlay(alignment: .topTrailing) {
                if deleteGestureState.isPromptVisible {
                    deleteClearPrompt
                        .offset(x: 2, y: -54)
                        .transition(.scale(scale: 0.88, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            .accessibilityLabel("删除")
    }

    private var deleteClearPrompt: some View {
        Label(deleteGestureState.isClearArmed ? "松手清空" : "上滑清空", systemImage: "trash.fill")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(
                deleteGestureState.isClearArmed ? Color.red : Color(red: 1, green: 0.31, blue: 0.30),
                in: RoundedRectangle(cornerRadius: 11)
            )
            .padding(6)
            .background(.white, in: RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.22), radius: 9, y: 4)
            .fixedSize()
            .animation(.easeOut(duration: 0.12), value: deleteGestureState.isClearArmed)
    }

    private var deleteGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !deleteGestureState.isTracking {
                    deleteGestureState.begin()
                }
                isDeletePressed = true
                if longPressWorkItem == nil && !isRepeatingDelete {
                    scheduleRepeatingDelete()
                }
                let wasArmed = deleteGestureState.isClearArmed
                deleteGestureState.update(
                    horizontal: Double(value.translation.width),
                    vertical: Double(value.translation.height)
                )
                if !wasArmed, deleteGestureState.isClearArmed {
                    stopRepeatingDelete()
                    InteractionFeedback.play(.deleteRepeatStart)
                } else if !deleteGestureState.isPromptVisible {
                    stopRepeatingDelete()
                    isDeletePressed = false
                }
            }
            .onEnded { _ in
                isDeletePressed = false
                longPressWorkItem?.cancel()
                longPressWorkItem = nil
                stopRepeatingDelete()
                switch deleteGestureState.end() {
                case .deleteOne:
                    InteractionFeedback.play(.deleteSingle)
                    onDelete()
                case .clearAll:
                    InteractionFeedback.play(.clearAll)
                    onClear()
                case .none:
                    break
                }
            }
    }

    private func scheduleRepeatingDelete() {
        let item = DispatchWorkItem {
            guard deleteGestureState.isPromptVisible,
                  !deleteGestureState.isClearArmed else { return }
            deleteGestureState.markRepeating()
            isRepeatingDelete = true
            repeatDeleteCount = 0
            InteractionFeedback.play(.deleteRepeatStart)
            onDelete()
            deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.075, repeats: true) { _ in
                repeatDeleteCount += 1
                if repeatDeleteCount.isMultiple(of: 4) {
                    InteractionFeedback.play(.deleteRepeatTick)
                }
                onDelete()
            }
        }
        longPressWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: item)
    }

    private func stopRepeatingDelete() {
        longPressWorkItem?.cancel()
        longPressWorkItem = nil
        deleteTimer?.invalidate()
        deleteTimer = nil
        isRepeatingDelete = false
        repeatDeleteCount = 0
    }

    private var voiceFeedbackPattern: InteractionFeedbackPattern {
        switch model.status?.phase {
        case .recording: return .voiceStop
        case .transcribing, .polishing: return .busy
        default: return .voiceStart
        }
    }

    private var centerHint: String {
        if let status = model.status {
            switch status.phase {
            case .standby:
                return "点击说话"
            case .recording:
                return "再次点击以完成"
            case .transcribing:
                return "正在转写"
            case .polishing:
                return "正在整理"
            case .done:
                return "点击说话"
            default:
                return status.message
            }
        }
        if didRequestRecording {
            return "正在打开 说说 完成授权和语音待机。"
        }
        return "点击说话"
    }

    @ViewBuilder
    private var recordingHeader: some View {
        if model.status?.phase == .recording, let startedAt = model.status?.updatedAt {
            HStack(spacing: 7) {
                Circle()
                    .fill(.red)
                    .frame(width: 8, height: 8)
                    .opacity(ripplePhase > 0 ? 0.35 : 1)
                Text("REC")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.red)
                Text(startedAt, style: .timer)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.black.opacity(0.72))
                Text("再次点击结束")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.red.opacity(0.82))
            }
            .frame(minHeight: 32)
            .onAppear {
                ripplePhase = 0
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                    ripplePhase = 1
                }
            }
        } else {
            Text(centerHint)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(hintColor)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(minHeight: 32)
        }
    }

    private var hintColor: Color {
        if model.status?.phase == .error {
            return .red.opacity(0.78)
        }
        return .black.opacity(0.54)
    }

    @ViewBuilder
    private var voiceButtonContent: some View {
        if model.status?.phase == .recording {
            recordingButton
        } else if model.status?.phase == .transcribing || model.status?.phase == .polishing {
            ProgressView()
                .tint(.white)
                .frame(width: 158, height: 60)
                .background(Color.black.opacity(0.78), in: Capsule())
        } else {
            Image(systemName: "mic.fill")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 158, height: 60)
                .background(Color.black.opacity(0.94), in: Capsule())
        }
    }

    /// 录音中：实时音量驱动的波纹按钮。
    private var recordingButton: some View {
        let level = max(0.10, CGFloat(model.audioLevel))
        return ZStack {
            Capsule()
                .stroke(Color.red.opacity(0.50), lineWidth: 2)
                .frame(width: 168, height: 64)
                .scaleEffect(ripplePhase > 0 ? 1.17 : 1)
                .opacity(ripplePhase > 0 ? 0 : 0.72)

            Capsule()
                .fill(Color.red.opacity(0.20 + 0.30 * level))
                .frame(width: 168 + 38 * level, height: 64 + 16 * level)
                .blur(radius: 4)
                .animation(.easeOut(duration: 0.18), value: level)

            HStack(spacing: 17) {
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2.4)
                            .fill(.white)
                            .frame(width: 4.5, height: barHeight(index: index, level: level))
                    }
                }
                RoundedRectangle(cornerRadius: 3)
                    .fill(.white)
                    .frame(width: 18, height: 18)
            }
            .frame(width: 168, height: 64)
            .background(
                LinearGradient(
                    colors: [Color(red: 1, green: 0.24, blue: 0.20), .red],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: Capsule()
            )
            .shadow(color: .red.opacity(0.45), radius: 12, y: 3)
            .animation(.easeOut(duration: 0.12), value: level)
        }
        .frame(width: 210, height: 82)
    }

    /// 7 根波纹条：以中间为最高，加上随机相位让动起来。
    private func barHeight(index: Int, level: CGFloat) -> CGFloat {
        let base: [CGFloat] = [0.45, 0.65, 0.85, 1.0, 0.85, 0.65, 0.45]
        let amplitude: CGFloat = 14 + 28 * level
        let minHeight: CGFloat = 6
        return minHeight + amplitude * base[index]
    }
}

private struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
