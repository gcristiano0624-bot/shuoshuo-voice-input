import SwiftUI

/// 语音输入用量统计：每日 / 每周 / 每月 + 近 7 天趋势 + 连续使用天数。
struct StatsView: View {
    @State private var today: UsageSummary = UsageSummary(periodLabel: "今日", count: 0, polishedChars: 0, rawChars: 0, durationSec: 0)
    @State private var week: UsageSummary = UsageSummary(periodLabel: "本周", count: 0, polishedChars: 0, rawChars: 0, durationSec: 0)
    @State private var month: UsageSummary = UsageSummary(periodLabel: "本月", count: 0, polishedChars: 0, rawChars: 0, durationSec: 0)
    @State private var trend: [UsageSummary] = []
    @State private var streak = 0
    @State private var totalRecords = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                streakCard
                periodCards
                trendCard
                if totalRecords > 0 {
                    Button("清空统计记录", role: .destructive) {
                        UsageStore.shared.clearAll()
                        reload()
                    }
                    .padding(.top, 8)
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("用量统计")
        .onAppear { reload() }
    }

    // MARK: - 连续天数

    private var streakCard: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("连续使用")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("\(streak) 天")
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
            }
            Spacer()
            Image(systemName: "flame.fill")
                .font(.system(size: 30))
                .foregroundStyle(.orange)
                .opacity(streak > 0 ? 1 : 0.25)
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - 日/周/月卡片

    private var periodCards: some View {
        VStack(spacing: 12) {
            periodRow(today)
            periodRow(week)
            periodRow(month)
        }
    }

    private func periodRow(_ summary: UsageSummary) -> some View {
        HStack(spacing: 12) {
            Text(summary.periodLabel)
                .font(.headline)
                .frame(width: 44, alignment: .leading)

            statCell(title: "次数", value: "\(summary.count)")
            Divider().frame(height: 36)
            statCell(title: "字数", value: "\(summary.polishedChars)")
            Divider().frame(height: 36)
            statCell(title: "时长", value: formatDuration(summary.durationSec))
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
    }

    private func statCell(title: String, value: String) -> some View {
        VStack(alignment: .center, spacing: 2) {
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .foregroundStyle(.primary)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 近 7 天趋势

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("近 7 天字数趋势")
                .font(.headline)

            let maxValue = max(1, trend.map(\.polishedChars).max() ?? 0)

            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(trend.enumerated()), id: \.offset) { _, item in
                    VStack(spacing: 6) {
                        Text(item.polishedChars > 0 ? "\(item.polishedChars)" : "")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(item.polishedChars > 0 ? Color.accentColor : Color.secondary.opacity(0.15))
                            .frame(height: max(4, CGFloat(item.polishedChars) / CGFloat(maxValue) * 120))
                        Text(shortDayLabel(item.periodLabel))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 160, alignment: .bottom)
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - 辅助

    private func reload() {
        today = UsageStore.shared.todaySummary()
        week = UsageStore.shared.weekSummary()
        month = UsageStore.shared.monthSummary()
        trend = UsageStore.shared.dailyTrend(days: 7)
        streak = UsageStore.shared.currentStreak()
        totalRecords = UsageStore.shared.records.count
    }

    private func formatDuration(_ sec: Double) -> String {
        let total = Int(sec)
        if total < 60 { return "\(total)s" }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// "2026-06-20" -> "06/20"
    private func shortDayLabel(_ label: String) -> String {
        let parts = label.split(separator: "-")
        guard parts.count >= 3 else { return label }
        return "\(parts[1])/\(parts[2])"
    }
}
