import Foundation
import UIKit

// MARK: - 一次工具调用

struct ToolCall: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var arguments: String
}

// MARK: - 一条消息

struct ChatMessage: Identifiable, Hashable, Codable {
    enum Role: String, Codable {
        case system
        case user
        case assistant
        case tool
    }

    var id = UUID()
    var role: Role
    var text: String
    var imageJPEG: Data?
    /// 发给视觉模型时用的 data URL（只在本地使用，不会持久化）
    var imagePayload: String?
    var toolCalls: [ToolCall]?
    /// 这一轮的思维链。带工具调用时必须回传给模型，否则会 400
    var reasoning: String?
    var toolCallID: String?
    var toolName: String?
    /// 这条回答是哪个模型生成的，显示在气泡下方
    var modelLabel: String?
    var pending: Bool = false
    var createdAt = Date()
}

// MARK: - 图片预处理

enum ImageTools {
    /// 压到最长边 1280、JPEG 0.7，既省流量也省 token
    static func prepare(_ data: Data, maxEdge: CGFloat = 1280, quality: CGFloat = 0.7) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxEdge / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: quality)
    }
}
