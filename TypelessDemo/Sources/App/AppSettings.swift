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
}

/// 应用设置（持久化到 UserDefaults）。云端 Key 仅存本地。
final class AppSettings: ObservableObject {
    @Published var useCloud: Bool {
        didSet { defaults.set(useCloud, forKey: Keys.useCloud) }
    }
    @Published var locale: String {
        didSet { defaults.set(locale, forKey: Keys.locale) }
    }
    @Published var scene: PolishScene {
        didSet { defaults.set(scene.rawValue, forKey: Keys.scene) }
    }
    @Published var cloudBaseURL: String {
        didSet { defaults.set(cloudBaseURL, forKey: Keys.cloudBaseURL) }
    }
    @Published var cloudAPIKey: String {
        didSet { defaults.set(cloudAPIKey, forKey: Keys.cloudAPIKey) }
    }
    @Published var speechRecognitionModel: SpeechRecognitionModel {
        didSet { defaults.set(speechRecognitionModel.rawValue, forKey: Keys.speechRecognitionModel) }
    }
    @Published var cloudPipelineMode: CloudPipelineMode {
        didSet { defaults.set(cloudPipelineMode.rawValue, forKey: Keys.cloudPipelineMode) }
    }
    @Published var quickModel: String {
        didSet { defaults.set(quickModel, forKey: Keys.quickModel) }
    }
    @Published var proModel: String {
        didSet { defaults.set(proModel, forKey: Keys.proModel) }
    }
    @Published var doubaoAPIKey: String {
        didSet { defaults.set(doubaoAPIKey, forKey: Keys.doubaoAPIKey) }
    }
    @Published var doubaoAuthMode: DoubaoAuthMode {
        didSet { defaults.set(doubaoAuthMode.rawValue, forKey: Keys.doubaoAuthMode) }
    }
    @Published var doubaoAppID: String {
        didSet { defaults.set(doubaoAppID, forKey: Keys.doubaoAppID) }
    }
    @Published var doubaoAccessToken: String {
        didSet { defaults.set(doubaoAccessToken, forKey: Keys.doubaoAccessToken) }
    }
    @Published var doubaoASRMode: DoubaoASRMode {
        didSet { defaults.set(doubaoASRMode.rawValue, forKey: Keys.doubaoASRMode) }
    }
    @Published var doubaoResourceID: String {
        didSet { defaults.set(doubaoResourceID, forKey: Keys.doubaoResourceID) }
    }
    @Published var doubaoLanguage: ASRLanguage {
        didSet { defaults.set(doubaoLanguage.rawValue, forKey: Keys.doubaoLanguage) }
    }
    @Published var doubaoEnableDDC: Bool {
        didSet { defaults.set(doubaoEnableDDC, forKey: Keys.doubaoEnableDDC) }
    }
    @Published var doubaoHotwordTableName: String {
        didSet { defaults.set(doubaoHotwordTableName, forKey: Keys.doubaoHotwordTableName) }
    }
    @Published var mimoBaseURL: String {
        didSet { defaults.set(mimoBaseURL, forKey: Keys.mimoBaseURL) }
    }
    @Published var mimoAPIKey: String {
        didSet { defaults.set(mimoAPIKey, forKey: Keys.mimoAPIKey) }
    }
    @Published var mimoLanguage: ASRLanguage {
        didSet { defaults.set(mimoLanguage.rawValue, forKey: Keys.mimoLanguage) }
    }

    private let defaults = UserDefaults.standard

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
            mimoLanguage: mimoLanguage.rawValue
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
        defaults.synchronize()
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
