import Foundation

struct DictationRecoveryItem: Codable, Equatable, Identifiable {
    enum State: String, Codable {
        case captured
        case failed
        case completed
    }

    let id: UUID
    let createdAt: Date
    var state: State
    var audioFileName: String?
    var rawText: String
    var polishedText: String
    var errorMessage: String?
}

final class DictationRecoveryStore {
    static let shared: DictationRecoveryStore = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = support.appendingPathComponent("shuoshuo-recovery", isDirectory: true)
        do {
            return try DictationRecoveryStore(directory: directory)
        } catch {
            let fallback = FileManager.default.temporaryDirectory
                .appendingPathComponent("shuoshuo-recovery", isDirectory: true)
            return try! DictationRecoveryStore(directory: fallback)
        }
    }()

    private let directory: URL
    private let metadataURL: URL
    private let fileManager: FileManager
    private(set) var items: [DictationRecoveryItem]

    init(directory: URL, fileManager: FileManager = .default) throws {
        self.directory = directory
        self.metadataURL = directory.appendingPathComponent("history.json")
        self.fileManager = fileManager
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: metadataURL),
           let decoded = try? JSONDecoder().decode([DictationRecoveryItem].self, from: data) {
            self.items = decoded.sorted { $0.createdAt > $1.createdAt }
        } else {
            self.items = []
        }
        pruneToLimit()
    }

    @discardableResult
    func captureRecording(from sourceURL: URL) throws -> DictationRecoveryItem {
        let values = try sourceURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? 0) > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let id = UUID()
        let fileName = "\(id.uuidString).wav"
        let destination = directory.appendingPathComponent(fileName)
        try fileManager.copyItem(at: sourceURL, to: destination)
        let item = DictationRecoveryItem(
            id: id,
            createdAt: Date(),
            state: .captured,
            audioFileName: fileName,
            rawText: "",
            polishedText: "",
            errorMessage: nil
        )
        items.insert(item, at: 0)
        pruneToLimit()
        try persist()
        return item
    }

    func markFailed(id: UUID, message: String) throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].state = .failed
        items[index].errorMessage = message
        try persist()
    }

    func markCompleted(id: UUID, rawText: String, polishedText: String) throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if let audioURL = audioURL(for: id) {
            try? fileManager.removeItem(at: audioURL)
        }
        items[index].state = .completed
        items[index].audioFileName = nil
        items[index].rawText = rawText
        items[index].polishedText = polishedText
        items[index].errorMessage = nil
        try persist()
    }

    func audioURL(for id: UUID) -> URL? {
        guard let fileName = items.first(where: { $0.id == id })?.audioFileName else { return nil }
        return directory.appendingPathComponent(fileName)
    }

    func retryableAudioURL() -> URL? {
        for item in items where item.state != .completed {
            if let url = audioURL(for: item.id), fileManager.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    func retryableItem() -> DictationRecoveryItem? {
        items.first { item in
            item.state != .completed && audioURL(for: item.id).map {
                fileManager.fileExists(atPath: $0.path)
            } == true
        }
    }

    func delete(id: UUID) throws {
        if let audioURL = audioURL(for: id) {
            try? fileManager.removeItem(at: audioURL)
        }
        items.removeAll { $0.id == id }
        try persist()
    }

    private func pruneToLimit() {
        guard items.count > 20 else { return }
        let removed = items.dropFirst(20)
        for item in removed {
            if let fileName = item.audioFileName {
                try? fileManager.removeItem(at: directory.appendingPathComponent(fileName))
            }
        }
        items = Array(items.prefix(20))
        try? persist()
    }

    private func persist() throws {
        let data = try JSONEncoder().encode(items)
        try data.write(to: metadataURL, options: .atomic)
    }
}

struct DictationProcessingMetrics {
    private let startedAt: Date
    private var recordStoppedAt: Date?
    private var transcriptionFinishedAt: Date?
    private var polishFinishedAt: Date?

    init(startedAt: Date = Date()) {
        self.startedAt = startedAt
    }

    mutating func markRecordingStopped(at date: Date = Date()) {
        recordStoppedAt = date
    }

    mutating func markTranscriptionFinished(at date: Date = Date()) {
        transcriptionFinishedAt = date
    }

    mutating func markPolishFinished(at date: Date = Date()) {
        polishFinishedAt = date
    }

    var logMessage: String {
        // 没有 recordStopped 时退化为旧三段格式（startedAt → transcribe → polish），保持向后兼容。
        guard let stopped = recordStoppedAt else {
            let transcription = max(0, transcriptionFinishedAt?.timeIntervalSince(startedAt) ?? 0)
            let polish = max(0, polishFinishedAt?.timeIntervalSince(transcriptionFinishedAt ?? startedAt) ?? 0)
            let total = max(0, polishFinishedAt?.timeIntervalSince(startedAt) ?? transcription)
            return String(format: "latency asr=%.2fs polish=%.2fs total=%.2fs", transcription, polish, total)
        }
        // 有 recordStopped 时拆开三段：录音停止→ASR final / ASR→polish / 总（用户感知延迟）
        let recordToAsr = max(0, transcriptionFinishedAt?.timeIntervalSince(stopped) ?? 0)
        let asrToPolish = max(0, polishFinishedAt?.timeIntervalSince(transcriptionFinishedAt ?? stopped) ?? 0)
        let total = max(0, polishFinishedAt?.timeIntervalSince(stopped) ?? recordToAsr)
        return String(format: "latency record→asr=%.2fs asr→polish=%.2fs total=%.2fs", recordToAsr, asrToPolish, total)
    }
}
