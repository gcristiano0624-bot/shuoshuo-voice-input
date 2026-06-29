import SwiftUI
import UIKit

struct RecoveryHistoryView: View {
    @State private var items: [DictationRecoveryItem] = []
    private let store = DictationRecoveryStore.shared

    var body: some View {
        List {
            if items.isEmpty {
                ContentUnavailableView(
                    "暂无语音记录",
                    systemImage: "waveform",
                    description: Text("成功结果和可重试录音最多保留最近 20 条。")
                )
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(stateText(item.state), systemImage: stateIcon(item.state))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(item.state == .failed ? .red : .secondary)
                            Spacer()
                            Text(item.createdAt, style: .relative)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !item.polishedText.isEmpty {
                            Text(item.polishedText)
                                .font(.body)
                                .textSelection(.enabled)
                            Button {
                                UIPasteboard.general.string = item.polishedText
                            } label: {
                                Label("复制结果", systemImage: "doc.on.doc")
                            }
                            .buttonStyle(.bordered)
                        } else if let error = item.errorMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("返回首页可重新识别这段录音。")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onDelete(perform: delete)
            }
        }
        .navigationTitle("最近语音记录")
        .onAppear { reload() }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            try? store.delete(id: items[index].id)
        }
        reload()
    }

    private func reload() {
        items = store.items
    }

    private func stateText(_ state: DictationRecoveryItem.State) -> String {
        switch state {
        case .captured: return "待处理"
        case .failed: return "可重试"
        case .completed: return "已完成"
        }
    }

    private func stateIcon(_ state: DictationRecoveryItem.State) -> String {
        switch state {
        case .captured: return "clock"
        case .failed: return "arrow.clockwise.circle"
        case .completed: return "checkmark.circle"
        }
    }
}
