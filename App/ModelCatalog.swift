import Foundation

// MARK: - 思考深度

/// 映射到 OpenAI 兼容接口的两个参数：
/// thinking: {type: enabled/disabled} 和 reasoning_effort: high/max
enum ThinkingDepth: String, CaseIterable, Identifiable, Codable {
    case auto
    case off
    case high
    case max

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "默认"
        case .off: return "关闭"
        case .high: return "高"
        case .max: return "最高"
        }
    }

    /// 列表里的一行短说明
    var summary: String {
        switch self {
        case .auto: return "不传参数，用服务端默认值"
        case .off: return "关闭思考，回答最快"
        case .high: return "reasoning_effort = high"
        case .max: return "reasoning_effort = max，最慢最贵"
        }
    }

    var detail: String {
        switch self {
        case .auto: return "不发送思考参数，用服务端默认值（自定义接口最安全）"
        case .off: return "显式关闭思考，回答更快，适合闲聊和简单操作"
        case .high: return "开启思考，effort=high，适合写代码、做数学、规划步骤"
        case .max: return "开启思考，effort=max，最慢最贵，留给硬问题"
        }
    }

    /// 发给服务端的 reasoning_effort
    var effort: String? {
        switch self {
        case .high: return "high"
        case .max: return "max"
        case .auto, .off: return nil
        }
    }

    /// 发给服务端的 thinking.type；nil 表示不带这个字段
    var thinkingEnabled: Bool? {
        switch self {
        case .off: return false
        case .high, .max: return true
        case .auto: return nil
        }
    }
}

// MARK: - 模型预设

struct ModelOption: Identifiable, Hashable {
    var id: String { value }
    let value: String
    let title: String
    let note: String

    var display: String { title.isEmpty ? value : "\(title)（\(value)）" }
}

enum ModelCatalog {
    static func options(for provider: Provider) -> [ModelOption] {
        switch provider {
        case .deepseek:
            return [
                ModelOption(value: "deepseek-flash",
                            title: "V4.1 Flash",
                            note: "多模态，1M 上下文，快且便宜，日常首选"),
                ModelOption(value: "deepseek-v4-pro",
                            title: "V4 Pro",
                            note: "旗舰，1M 上下文，纯文本，复杂任务更强"),
                ModelOption(value: "deepseek-v4-flash",
                            title: "V4 Flash（旧名）",
                            note: "已路由到 V4.1 Flash，老代码兼容用"),
                ModelOption(value: "deepseek-chat",
                            title: "deepseek-chat（旧别名）",
                            note: "2026-07-24 已停用，仅在老账号上可能还能用"),
                ModelOption(value: "deepseek-reasoner",
                            title: "deepseek-reasoner（旧别名）",
                            note: "2026-07-24 已停用，思考模式请用上面的模型 + 思考深度")
            ]

        case .ark:
            return [
                ModelOption(value: "doubao-seed-1-6-250615",
                            title: "豆包 Seed 1.6",
                            note: "方舟主力模型，支持思考模式"),
                ModelOption(value: "doubao-1-5-vision-pro-32k-250115",
                            title: "豆包 Vision Pro 32k",
                            note: "能读图，配合「把图片一起发给模型」用")
            ]

        case .custom:
            return []
        }
    }

    static func title(for model: String, provider: Provider) -> String {
        options(for: provider).first(where: { $0.value == model })?.title ?? model
    }
}