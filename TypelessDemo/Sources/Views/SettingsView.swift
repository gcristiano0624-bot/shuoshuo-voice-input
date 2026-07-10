import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var showDoubaoAdvanced = false
    @State private var showDebugLog = false
    @State private var debugLog: [String] = []
    @State private var copyFeedback: String?
    @State private var showDictionaryManager = false
    @State private var dictTermCount = 0
    @State private var dictPendingCount = 0
    @State private var showConfigImporter = false
    @State private var showConfigExporter = false
    @State private var configExportDocument = SettingsConfigurationDocument(data: Data())
    @State private var configFeedback: String?

    private var debugLogSection: some View {
        Section {
            Toggle("显示调试日志", isOn: $showDebugLog)
                .onChange(of: showDebugLog) { _, isOn in
                    if isOn { debugLog = ShuoshuoSharedStore.debugLog() }
                }
            if showDebugLog {
                if debugLog.isEmpty {
                    Text("暂无日志。仅保留最近 7 天记录用于定位问题。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(debugLog.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Button {
                    debugLog = ShuoshuoSharedStore.debugLog()
                } label: {
                    Label("刷新日志", systemImage: "arrow.clockwise")
                }
                if !debugLog.isEmpty {
                    Button {
                        copyLogs()
                    } label: {
                        Label("复制全部日志", systemImage: "doc.on.doc")
                    }
                    if let copyFeedback {
                        Text(copyFeedback)
                            .font(.caption)
                            .foregroundStyle(copyFeedback.hasPrefix("复制失败") ? .red : .green)
                    }
                    ShareLink(
                        item: logText,
                        preview: SharePreview("说说 调试日志.txt")
                    ) {
                        Label("分享日志文件", systemImage: "square.and.arrow.up")
                    }
                    Button("清空日志", role: .destructive) {
                        ShuoshuoSharedStore.clearDebugLog()
                        debugLog = []
                    }
                }
            }
        } header: {
            Text("调试日志")
        } footer: {
            Text("默认隐藏。仅保留最近 7 天记录，用于排查录音/ASR/LLM 链路问题。可复制或分享后发给开发者定位。")
        }
    }

    private var logText: String {
        debugLog.joined(separator: "\n")
    }

    private func copyLogs() {
        let joined = debugLog.joined(separator: "\n")
        UIPasteboard.general.string = joined
        // 读回校验：iOS 在某些上下文下写入剪贴板会静默失败。
        let readBack = UIPasteboard.general.string
        if readBack == joined {
            copyFeedback = "已复制 \(debugLog.count) 行日志到剪贴板"
        } else {
            copyFeedback = "复制失败，请改用下方「分享日志文件」"
        }
        let current = copyFeedback
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if copyFeedback == current { copyFeedback = nil }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        RecoveryHistoryView()
                    } label: {
                        Label("最近语音记录", systemImage: "clock.arrow.circlepath")
                    }
                } footer: {
                    Text("保留最近 20 条结果；识别失败时保留录音，可返回首页重新识别。")
                }

                Section {
                    Button {
                        showDictionaryManager = true
                    } label: {
                        HStack {
                            Label("个人词典", systemImage: "character.book.closed")
                            Spacer()
                            HStack(spacing: 6) {
                                Text("\(dictTermCount) 条")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if dictPendingCount > 0 {
                                    Text("\(dictPendingCount) 待确认")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.orange.opacity(0.15), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                } footer: {
                    Text("手动添加易误识别的人名/术语，或导入搜狗/其他输入法词库。键盘检测到修正时会自动收集候选词。")
                }

                Section {
                    Picker("方案", selection: $settings.voiceStandbyLaunchMode) {
                        ForEach(VoiceStandbyLaunchMode.visibleCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(settings.voiceStandbyLaunchMode.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("免跳转方案")
                }

                Section {
                    Button {
                        exportConfiguration()
                    } label: {
                        Label("导出配置文件", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        showConfigImporter = true
                    } label: {
                        Label("导入配置文件", systemImage: "tray.and.arrow.down")
                    }

                    if let configFeedback {
                        Text(configFeedback)
                            .font(.caption)
                            .foregroundStyle(configFeedback.hasPrefix("失败") ? .red : .green)
                    }
                } header: {
                    Text("配置备份")
                } footer: {
                    Text("配置文件会包含 ASR、LLM、Base URL 和 API Key。重装前可先导出，导入后请妥善保管该 JSON 文件。")
                }

                Section("识别语言") {
                    Picker("语言", selection: $settings.locale) {
                        ForEach(AppSettings.availableLocales, id: \.0) { code, name in
                            Text(name).tag(code)
                        }
                    }
                }

                Section {
                    Picker("语音识别模型", selection: $settings.speechRecognitionModel) {
                        ForEach(SpeechRecognitionModel.allCases) { model in
                            Text("\(model.rawValue) · \(model.badge)").tag(model)
                        }
                    }
                    Text("当前只保留豆包流式语音识别和小米 MiMo-V2.5-ASR 两个入口。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("语音识别模型")
                }

                if settings.speechRecognitionModel == .doubaoStreaming {
                    doubaoASRSection
                }

                if settings.speechRecognitionModel == .xiaomiMimoASR {
                    mimoASRSection
                }

                Section("归纳场景") {
                    Picker("场景", selection: $settings.scene) {
                        ForEach(PolishScene.allCases) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }
                    .pickerStyle(.menu)
                    Text(settings.scene.styleHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Toggle("使用云端润色", isOn: $settings.useCloud)
                } header: {
                    Text("AI 归纳引擎")
                } footer: {
                    Text(settings.useCloud
                         ? "⚠️ 云端模式会把识别文本发送到所配置的服务商，敏感内容请关闭。"
                         : "端侧模式：优先使用 Apple Intelligence 本地模型，不支持时降级为规则清理，数据不出设备。")
                }

                if settings.useCloud {
                    Section {
                        Picker("编排模式", selection: $settings.cloudPipelineMode) {
                            ForEach(CloudPipelineMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        Text(settings.cloudPipelineMode.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("整理编排")
                    } footer: {
                        Text("语音识别模型在上方单独配置；这里控制 Quick/Pro LLM 的整理策略。")
                    }

                    Section("云端配置 (OpenAI 兼容)") {
                        TextField("Base URL", text: $settings.cloudBaseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("API Key", text: $settings.cloudAPIKey)
                        Text("支持填写到 `/v1`，也支持直接填写完整接口地址 `/v1/chat/completions`。Quick / Pro 都只走这里的 Base URL 和 API Key。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Section {
                        Picker("预设", selection: $settings.quickModel) {
                            ForEach(LLMModelPreset.allCases) { preset in
                                Text(preset.rawValue).tag(preset.rawValue)
                            }
                        }
                        TextField("快速大模型", text: $settings.quickModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Text("用于低延迟清洗：去口水词、断句、补标点、处理改口。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("快速大模型")
                    }

                    Section {
                        Picker("预设", selection: $settings.proModel) {
                            ForEach(LLMModelPreset.allCases) { preset in
                                Text(preset.rawValue).tag(preset.rawValue)
                            }
                        }
                        TextField("高级大模型", text: $settings.proModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Text("用于大段语音的理解、归纳、结构化与最终 说说风格输出。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("高级大模型")
                    }
                }

                Section {
                    Text("ASR 路线已收敛为豆包流式语音识别和小米 MiMo-V2.5-ASR。豆包 WebSocket 二进制协议已预留配置入口，小米 MiMo 支持直接上传 WAV 识别。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("关于")
                }

                debugLogSection
            }
            .navigationTitle("设置")
            .sheet(isPresented: $showDictionaryManager) {
                DictionaryManagerView()
            }
            .fileImporter(
                isPresented: $showConfigImporter,
                allowedContentTypes: [.json]
            ) { result in
                importConfiguration(result)
            }
            .fileExporter(
                isPresented: $showConfigExporter,
                document: configExportDocument,
                contentType: .json,
                defaultFilename: "shuoshuo-config.json"
            ) { result in
                switch result {
                case .success:
                    setConfigFeedback("已导出配置文件")
                case .failure(let error):
                    setConfigFeedback("失败：\(error.localizedDescription)")
                }
            }
            .onAppear {
                if showDebugLog { debugLog = ShuoshuoSharedStore.debugLog() }
                reloadDictCounts()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func reloadDictCounts() {
        dictTermCount = PersonalDictionary.totalCount
        dictPendingCount = PersonalDictionary.pendingCount
    }

    private func exportConfiguration() {
        do {
            configExportDocument = SettingsConfigurationDocument(data: try settings.exportConfigurationData())
            showConfigExporter = true
        } catch {
            setConfigFeedback("失败：\(error.localizedDescription)")
        }
    }

    private func importConfiguration(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let data = try Data(contentsOf: url)
            try settings.importConfigurationData(data)
            setConfigFeedback("已导入配置文件")
        } catch {
            setConfigFeedback("失败：\(error.localizedDescription)")
        }
    }

    private func setConfigFeedback(_ message: String) {
        configFeedback = message
        let current = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if configFeedback == current {
                configFeedback = nil
            }
        }
    }

    private var doubaoASRSection: some View {
        Section {
            Picker("配置方式", selection: $settings.doubaoAuthMode) {
                ForEach(DoubaoAuthMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            Text(settings.doubaoAuthMode.helpText)
                .font(.caption)
                .foregroundStyle(.secondary)

            if settings.doubaoAuthMode == .appIDAndAccessToken {
                TextField("App ID", text: $settings.doubaoAppID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Access Token", text: $settings.doubaoAccessToken)
            } else {
                SecureField("X-Api-Key", text: $settings.doubaoAPIKey)
            }

            Picker("ASR Mode", selection: $settings.doubaoASRMode) {
                ForEach(DoubaoASRMode.allCases) { mode in
                    Text(doubaoModeLabel(mode)).tag(mode)
                }
            }
            Text(settings.doubaoASRMode.description)
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("Model Version", selection: $settings.doubaoResourceID) {
                ForEach(DoubaoASRResource.allCases) { resource in
                    Text(resource.label).tag(resource.rawValue)
                }
            }

            Picker("Language", selection: $settings.doubaoLanguage) {
                ForEach(ASRLanguage.allCases) { language in
                    Text(language.displayName).tag(language)
                }
            }

            DisclosureGroup("高级设置", isExpanded: $showDoubaoAdvanced) {
                TextField("X-Api-Resource-Id", text: $settings.doubaoResourceID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle("启用语义顺滑 DDC", isOn: $settings.doubaoEnableDDC)
                TextField("热词表名称（可选）", text: $settings.doubaoHotwordTableName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Text("Endpoint：\(settings.doubaoASRMode.endpoint)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("豆包流式语音识别")
        } footer: {
            Text("按闪电说的理解方式：创建火山引擎豆包语音应用，选择“豆包流式语音识别模型 2.0 小时版”，填 App ID 和 Access Token；默认 Model Version 对应 Seed-ASR 2.0 小时版。当前已预留配置入口，完整 WebSocket 二进制协议下一步接入。")
        }
    }

    private func doubaoModeLabel(_ mode: DoubaoASRMode) -> String {
        switch mode {
        case .bigmodelNoStream:
            return "准确率优先（bigmodel_nostream）"
        case .bigmodelAsync:
            return "速度优先（bigmodel_async）"
        case .bigmodel:
            return "实时部分结果（bigmodel）"
        }
    }

    private var mimoASRSection: some View {
        Section {
            TextField("Base URL", text: $settings.mimoBaseURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("API Key", text: $settings.mimoAPIKey)
            Text("模型：\(SpeechRecognitionModel.xiaomiMimoASR.asrModelID)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("Language", selection: $settings.mimoLanguage) {
                ForEach(ASRLanguage.allCases) { language in
                    Text(language.displayName).tag(language)
                }
            }
        } header: {
            Text("小米 MiMo ASR")
        } footer: {
            Text("MiMo-V2.5-ASR 使用独立的 ASR 配置。这里同样支持填写到 `/v1`，也支持直接填写完整接口地址 `/v1/chat/completions`；音频以 data:audio/wav;base64 传入，支持 auto / zh / en。")
        }
    }
}

private struct SettingsConfigurationDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
