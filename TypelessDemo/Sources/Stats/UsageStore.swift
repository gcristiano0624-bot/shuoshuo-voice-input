import Foundation

/// 单次语音输入使用记录。
struct UsageRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let timestamp: Date
    let rawChars: Int
    let polishedChars: Int
    let durationSec: Double

    init(timestamp: Date = Date(),
         rawChars: Int,
         polishedChars: Int,
         durationSec: Double) {
        self.id = UUID()
        self.timestamp = timestamp
        self.rawChars = rawChars
        self.polishedChars = polishedChars
        self.durationSec = durationSec
    }
}

/// 单个统计周期（日/周/月）的聚合结果。
struct UsageSummary: Equatable {
    let periodLabel: String
    let count: Int
    let polishedChars: Int
    let rawChars: Int
    let durationSec: Double

    var avgCharsPerUse: Int {
        count > 0 ? polishedChars / count : 0
    }
}

/// 语音输入使用统计持久化与聚合。
/// 存储为 Documents/usage.json，仅主 App 读写，不上传任何云端。
final class UsageStore {
    static let shared = UsageStore()

    private let fileURL: URL
    private let lock = NSLock()
    private(set) var records: [UsageRecord] = []

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.fileURL = docs.appendingPathComponent("usage.json")
        load()
    }

    // MARK: - 写入

    @discardableResult
    func append(rawChars: Int, polishedChars: Int, durationSec: Double) -> UsageRecord {
        let record = UsageRecord(
            rawChars: rawChars,
            polishedChars: polishedChars,
            durationSec: durationSec
        )
        lock.lock()
        records.append(record)
        // 保留最近 1000 条，避免无限增长。
        if records.count > 1000 {
            records.removeFirst(records.count - 1000)
        }
        persist()
        lock.unlock()
        return record
    }

    func clearAll() {
        lock.lock()
        records.removeAll()
        persist()
        lock.unlock()
    }

    // MARK: - 聚合

    /// 今日汇总。
    func todaySummary() -> UsageSummary {
        summary(for: startOfDay(Date()), endExclusive: endOfDay(Date()), label: "今日")
    }

    /// 本周汇总（周一为周首）。
    func weekSummary() -> UsageSummary {
        let (start, end) = currentWeekRange()
        return summary(for: start, endExclusive: end, label: "本周")
    }

    /// 本月汇总（自然月）。
    func monthSummary() -> UsageSummary {
        let (start, end) = currentMonthRange()
        return summary(for: start, endExclusive: end, label: "本月")
    }

    /// 近 N 天每天的汇总，用于趋势图。
    func dailyTrend(days: Int) -> [UsageSummary] {
        let calendar = Calendar(identifier: .gregorian)
        let today = startOfDay(Date())
        var results: [UsageSummary] = []
        for offset in stride(from: days - 1, through: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let start = day
            let end = endOfDay(day)
            let label = formattedDay(day)
            results.append(summary(for: start, endExclusive: end, label: label))
        }
        return results
    }

    /// 连续使用天数（含今天则算到今天，否则算到昨天为止）。
    func currentStreak() -> Int {
        guard !records.isEmpty else { return 0 }
        let calendar = Calendar(identifier: .gregorian)
        let dayStrings = Set(records.map { formattedDay($0.timestamp) })
        var streak = 0
        var cursor = startOfDay(Date())
        // 如果今天还没用过，从昨天开始算连续。
        if !dayStrings.contains(formattedDay(cursor)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }
        while dayStrings.contains(formattedDay(cursor)) {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return streak
    }

    // MARK: - 内部

    private func summary(for start: Date, endExclusive end: Date, label: String) -> UsageSummary {
        let inRange = records.filter { $0.timestamp >= start && $0.timestamp < end }
        return UsageSummary(
            periodLabel: label,
            count: inRange.count,
            polishedChars: inRange.reduce(0) { $0 + $1.polishedChars },
            rawChars: inRange.reduce(0) { $0 + $1.rawChars },
            durationSec: inRange.reduce(0) { $0 + $1.durationSec }
        )
    }

    private func startOfDay(_ date: Date) -> Date {
        Calendar(identifier: .gregorian).startOfDay(for: date)
    }

    private func endOfDay(_ date: Date) -> Date {
        let calendar = Calendar(identifier: .gregorian)
        guard let next = calendar.date(byAdding: .day, value: 1, to: startOfDay(date)) else {
            return date
        }
        return next
    }

    /// 周一为周首。
    private func currentWeekRange() -> (start: Date, end: Date) {
        let calendar = Calendar(identifier: .gregorian)
        let today = startOfDay(Date())
        let weekday = calendar.component(.weekday, from: today)
        // weekday: 1=Sunday ... 7=Saturday。周一为 2。
        let daysSinceMonday = (weekday + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: today),
              let nextMonday = calendar.date(byAdding: .day, value: 7, to: monday) else {
            return (today, endOfDay(today))
        }
        return (monday, nextMonday)
    }

    private func currentMonthRange() -> (start: Date, end: Date) {
        let calendar = Calendar(identifier: .gregorian)
        let components = calendar.dateComponents([.year, .month], from: Date())
        guard let monthStart = calendar.date(from: components),
              let nextMonth = calendar.date(byAdding: .month, value: 1, to: monthStart) else {
            let today = startOfDay(Date())
            return (today, endOfDay(today))
        }
        return (monthStart, nextMonth)
    }

    private func formattedDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    // MARK: - 持久化

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([UsageRecord].self, from: data) else {
            return
        }
        records = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
