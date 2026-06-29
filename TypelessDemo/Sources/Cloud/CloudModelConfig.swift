import Foundation

/// 云端编排模式。参考闪电说的“速度优先 / 智能平衡 / 智能优先”思路。
enum CloudPipelineMode: String, CaseIterable, Identifiable {
    case fast = "极速模式"
    case smart = "智能模式"
    case advanced = "高级模式"

    var id: String { rawValue }

    var description: String {
        switch self {
        case .fast:
            return "只用高级大模型一次出最终文本，省掉快速清洗往返，速度最快，适合绝大多数输入。"
        case .smart:
            return "先调用快速大模型，遇到长内容或复杂场景时自动升级高级大模型。"
        case .advanced:
            return "快速清洗后总是调用高级大模型，适合大段语音、邮件和笔记。"
        }
    }
}

/// 语音识别模型选择。
/// 按当前产品路线只保留豆包流式 ASR 和小米 MiMo ASR 两个入口。
enum SpeechRecognitionModel: String, CaseIterable, Identifiable {
    case doubaoStreaming = "豆包流式语音识别 2.0"
    case xiaomiMimoASR = "小米 MiMo-V2.5-ASR"

    var id: String { rawValue }

    var badge: String {
        switch self {
        case .doubaoStreaming:
            return "WebSocket 流式"
        case .xiaomiMimoASR:
            return "HTTP 非流式"
        }
    }

    var isLocal: Bool {
        false
    }

    var isOpenAICompatibleASR: Bool {
        false
    }

    var asrModelID: String {
        switch self {
        case .doubaoStreaming:
            return "bigmodel"
        case .xiaomiMimoASR:
            return "mimo-v2.5-asr"
        }
    }
}

enum DoubaoASRMode: String, CaseIterable, Identifiable {
    case bigmodelAsync = "bigmodel_async"
    case bigmodelNoStream = "bigmodel_nostream"
    case bigmodel = "bigmodel"

    var id: String { rawValue }

    var endpoint: String {
        "wss://openspeech.bytedance.com/api/v3/sauc/\(rawValue)"
    }

    var description: String {
        switch self {
        case .bigmodelAsync:
            return "双向流式优化版，只有结果变化时返回，推荐实时输入。"
        case .bigmodelNoStream:
            return "流式输入版，准确率更高，通常在音频超过 15 秒或结束包后返回。"
        case .bigmodel:
            return "双向流式基础版，每输入一个音频包返回一个包。"
        }
    }
}

enum DoubaoAuthMode: String, CaseIterable, Identifiable {
    case appIDAndAccessToken = "App ID + Access Token"
    case apiKey = "X-Api-Key"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .appIDAndAccessToken:
            return "闪电说同款：App ID + Access Token"
        case .apiKey:
            return "新版控制台：X-Api-Key"
        }
    }

    var helpText: String {
        switch self {
        case .appIDAndAccessToken:
            return "在火山引擎豆包语音应用详情页底部获取 App ID 和 Access Token。"
        case .apiKey:
            return "在新版豆包语音控制台 API Keys 页面获取 X-Api-Key。"
        }
    }
}

enum DoubaoASRResource: String, CaseIterable, Identifiable {
    case seedASRDuration = "volc.seedasr.sauc.duration"
    case seedASRConcurrent = "volc.seedasr.sauc.concurrent"
    case bigASRDuration = "volc.bigasr.sauc.duration"
    case bigASRConcurrent = "volc.bigasr.sauc.concurrent"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .seedASRDuration:
            return "Seed-ASR 2.0 小时版"
        case .seedASRConcurrent:
            return "Seed-ASR 2.0 并发版"
        case .bigASRDuration:
            return "BigASR 1.0 小时版"
        case .bigASRConcurrent:
            return "BigASR 1.0 并发版"
        }
    }
}

enum ASRLanguage: String, CaseIterable, Identifiable {
    case auto = "auto"
    case zh = "zh"
    case en = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自动识别"
        case .zh: return "中文"
        case .en: return "英文"
        }
    }
}

/// 常用 OpenAI-compatible 文本模型预设。用户仍可手动输入任意模型名。
enum LLMModelPreset: String, CaseIterable, Identifiable {
    case gpt4oMini = "gpt-4o-mini"
    case deepseekChat = "deepseek-chat"
    case geminiFlash = "gemini-2.5-flash"
    case qwenPlus = "qwen-plus"
    case mimoV25 = "mimo-v2.5"
    case mimoV25Pro = "mimo-v2.5-pro"

    var id: String { rawValue }
}

struct OpenAICompatibleConfig: Equatable {
    var baseURL: String
    var apiKey: String
    var quickModel: String
    var proModel: String
    var pipelineMode: CloudPipelineMode
    var speechRecognitionModel: SpeechRecognitionModel
}
