import Foundation

// MARK: - 一段对话

struct Conversation: Identifiable, Codable, Hashable {
    static let defaultTitle = "新对话"

    var id = UUID()
    var title: String = Conversation.defaultTitle
    var createdAt = Date()
    var updatedAt = Date()
    var messages: [ChatMessage] = []

    /// 列表里显示的那行灰色小字
    var preview: String {
        if let last = messages.last(where: { $0.role == .user && !$0.text.isEmpty }) {
            let text = last.text
                .replacingOccurrences(of: "\n", with: " ")
                .components(separatedBy: "【图片里识别到的文字】")
                .first ?? last.text
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if messages.isEmpty { return "还没有消息" }
        return "\(messages.count) 条消息"
    }

    var dateLabel: String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        if calendar.isDateInToday(updatedAt) {
            formatter.dateFormat = "HH:mm"
        } else if calendar.isDateInYesterday(updatedAt) {
            return "昨天"
        } else {
            formatter.dateFormat = "MM-dd"
        }
        return formatter.string(from: updatedAt)
    }
}

// MARK: - 落盘

enum ConversationStorage {
    private static let fileName = "conversations.json"
    private static let limit = 60

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent(fileName)
    }

    static func load() -> [Conversation] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        guard let list = try? decoder.decode([Conversation].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [Conversation]) {
        let trimmed = list.prefix(limit).map { conversation -> Conversation in
            var copy = conversation
            // 图片只留缩略用的 JPEG，去掉发请求才需要的 payload
            for index in copy.messages.indices {
                copy.messages[index].imagePayload = nil
            }
            return copy
        }
        guard let data = try? JSONEncoder().encode(Array(trimmed)) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}