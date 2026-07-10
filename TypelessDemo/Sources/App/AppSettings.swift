import Foundation
import Combine

struct AppSettingsBackup: Codable, Equatable {
    var schemaVersion: Int = 1
    var exportedAt: Date = Date()
    var useCloud: Bool
    var locale: String
    var scene: String
    var cloudBaseURL: String
    var cloudAPIKey: String
    var speechRecognitionModel: String
    var cloudPipelineMode: String
    var quickModel: String
    var proModel: String
    var doubaoAPIKey: String
    var doubaoAuthMode: String
    var doubaoAppID: String
    var doubaoAccessToken: String
    var doubaoASRMode: String
    var doubaoResourceID: String
    var doubaoLanguage: String
    var doubaoEnableDDC: Bool
    var doubaoHotwordTableName: String
    var mimoBaseURL: String
    var mimoAPIKey: String
    var mimoLanguage: String
    var voiceStandbyLaunchMode: String?
}

enum VoiceStandbyLaunchMode: String, CaseIterable, Identifiable {
    case backgroundStandby
    case returnToHost
    case floatingOverlay

    var id: String { rawValue }

    static let visibleCases: [VoiceStandbyLaunchMode] = [
        .backgroundStandby,
        .floatingOverlay
    ]

    var persistedValue: String {
        switch self {
        case .returnToHost:
            return VoiceStandbyLaunchMode.backgroundStandby.rawValue
        case .backgroundStandby, .floatingOverlay:
            return rawValue
        }
    }

    static func normalized(rawValue: String?) -> VoiceStandbyLaunchMode {
        guard let rawValue else { return .backgroundStandby }
        let mode = VoiceStandbyLaunchMode(rawValue: rawValue) ?? .backgroundStandby
        switch mode {
        case .returnToHost:
            return .backgroundStandby
        case .backgroundStandby, .floatingOverlay:
            return mode
        }
    }

    var displayName: String {
        switch self {
        case .backgroundStandby:
            return "免跳转待机"
        case .returnToHost:
            return "免跳转待机"
        case .floatingOverlay:
            return "浮层保活实验"
        }
    }

    var detail: String {
        switch self {
        case .backgroundStandby:
            return "主 App 开启后台语音待机后，会先尝试自动回到原输入框；若 iOS 无法识别宿主 App，则停留在说说并提示手动切回。"
        case .returnToHost:
            return "主 App 开启后台语音待机后，会先尝试自动回到原输入框；若 iOS 无法识别宿主 App，则停留在说说并提示手动切回。"
        case .floatingOverlay:
            return "实验方案：通过 PiP 浮层保持主 App 后台待机，适合单独验证浮层保活。"
        }
    }
}

/// 应用设置（持久化到 UserDefaults）。云端 Key 仅存本地。
final class AppSettings: ObservableObject {
    @Published var useCloud: Bool
    @Published var locale: String
    @Published var scene: PolishScene
    @Published var cloudBaseURL: String
    @Published var cloudAPIKey: String
    @Published var speechRecognitionModel: SpeechRecognitionModel
    @Published var cloudPipelineMode: CloudPipelineMode
    @Published var quickModel: String
    @Published var proModel: String
    @Published var doubaoAPIKey: String
    @Published var doubaoAuthMode: DoubaoAuthMode
    @Published var doubaoAppID: String
    @Published var doubaoAccessToken: String
    @Published var doubaoASRMode: DoubaoASRMode
    @Published var doubaoResourceID: String
    @Published var doubaoLanguage: ASRLanguage
    @Published var doubaoEnableDDC: Bool
    @Published var doubaoHotwordTableName: String
    @Published var mimoBaseURL: String
    @Published var mimoAPIKey: String
    @Published var mimoLanguage: ASRLanguage
    @Published var voiceStandbyLaunchMode: VoiceStandbyLaunchMode

    private let defaults = UserDefaults.standard
    private var cancellables = Set<AnyCancellable>()

    private enum Keys {
        static let useCloud = "useCloud"
        static let locale = "locale"
        static let scene = "scene"
        static let cloudBaseURL = "cloudBaseURL"
        static let cloudAPIKey = "cloudAPIKey"
        static let cloudModel = "cloudModel" // 旧版本迁移用
        static let speechRecognitionModel = "speechRecognitionModel"
        static let cloudPipelineMode = "cloudPipelineMode"
        static let quickModel = "quickModel"
        static let proModel = "proModel"
        static let doubaoAPIKey = "doubaoAPIKey"
        static let doubaoAuthMode = "doubaoAuthMode"
        static let doubaoAppID = "doubaoAppID"
        static let doubaoAccessToken = "doubaoAccessToken"
        static let doubaoASRMode = "doubaoASRMode"
        static let doubaoResourceID = "doubaoResourceID"
        static let doubaoLanguage = "doubaoLanguage"
        static let doubaoEnableDDC = "doubaoEnableDDC"
        static let doubaoHotwordTableName = "doubaoHotwordTableName"
        static let mimoBaseURL = "mimoBaseURL"
        static let mimoAPIKey = "mimoAPIKey"
        static let mimoLanguage = "mimoLanguage"
        static let voiceStandbyLaunchMode = "voiceStandbyLaunchMode"
    }

    static let availableLocales: [(String, String)] = [
        ("zh-CN", "中文（普通话）"),
        ("en-US", "English (US)"),
        ("ja-JP", "日本語")
    ]

    init() {
        self.useCloud = defaults.bool(forKey: Keys.useCloud)
        self.locale = defaults.string(forKey: Keys.locale) ?? "zh-CN"
        self.scene = PolishScene(rawValue: defaults.string(forKey: Keys.scene) ?? "") ?? .general
        self.cloudBaseURL = defaults.string(forKey: Keys.cloudBaseURL) ?? "https://api.openai.com/v1"
        self.cloudAPIKey = defaults.string(forKey: Keys.cloudAPIKey) ?? ""
        self.speechRecognitionModel = SpeechRecognitionModel(rawValue: defaults.string(forKey: Keys.speechRecognitionModel) ?? "") ?? .doubaoStreaming
        self.cloudPipelineMode = CloudPipelineMode(rawValue: defaults.string(forKey: Keys.cloudPipelineMode) ?? "") ?? .fast
        let legacyModel = defaults.string(forKey: Keys.cloudModel)
        self.quickModel = defaults.string(forKey: Keys.quickModel) ?? legacyModel ?? LLMModelPreset.gpt4oMini.rawValue
        self.proModel = defaults.string(forKey: Keys.proModel) ?? LLMModelPreset.gpt4oMini.rawValue
        self.doubaoAPIKey = defaults.string(forKey: Keys.doubaoAPIKey) ?? ""
        self.doubaoAuthMode = DoubaoAuthMode(rawValue: defaults.string(forKey: Keys.doubaoAuthMode) ?? "") ?? .appIDAndAccessToken
        self.doubaoAppID = defaults.string(forKey: Keys.doubaoAppID) ?? ""
        self.doubaoAccessToken = defaults.string(forKey: Keys.doubaoAccessToken) ?? ""
        self.doubaoASRMode = DoubaoASRMode(rawValue: defaults.string(forKey: Keys.doubaoASRMode) ?? "") ?? .bigmodelNoStream
        self.doubaoResourceID = defaults.string(forKey: Keys.doubaoResourceID) ?? DoubaoASRResource.seedASRDuration.rawValue
        self.doubaoLanguage = ASRLanguage(rawValue: defaults.string(forKey: Keys.doubaoLanguage) ?? "") ?? .zh
        self.doubaoEnableDDC = defaults.object(forKey: Keys.doubaoEnableDDC) as? Bool ?? true
        self.doubaoHotwordTableName = defaults.string(forKey: Keys.doubaoHotwordTableName) ?? ""
        self.mimoBaseURL = defaults.string(forKey: Keys.mimoBaseURL) ?? "https://api.xiaomimimo.com/v1"
        self.mimoAPIKey = defaults.string(forKey: Keys.mimoAPIKey) ?? ""
        self.mimoLanguage = ASRLanguage(rawValue: defaults.string(forKey: Keys.mimoLanguage) ?? "") ?? .zh
        self.voiceStandbyLaunchMode = VoiceStandbyLaunchMode.normalized(rawValue: defaults.string(forKey: Keys.voiceStandbyLaunchMode))

        setupPersistence()
    }

    /// 设置属性变化时自动持久化到 UserDefaults。
    /// 使用 Combine 监听 @Published 属性变化，避免 @Published 与 didSet 冲突导致 UI 不刷新。
    private func setupPersistence() {
        $useCloud
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.useCloud) }
            .store(in: &cancellables)

        $locale
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.locale) }
            .store(in: &cancellables)

        $scene
            .sink { [weak self] in self?.defaults.set($0.rawValue, forKey: Keys.scene) }
            .store(in: &cancellables)

        $cloudBaseURL
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.cloudBaseURL) }
            .store(in: &cancellables)

        $cloudAPIKey
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.cloudAPIKey) }
            .store(in: &cancellables)

        $speechRecognitionModel
            .sink { [weak self] in self?.defaults.set($0.rawValue, forKey: Keys.speechRecognitionModel) }
            .store(in: &cancellables)

        $cloudPipelineMode
            .sink { [weak self] in self?.defaults.set($0.rawValue, forKey: Keys.cloudPipelineMode) }
            .store(in: &cancellables)

        $quickModel
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.quickModel) }
            .store(in: &cancellables)

        $proModel
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.proModel) }
            .store(in: &cancellables)

        $doubaoAPIKey
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.doubaoAPIKey) }
            .store(in: &cancellables)

        $doubaoAuthMode
            .sink { [weak self] in self?.defaults.set($0.rawValue, forKey: Keys.doubaoAuthMode) }
            .store(in: &cancellables)

        $doubaoAppID
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.doubaoAppID) }
            .store(in: &cancellables)

        $doubaoAccessToken
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.doubaoAccessToken) }
            .store(in: &cancellables)

        $doubaoASRMode
            .sink { [weak self] in self?.defaults.set($0.rawValue, forKey: Keys.doubaoASRMode) }
            .store(in: &cancellables)

        $doubaoResourceID
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.doubaoResourceID) }
            .store(in: &cancellables)

        $doubaoLanguage
            .sink { [weak self] in self?.defaults.set($0.rawValue, forKey: Keys.doubaoLanguage) }
            .store(in: &cancellables)

        $doubaoEnableDDC
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.doubaoEnableDDC) }
            .store(in: &cancellables)

        $doubaoHotwordTableName
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.doubaoHotwordTableName) }
            .store(in: &cancellables)

        $mimoBaseURL
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.mimoBaseURL) }
            .store(in: &cancellables)

        $mimoAPIKey
            .sink { [weak self] in self?.defaults.set($0, forKey: Keys.mimoAPIKey) }
            .store(in: &cancellables)

        $mimoLanguage
            .sink { [weak self] in self?.defaults.set($0.rawValue, forKey: Keys.mimoLanguage) }
            .store(in: &cancellables)

        $voiceStandbyLaunchMode
            .sink { [weak self] in self?.defaults.set($0.persistedValue, forKey: Keys.voiceStandbyLaunchMode) }
            .store(in: &cancellables)
    }

    func exportConfigurationData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(configurationBackup())
    }

    func importConfigurationData(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(AppSettingsBackup.self, from: data)
        applyConfigurationBackup(backup)
    }

    private func configurationBackup() -> AppSettingsBackup {
        AppSettingsBackup(
            useCloud: useCloud,
            locale: locale,
            scene: scene.rawValue,
            cloudBaseURL: cloudBaseURL,
            cloudAPIKey: cloudAPIKey,
            speechRecognitionModel: speechRecognitionModel.rawValue,
            cloudPipelineMode: cloudPipelineMode.rawValue,
            quickModel: quickModel,
            proModel: proModel,
            doubaoAPIKey: doubaoAPIKey,
            doubaoAuthMode: doubaoAuthMode.rawValue,
            doubaoAppID: doubaoAppID,
            doubaoAccessToken: doubaoAccessToken,
            doubaoASRMode: doubaoASRMode.rawValue,
            doubaoResourceID: doubaoResourceID,
            doubaoLanguage: doubaoLanguage.rawValue,
            doubaoEnableDDC: doubaoEnableDDC,
            doubaoHotwordTableName: doubaoHotwordTableName,
            mimoBaseURL: mimoBaseURL,
            mimoAPIKey: mimoAPIKey,
            mimoLanguage: mimoLanguage.rawValue,
            voiceStandbyLaunchMode: voiceStandbyLaunchMode.rawValue
        )
    }

    private func applyConfigurationBackup(_ backup: AppSettingsBackup) {
        useCloud = backup.useCloud
        locale = backup.locale
        scene = PolishScene(rawValue: backup.scene) ?? .general
        cloudBaseURL = backup.cloudBaseURL
        cloudAPIKey = backup.cloudAPIKey
        speechRecognitionModel = SpeechRecognitionModel(rawValue: backup.speechRecognitionModel) ?? .doubaoStreaming
        cloudPipelineMode = CloudPipelineMode(rawValue: backup.cloudPipelineMode) ?? .fast
        quickModel = backup.quickModel
        proModel = backup.proModel
        doubaoAPIKey = backup.doubaoAPIKey
        doubaoAuthMode = DoubaoAuthMode(rawValue: backup.doubaoAuthMode) ?? .appIDAndAccessToken
        doubaoAppID = backup.doubaoAppID
        doubaoAccessToken = backup.doubaoAccessToken
        doubaoASRMode = DoubaoASRMode(rawValue: backup.doubaoASRMode) ?? .bigmodelNoStream
        doubaoResourceID = backup.doubaoResourceID
        doubaoLanguage = ASRLanguage(rawValue: backup.doubaoLanguage) ?? .zh
        doubaoEnableDDC = backup.doubaoEnableDDC
        doubaoHotwordTableName = backup.doubaoHotwordTableName
        mimoBaseURL = backup.mimoBaseURL
        mimoAPIKey = backup.mimoAPIKey
        mimoLanguage = ASRLanguage(rawValue: backup.mimoLanguage) ?? .zh
        voiceStandbyLaunchMode = VoiceStandbyLaunchMode.normalized(rawValue: backup.voiceStandbyLaunchMode)
    }

    func makePolisher() -> Polisher {
        if useCloud {
            return ShuoshuoCloudPipeline(
                config: .init(
                    baseURL: cloudBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                    apiKey: cloudAPIKey.trimmingCharacters(in: .whitespacesAndNewlines),
                    quickModel: quickModel,
                    proModel: proModel,
                    pipelineMode: cloudPipelineMode,
                    speechRecognitionModel: speechRecognitionModel
                )
            )
        }
        return OnDevicePolisher()
    }

    func makeTranscriber() -> Transcriber {
        switch speechRecognitionModel {
        case .doubaoStreaming:
            return DoubaoStreamingASRTranscriber(
                config: .init(
                    apiKey: doubaoAPIKey,
                    authMode: doubaoAuthMode,
                    appID: doubaoAppID,
                    accessToken: doubaoAccessToken,
                    mode: doubaoASRMode,
                    resourceID: doubaoResourceID,
                    language: doubaoLanguage,
                    enableDDC: doubaoEnableDDC,
                    hotwordTableName: doubaoHotwordTableName
                )
            )
        case .xiaomiMimoASR:
            return XiaomiMiMoASRTranscriber(
                config: .init(
                    baseURL: normalizedMiMoBaseURL,
                    apiKey: mimoAPIKey.trimmingCharacters(in: .whitespacesAndNewlines),
                    model: SpeechRecognitionModel.xiaomiMimoASR.asrModelID,
                    language: mimoLanguage
                )
            )
        }
    }

    private var normalizedMiMoBaseURL: String {
        let configured = mimoBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if configured.isEmpty {
            return "https://api.xiaomimimo.com/v1"
        }
        return configured
    }
}
