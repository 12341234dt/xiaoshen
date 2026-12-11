import Foundation
import Combine

// MARK: - 一条记忆

struct MemoryItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var text: String
    var source: String = "手动"
    var enabled: Bool = true
    var createdAt: Date = Date()

    var dateLabel: String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f.string(from: createdAt)
    }
}

// MARK: - 记忆库

/// 跨对话生效的长期记忆。存在本地 UserDefaults，不上传任何服务器。
final class MemoryStore: ObservableObject {
    static let shared = MemoryStore()

    @Published private(set) var items: [MemoryItem] = []
    @Published var autoCapture: Bool = true {
        didSet { defaults.set(autoCapture, forKey: Keys.autoCapture) }
    }
    /// 正在从对话里提取记忆，UI 可以显示一个小转圈
    @Published var isExtracting = false

    private let defaults = UserDefaults.standard
    private let limit = 200

    private enum Keys {
        static let items = "memory.items.v1"
        static let autoCapture = "memory.autoCapture"
    }

    private init() {
        if let data = defaults.data(forKey: Keys.items),
           let decoded = try? JSONDecoder().decode([MemoryItem].self, from: data) {
            items = decoded
        }
        autoCapture = defaults.object(forKey: Keys.autoCapture) as? Bool ?? true
    }

    // MARK: 读

    var enabledItems: [MemoryItem] { items.filter(\.enabled) }

    /// 拼进 system prompt 的那一段。没有记忆时返回空串。
    var promptBlock: String {
        let list = enabledItems
        guard !list.isEmpty else { return "" }
        let lines = list.map { "- \($0.text)" }.joined(separator: "\n")
        return """
        【关于用户的长期记忆】
        \(lines)
        （这些是用户允许你长期记住的信息，回答时自然地用上；不要在开头复述这份清单，也不要每次都说“根据我的记忆”。）
        """
    }

    // MARK: 写

    @discardableResult
    func add(_ text: String, source: String = "手动") -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !contains(value) else { return false }
        items.insert(MemoryItem(text: value, source: source), at: 0)
        if items.count > limit { items = Array(items.prefix(limit)) }
        persist()
        return true
    }

    func contains(_ text: String) -> Bool {
        let key = normalize(text)
        return items.contains { normalize($0.text) == key }
    }

    func update(_ id: UUID, text: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        items[index].text = value
        persist()
    }

    func toggle(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].enabled.toggle()
        persist()
    }

    func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    func delete(at offsets: IndexSet) {
        items.remove(atOffsets: offsets)
        persist()
    }

    func removeAll() {
        items.removeAll()
        persist()
    }

    /// 给模型展示用的一行行文本
    func dump() -> String {
        guard !items.isEmpty else { return "记忆是空的。" }
        return items.map { "\($0.enabled ? "•" : "（已停用）") \($0.text)" }.joined(separator: "\n")
    }

    // MARK: 自动提取

    /// 一轮对话结束后，让模型顺手提炼值得长期记住的信息。
    func capture(from messages: [ChatMessage]) async {
        guard autoCapture, !isExtracting else { return }

        let recent = messages
            .filter { $0.role == .user || $0.role == .assistant }
            .filter { !$0.text.isEmpty }
            .suffix(6)
        guard recent.count >= 2 else { return }

        let settings = AppSettings.shared
        let provider = settings.provider
        let config = settings.config(for: provider)
        let key = settings.apiKey(for: provider)
        guard !key.isEmpty else { return }

        let transcript = recent.map { message in
            let who = message.role == .user ? "用户" : "助理"
            return "\(who)：\(String(message.text.prefix(400)))"
        }.joined(separator: "\n")

        let known = enabledItems.prefix(40).map { "- \($0.text)" }.joined(separator: "\n")

        let system = """
        你是一个记忆整理器。从对话里找出「值得跨对话长期记住」的用户信息：身份、年龄、所在地、长期偏好、习惯、正在做的事、重要约定、明确要求记住的内容。
        规则：
        1. 只提取用户亲口说过的、稳定的事实，不要猜测，不要把一次性的临时任务当成长期记忆。
        2. 不要重复已知记忆。
        3. 最多 3 条，每条不超过 30 个字，中文陈述句。
        4. 只输出 JSON 字符串数组，例如 ["用户喜欢喝冰美式","用户在做 iOS 开发"]，没有值得记的就输出 []。
        不要输出任何解释、markdown、代码块。
        """

        let user = """
        已知记忆：
        \(known.isEmpty ? "（无）" : known)

        对话：
        \(transcript)
        """

        isExtracting = true
        defer { isExtracting = false }

        do {
            let answer = try await LLMClient.shared.complete(
                messages: [
                    APIMessage(role: "system", content: .text(system)),
                    APIMessage(role: "user", content: .text(user))
                ],
                baseURL: config.baseURL,
                apiKey: key,
                model: config.model
            )
            store(parsed: answer)
        } catch {
            // 自动记忆失败不打扰用户
        }
    }

    private func store(parsed answer: String) {
        guard let start = answer.firstIndex(of: "["),
              let end = answer.lastIndex(of: "]"),
              start <= end else { return }
        let json = String(answer[start...end])
        guard let data = json.data(using: .utf8),
              let list = try? JSONDecoder().decode([String].self, from: data) else { return }

        var added = 0
        for text in list.prefix(3) {
            if add(text, source: "自动") { added += 1 }
        }
        if added > 0 { persist() }
    }

    // MARK: 内部

    private func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .punctuationCharacters)
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: Keys.items)
    }
}