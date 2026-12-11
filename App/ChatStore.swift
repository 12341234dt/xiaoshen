import Foundation
import Combine
import UIKit

@MainActor
final class ChatStore: ObservableObject {
    @Published var messages: [ChatMessage] = [] {
        didSet { scheduleSave() }
    }
    @Published var isBusy = false
    @Published var errorText: String?
    @Published var draft: String = ""
    @Published var scrollTick = 0

    /// 当前这段对话用哪个模型，聊天顶部随时可切
    @Published var provider: Provider = AppSettings.shared.provider {
        didSet { AppSettings.shared.provider = provider }
    }

    /// 所有会话，新的在最前面
    @Published private(set) var conversations: [Conversation] = []
    @Published private(set) var currentID: UUID = UUID()

    private let settings = AppSettings.shared
    private var running = false
    private var saveTask: Task<Void, Never>?

    init() {
        let loaded = ConversationStorage.load()
        if let first = loaded.first {
            conversations = loaded
            currentID = first.id
            messages = first.messages
        } else {
            let fresh = Conversation()
            conversations = [fresh]
            currentID = fresh.id
        }
    }

    // MARK: - 当前会话

    var currentTitle: String {
        conversations.first(where: { $0.id == currentID })?.title ?? "小深"
    }

    var sortedConversations: [Conversation] {
        conversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    func rename(_ id: UUID, to title: String) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        conversations[index].title = value.isEmpty ? Conversation.defaultTitle : value
        saveNow()
    }

    func open(_ conversation: Conversation) {
        guard !running, conversation.id != currentID else { return }
        persistCurrent()
        currentID = conversation.id
        messages = conversation.messages
        errorText = nil
        saveNow()
    }

    func delete(_ conversation: Conversation) {
        guard !running else { return }
        conversations.removeAll { $0.id == conversation.id }

        if conversation.id == currentID {
            if let next = conversations.first {
                currentID = next.id
                messages = next.messages
            } else {
                let fresh = Conversation()
                conversations = [fresh]
                currentID = fresh.id
                messages = []
            }
            errorText = nil
        }
        saveNow()
    }

    // MARK: - UI 只显示这些

    /// 隐藏 system / tool / 空的工具请求消息
    var visibleMessages: [ChatMessage] {
        messages.filter { message in
            switch message.role {
            case .system, .tool:
                return false
            case .assistant:
                if message.text.isEmpty && message.pending == false { return false }
                return true
            case .user:
                return true
            }
        }
    }

    // MARK: - 新对话

    func newChat() {
        guard !running else { return }
        persistCurrent()
        let fresh = Conversation()
        conversations.insert(fresh, at: 0)
        currentID = fresh.id
        messages = []
        errorText = nil
        saveNow()
    }

    func send(_ text: String, image: Data? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || image != nil else { return }
        draft = ""
        Task { await run(trimmed, image: image) }
    }

    // MARK: - 主循环：流式输出 → 工具调用 → 再输出

    private func run(_ text: String, image: Data?) async {
        guard !running else { return }
        running = true
        isBusy = true
        errorText = nil
        defer {
            running = false
            isBusy = false
        }

        var userText = text
        var payload: String?
        var preparedImage: Data?

        let activeProvider = provider
        let config = settings.config(for: activeProvider)
        let apiKey = settings.apiKey(for: activeProvider)

        guard !apiKey.isEmpty else {
            errorText = "还没填 \(activeProvider.shortTitle) 的 API Key，点聊天顶部的提示去填。"
            persistCurrent()
            saveNow()
            return
        }

        if let image {
            let compressed = ImageTools.prepare(image) ?? image
            preparedImage = compressed

            let recognized = (try? await OCR.recognize(data: compressed)) ?? ""
            if !recognized.isEmpty {
                userText += "\n\n【图片里识别到的文字】\n\(recognized)"
            }
            if settings.sendImages {
                payload = "data:image/jpeg;base64,\(compressed.base64EncodedString())"
            }
        }

        messages.append(ChatMessage(role: .user, text: userText, imageJPEG: preparedImage, imagePayload: payload))
        messages.append(ChatMessage(role: .assistant, text: "", modelLabel: "\(activeProvider.shortTitle) · \(config.model)", pending: true))
        var index = messages.count - 1

        for _ in 0..<6 {
            do {
                let result = try await LLMClient.shared.stream(
                    messages: apiMessages(),
                    tools: ToolRegistry.shared.schemas,
                    baseURL: config.baseURL,
                    apiKey: apiKey,
                    model: config.model,
                    effort: config.thinking.effort,
                    thinkingEnabled: config.thinking.thinkingEnabled,
                    onDelta: { [weak self] piece in
                        guard let self else { return }
                        guard index < self.messages.count else { return }
                        self.messages[index].text += piece
                        self.scrollTick += 1
                    }
                )

                guard index < messages.count else { break }
                messages[index].pending = false
                if !result.content.isEmpty {
                    messages[index].text = result.content
                }
                messages[index].toolCalls = result.toolCalls.isEmpty ? nil : result.toolCalls
                messages[index].reasoning = result.reasoning.isEmpty ? nil : result.reasoning

                guard !result.toolCalls.isEmpty else { break }

                // 执行工具，把结果作为 tool 消息塞回上下文
                for call in result.toolCalls {
                    let output = await ToolRegistry.shared.run(name: call.name, arguments: call.arguments)
                    messages.append(ChatMessage(
                        role: .tool,
                        text: output,
                        toolCallID: call.id,
                        toolName: call.name
                    ))
                }

                // 给下一轮准备一条新的 assistant 占位
                messages.append(ChatMessage(role: .assistant, text: "", modelLabel: "\(activeProvider.shortTitle) · \(config.model)", pending: true))
                index = messages.count - 1
            } catch {
                if index < messages.count {
                    messages[index].pending = false
                    if messages[index].text.isEmpty {
                        messages.remove(at: index)
                    }
                }
                errorText = error.localizedDescription
                break
            }
        }

        if index < messages.count {
            messages[index].pending = false
            if messages[index].text.isEmpty, messages[index].toolCalls == nil {
                messages.remove(at: index)
            }
        }

        persistCurrent()
        saveNow()

        // 自动记忆：放到后台跑，不拖慢输入
        if MemoryStore.shared.autoCapture {
            let snapshot = messages
            Task { await MemoryStore.shared.capture(from: snapshot) }
        }
    }

    // MARK: - 转成 API 消息

    private func apiMessages() -> [APIMessage] {
        var result: [APIMessage] = []

        var prompt = settings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let memory = MemoryStore.shared.promptBlock
        if !memory.isEmpty {
            prompt += "\n\n" + memory
        }
        if !prompt.isEmpty {
            result.append(APIMessage(role: "system", content: .text(prompt)))
        }

        for message in messages {
            switch message.role {
            case .system:
                continue

            case .user:
                if let payload = message.imagePayload {
                    result.append(APIMessage(role: "user", content: .parts([
                        ContentPart(type: "text", text: message.text, image_url: nil),
                        ContentPart(type: "image_url", text: nil, image_url: .init(url: payload))
                    ])))
                } else {
                    result.append(APIMessage(role: "user", content: .text(message.text)))
                }

            case .assistant:
                if message.text.isEmpty && (message.toolCalls?.isEmpty ?? true) { continue }
                let calls = message.toolCalls?.map {
                    APIToolCall(id: $0.id, function: .init(name: $0.name, arguments: $0.arguments))
                }
                result.append(APIMessage(
                    role: "assistant",
                    content: .text(message.text),
                    toolCalls: calls,
                    reasoning: message.reasoning
                ))

            case .tool:
                result.append(APIMessage(
                    role: "tool",
                    content: .text(message.text),
                    toolCallID: message.toolCallID,
                    name: message.toolName
                ))
            }
        }

        return result
    }

    // MARK: - 持久化

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            guard let self else { return }
            if self.running { return }
            self.persistCurrent()
            ConversationStorage.save(self.conversations)
        }
    }

    private func saveNow() {
        persistCurrent()
        ConversationStorage.save(conversations)
    }

    private func persistCurrent() {
        guard let index = conversations.firstIndex(where: { $0.id == currentID }) else { return }
        conversations[index].messages = messages
        conversations[index].updatedAt = Date()

        if conversations[index].title == Conversation.defaultTitle, let title = autoTitle() {
            conversations[index].title = title
        }
    }

    private func autoTitle() -> String? {
        guard let first = messages.first(where: { $0.role == .user }) else { return nil }
        let raw = first.text
            .replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: "【图片里识别到的文字】")
            .first ?? first.text
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(18))
    }
}