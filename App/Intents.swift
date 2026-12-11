import AppIntents
import UIKit

// MARK: - 快捷指令：识别图片文字

struct OCRImageIntent: AppIntent {
    static var title: LocalizedStringResource = "识别图片文字"
    static var description = IntentDescription("用系统自带的 Vision 引擎识别图片里的文字，完全在本机完成，不联网。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "图片")
    var image: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("识别 \(\.$image) 里的文字")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let data = try image.data
        let text = try await OCR.recognize(data: data)
        return .result(value: text)
    }
}

// MARK: - 快捷指令：问一句

struct AskDeepSeekIntent: AppIntent {
    static var title: LocalizedStringResource = "问小深"
    static var description = IntentDescription("把一句话发给 DeepSeek 或豆包，直接拿回回答。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "问题")
    var question: String

    static var parameterSummary: some ParameterSummary {
        Summary("问小深 \(\.$question)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let settings = AppSettings.shared
        let answer = try await LLMClient.shared.complete(
            messages: [
                APIMessage(role: "system", content: .text(settings.systemPrompt)),
                APIMessage(role: "user", content: .text(question))
            ],
            baseURL: settings.current.baseURL,
            apiKey: settings.apiKey(for: settings.provider),
            model: settings.current.model
        )
        return .result(value: answer)
    }
}

// MARK: - 让 Siri / 快捷指令里能搜到

struct DeepMateShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OCRImageIntent(),
            phrases: [
                "用 \(.applicationName) 识别图片",
                "让 \(.applicationName) 读图片里的字"
            ],
            shortTitle: "识别图片",
            systemImageName: "text.viewfinder"
        )

        AppShortcut(
            intent: AskDeepSeekIntent(),
            phrases: [
                "问 \(.applicationName)",
                "让 \(.applicationName) 回答"
            ],
            shortTitle: "问小深",
            systemImageName: "bubble.left.and.bubble.right"
        )
    }
}
