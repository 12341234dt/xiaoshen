import Foundation
import SwiftUI

// MARK: - 服务商

enum Provider: String, CaseIterable, Identifiable, Codable {
    case deepseek
    case ark
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .ark: return "豆包（火山方舟）"
        case .custom: return "其他（自己填网址）"
        }
    }

    /// 对话顶部切换器上用的小名
    var shortTitle: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .ark: return "豆包"
        case .custom: return "自定义"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com"
        case .ark: return "https://ark.cn-beijing.volces.com/api/v3"
        case .custom: return ""
        }
    }

    var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-flash"
        case .ark: return "doubao-seed-1-6-250615"
        case .custom: return ""
        }
    }

    var defaultVisionModel: String {
        switch self {
        case .deepseek: return "deepseek-flash"
        case .ark: return "doubao-1-5-vision-pro-32k-250115"
        case .custom: return ""
        }
    }

    var supportsVision: Bool { self == .ark || self == .custom }

    var keychainAccount: String { "api-key-\(rawValue)" }

    var keyHelp: String {
        switch self {
        case .deepseek:
            return "在 platform.deepseek.com 创建，形如 sk-xxxxxxxx"
        case .ark:
            return "在 console.volcengine.com 方舟控制台创建 API Key"
        case .custom:
            return "填任何 OpenAI 兼容接口的 Key，比如 OpenRouter、硅基流动、自建网关"
        }
    }
}

// MARK: - 单个服务商的配置

struct ProviderConfig: Codable, Equatable {
    var baseURL: String
    var model: String
    var visionModel: String
    var supportsVision: Bool
    var thinking: ThinkingDepth = .auto

    init(baseURL: String, model: String, visionModel: String, supportsVision: Bool, thinking: ThinkingDepth = .auto) {
        self.baseURL = baseURL
        self.model = model
        self.visionModel = visionModel
        self.supportsVision = supportsVision
        self.thinking = thinking
    }

    // 老版本存下来的配置没有 thinking 字段，这里兜底成「默认」
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baseURL = try container.decode(String.self, forKey: .baseURL)
        model = try container.decode(String.self, forKey: .model)
        visionModel = try container.decode(String.self, forKey: .visionModel)
        supportsVision = try container.decode(Bool.self, forKey: .supportsVision)
        thinking = (try? container.decode(ThinkingDepth.self, forKey: .thinking)) ?? .auto
    }
}

// MARK: - 全局设置

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    static let defaultPrompt = """
    你是「小深」，一个住在 iPhone / iPad 里的中文 AI 助手。
    回答简洁、直接、口语化，不要客套话。
    当用户的问题需要用到手机上的信息（设备、通讯录、相册、日程、剪贴板），或者需要操作手机（打电话、发短信、打开 App、建提醒）时，先调用对应的工具，再根据工具返回的结果回答。
    工具失败、没有权限、或者这个能力系统不允许时，直接告诉用户原因和怎么开权限，不要编造结果。
    """

    @Published var provider: Provider = .deepseek { didSet { persist() } }
    @Published var configs: [String: ProviderConfig] = [:] { didSet { persist() } }
    @Published var systemPrompt: String = "" { didSet { persist() } }
    @Published var sendImages: Bool = false { didSet { persist() } }

    /// 操控设备用的 WebDriverAgent 地址。默认连本机跑的 WDA；
    /// 想从别的设备控制这台 iPad，就填那台电脑上 Appium 的地址。
    @Published var wdaURL: String = AppSettings.defaultWDAURL { didSet { persist() } }
    /// 允许模型直接动手机 / 平板（关闭后相关工具不会被调用）
    @Published var remoteControlEnabled: Bool = true { didSet { persist() } }

    static let defaultWDAURL = "http://127.0.0.1:8100"

    private let defaults = UserDefaults.standard

    private init() {
        provider = Provider(rawValue: defaults.string(forKey: "provider") ?? "") ?? .deepseek
        if let data = defaults.data(forKey: "configs"),
           let decoded = try? JSONDecoder().decode([String: ProviderConfig].self, from: data) {
            configs = decoded
        }
        systemPrompt = defaults.string(forKey: "systemPrompt") ?? AppSettings.defaultPrompt
        sendImages = defaults.bool(forKey: "sendImages")
        wdaURL = defaults.string(forKey: "wdaURL") ?? AppSettings.defaultWDAURL
        remoteControlEnabled = defaults.object(forKey: "remoteControlEnabled") as? Bool ?? true
    }

    var current: ProviderConfig {
        get {
            configs[provider.rawValue] ?? ProviderConfig(
                baseURL: provider.defaultBaseURL,
                model: provider.defaultModel,
                visionModel: provider.defaultVisionModel,
                supportsVision: provider.supportsVision
            )
        }
        set { configs[provider.rawValue] = newValue }
    }

    func config(for item: Provider) -> ProviderConfig {
        configs[item.rawValue] ?? ProviderConfig(
            baseURL: item.defaultBaseURL,
            model: item.defaultModel,
            visionModel: item.defaultVisionModel,
            supportsVision: item.supportsVision
        )
    }

    func apiKey(for item: Provider) -> String {
        Keychain.get(item.keychainAccount)
    }

    func setAPIKey(_ value: String, for item: Provider) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Keychain.delete(item.keychainAccount)
        } else {
            Keychain.set(trimmed, for: item.keychainAccount)
        }
    }

    var hasKey: Bool { !apiKey(for: provider).isEmpty }

    func hasKey(for item: Provider) -> Bool { !apiKey(for: item).isEmpty }

    func resetAll() {
        provider = .deepseek
        configs = [:]
        systemPrompt = AppSettings.defaultPrompt
        sendImages = false
        wdaURL = AppSettings.defaultWDAURL
        remoteControlEnabled = true
        for item in Provider.allCases { Keychain.delete(item.keychainAccount) }
    }

    private func persist() {
        defaults.set(provider.rawValue, forKey: "provider")
        if let data = try? JSONEncoder().encode(configs) {
            defaults.set(data, forKey: "configs")
        }
        defaults.set(systemPrompt, forKey: "systemPrompt")
        defaults.set(sendImages, forKey: "sendImages")
        defaults.set(wdaURL, forKey: "wdaURL")
        defaults.set(remoteControlEnabled, forKey: "remoteControlEnabled")
    }
}
