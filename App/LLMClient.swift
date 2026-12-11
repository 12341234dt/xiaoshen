import Foundation

// MARK: - 任意 JSON（用来描述工具的 parameters）

enum JSONValue: Encodable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

// MARK: - 请求结构（OpenAI 兼容格式）

struct ContentPart: Encodable {
    struct ImageURL: Encodable { var url: String }

    var type: String
    var text: String?
    var image_url: ImageURL?
}

enum MessageContent: Encodable {
    case text(String)
    case parts([ContentPart])

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let value): try container.encode(value)
        case .parts(let value): try container.encode(value)
        }
    }
}

struct APIToolCall: Encodable {
    struct Function: Encodable {
        var name: String
        var arguments: String
    }

    var id: String
    var type: String = "function"
    var function: Function
}

struct APIMessage: Encodable {
    var role: String
    var content: MessageContent
    var tool_calls: [APIToolCall]?
    var tool_call_id: String?
    var name: String?
    /// 思考模式下的思维链。带工具调用的轮次必须原样回传，否则 DeepSeek 会报 400
    var reasoning_content: String?

    init(role: String,
         content: MessageContent,
         toolCalls: [APIToolCall]? = nil,
         toolCallID: String? = nil,
         name: String? = nil,
         reasoning: String? = nil) {
        self.role = role
        self.content = content
        self.tool_calls = toolCalls
        self.tool_call_id = toolCallID
        self.name = name
        self.reasoning_content = reasoning
    }
}

struct ToolSchema: Encodable {
    struct Function: Encodable {
        var name: String
        var description: String
        var parameters: JSONValue
    }

    var type: String = "function"
    var function: Function
}

struct ChatRequest: Encodable {
    struct Thinking: Encodable {
        var type: String
    }

    var model: String
    var messages: [APIMessage]
    var stream: Bool
    var temperature: Double?
    var tools: [ToolSchema]?
    /// 思考深度：high / max，其它值服务端会自行映射
    var reasoning_effort: String?
    var thinking: Thinking?
}

// MARK: - 返回结构

struct LLMResult {
    var content: String
    var toolCalls: [ToolCall]
    var reasoning: String
}

enum LLMError: LocalizedError {
    case invalidURL
    case missingKey
    case http(Int, String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "接口地址不对，检查设置里的 Base URL。"
        case .missingKey:
            return "还没填 API Key，去设置里填一下。"
        case .http(let code, let body):
            return "接口返回 \(code)：\(body.prefix(300))"
        case .emptyResponse:
            return "模型没有返回内容。"
        }
    }
}

// MARK: - 流式解析用的中间结构

private struct StreamChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable {
            var content: String?
            var reasoning_content: String?
            var tool_calls: [DeltaToolCall]?
        }
        var delta: Delta
        var finish_reason: String?
    }
    var choices: [Choice]
}

private struct DeltaToolCall: Decodable {
    struct Function: Decodable {
        var name: String?
        var arguments: String?
    }
    var index: Int
    var id: String?
    var function: Function?
}

private struct ChatResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            struct Function: Decodable {
                var name: String?
                var arguments: String?
            }
            struct ToolCall: Decodable {
                var id: String?
                var function: Function?
            }
            var content: String?
            var reasoning_content: String?
            var tool_calls: [ToolCall]?
        }
        var message: Message?
    }
    var choices: [Choice]
}

// MARK: - 客户端

final class LLMClient {
    static let shared = LLMClient()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 600
        return URLSession(configuration: config)
    }()

    func endpoint(_ base: String) -> URL? {
        var text = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/chat/completions") { return URL(string: text) }
        return URL(string: text + "/chat/completions")
    }

    private func makeRequest(url: URL, apiKey: String, body: ChatRequest) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    // MARK: 流式对话（带工具）

    func stream(messages: [APIMessage],
                tools: [ToolSchema],
                baseURL: String,
                apiKey: String,
                model: String,
                effort: String? = nil,
                thinkingEnabled: Bool? = nil,
                onDelta: @escaping @MainActor (String) -> Void) async throws -> LLMResult {

        guard !apiKey.isEmpty else { throw LLMError.missingKey }
        guard let url = endpoint(baseURL) else { throw LLMError.invalidURL }

        var thinking: ChatRequest.Thinking?
        if let thinkingEnabled {
            thinking = ChatRequest.Thinking(type: thinkingEnabled ? "enabled" : "disabled")
        }

        let body = ChatRequest(
            model: model,
            messages: messages,
            stream: true,
            temperature: nil,
            tools: tools.isEmpty ? nil : tools,
            reasoning_effort: effort,
            thinking: thinking
        )
        let request = try makeRequest(url: url, apiKey: apiKey, body: body)

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw LLMError.emptyResponse }

        guard http.statusCode == 200 else {
            var detail = ""
            for try await line in bytes.lines { detail += line }
            throw LLMError.http(http.statusCode, detail)
        }

        var content = ""
        var reasoning = ""
        var accumulator: [Int: (id: String, name: String, args: String)] = [:]

        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty { continue }
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let chunk = try? JSONDecoder().decode(StreamChunk.self, from: data),
                  let choice = chunk.choices.first else { continue }

            if let piece = choice.delta.content, !piece.isEmpty {
                content += piece
                await MainActor.run { onDelta(piece) }
            }
            if let piece = choice.delta.reasoning_content, !piece.isEmpty {
                reasoning += piece
            }
            if let calls = choice.delta.tool_calls {
                for call in calls {
                    var slot = accumulator[call.index] ?? ("", "", "")
                    if let id = call.id, !id.isEmpty { slot.id = id }
                    if let name = call.function?.name, !name.isEmpty, slot.name.isEmpty {
                        slot.name = name
                    }
                    if let args = call.function?.arguments { slot.args += args }
                    accumulator[call.index] = slot
                }
            }
        }

        let toolCalls = accumulator.keys.sorted().compactMap { key -> ToolCall? in
            guard let slot = accumulator[key], !slot.name.isEmpty else { return nil }
            return ToolCall(
                id: slot.id.isEmpty ? "call_\(key)" : slot.id,
                name: slot.name,
                arguments: slot.args
            )
        }

        return LLMResult(content: content, toolCalls: toolCalls, reasoning: reasoning)
    }

    // MARK: 一次性问答（给快捷指令用）

    func complete(messages: [APIMessage],
                  baseURL: String,
                  apiKey: String,
                  model: String,
                  effort: String? = nil) async throws -> String {

        guard !apiKey.isEmpty else { throw LLMError.missingKey }
        guard let url = endpoint(baseURL) else { throw LLMError.invalidURL }

        let body = ChatRequest(
            model: model,
            messages: messages,
            stream: false,
            temperature: nil,
            tools: nil,
            reasoning_effort: effort,
            thinking: nil
        )
        let request = try makeRequest(url: url, apiKey: apiKey, body: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LLMError.emptyResponse }
        guard http.statusCode == 200 else {
            throw LLMError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let text = decoded.choices.first?.message?.content, !text.isEmpty else {
            throw LLMError.emptyResponse
        }
        return text
    }
}
