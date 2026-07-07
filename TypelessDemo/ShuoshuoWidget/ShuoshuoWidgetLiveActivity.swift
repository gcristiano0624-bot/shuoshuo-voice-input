import ActivityKit
import WidgetKit
import SwiftUI

struct ShuoshuoLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoiceActivityAttributes.self) { context in
            LiveActivityView(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        Image(systemName: iconName(for: context.state.status))
                            .foregroundStyle(iconColor(for: context.state.status))
                        Text(titleText(for: context.state.status))
                            .font(.caption.weight(.semibold))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.status == .recording {
                        Text(timeString(context.state.duration))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if context.state.status == .recording {
                            WaveformView(level: context.state.level)
                                .frame(height: 20)
                        }
                        if !context.state.transcriptPreview.isEmpty {
                            Text(context.state.transcriptPreview)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: iconName(for: context.state.status))
                    .foregroundStyle(iconColor(for: context.state.status))
            } compactTrailing: {
                if context.state.status == .recording {
                    Text(timeString(context.state.duration))
                        .font(.system(.caption2, design: .monospaced))
                }
            } minimal: {
                Image(systemName: iconName(for: context.state.status))
                    .foregroundStyle(iconColor(for: context.state.status))
            }
        }
    }

    private func iconName(for status: VoiceActivityAttributes.ContentState.VoiceStatus) -> String {
        switch status {
        case .starting: return "mic.circle.fill"
        case .recording: return "mic.fill"
        case .transcribing, .polishing: return "waveform"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private func iconColor(for status: VoiceActivityAttributes.ContentState.VoiceStatus) -> Color {
        switch status {
        case .recording: return .red
        case .starting, .transcribing, .polishing: return .blue
        case .completed: return .green
        case .failed: return .orange
        }
    }

    private func titleText(for status: VoiceActivityAttributes.ContentState.VoiceStatus) -> String {
        switch status {
        case .starting: return "启动中"
        case .recording: return "正在录音"
        case .transcribing: return "转写中"
        case .polishing: return "整理中"
        case .completed: return "已完成"
        case .failed: return "失败"
        }
    }

    private func timeString(_ duration: TimeInterval) -> String {
        let total = Int(duration)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct LiveActivityView: View {
    let context: ActivityViewContext<VoiceActivityAttributes>

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "mic.fill")
                    .foregroundStyle(.red)
                Text(statusText)
                    .font(.headline)
                Spacer()
                if context.state.status == .recording {
                    Text(timeString(context.state.duration))
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if context.state.status == .recording {
                WaveformView(level: context.state.level)
                    .frame(height: 24)
            }

            if !context.state.transcriptPreview.isEmpty {
                Text(context.state.transcriptPreview)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(3)
            }
        }
        .padding()
    }

    private var statusText: String {
        switch context.state.status {
        case .starting: return "正在启动..."
        case .recording: return "说说 正在聆听"
        case .transcribing: return "正在转写..."
        case .polishing: return "正在整理..."
        case .completed: return "转写完成"
        case .failed: return "处理失败"
        }
    }

    private func timeString(_ duration: TimeInterval) -> String {
        let total = Int(duration)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct WaveformView: View {
    let level: Float
    @State private var barHeights: [CGFloat] = Array(repeating: 0.3, count: 20)

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(0..<20, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.red.opacity(0.7))
                        .frame(width: max(2, (geo.size.width - 38) / 20), height: geo.size.height * barHeights[i])
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { startAnimation() }
            .onChange(of: level) { _, newValue in updateWithLevel(newValue) }
        }
    }

    private func startAnimation() {
        Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
            DispatchQueue.main.async {
                for i in 0..<20 {
                    let variation = CGFloat.random(in: -0.15...0.15)
                    barHeights[i] = max(0.15, min(1, CGFloat(level) * 0.8 + variation + 0.15))
                }
            }
        }
    }

    private func updateWithLevel(_ newLevel: Float) {
        // Animation handled in timer, but ensure minimum height reflects level
    }
}
