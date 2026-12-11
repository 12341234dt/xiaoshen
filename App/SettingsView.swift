import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var keyInput: String = ""
    @State private var testResult: String?
    @State private var isTesting = false
    @State private var wdaResult: String?
    @State private var isCheckingWDA = false

    var body: some View {
        NavigationStack {
            Form {
                Section("模型服务商") {
                    Picker("服务商", selection: $settings.provider) {
                        ForEach(Provider.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    ForEach(Provider.allCases) { item in
                        HStack {
                            Text(item.title)
                            Spacer()
                            Text(settings.hasKey(for: item) ? "Key 已填" : "Key 未填")
                                .foregroundStyle(settings.hasKey(for: item) ? Color.green : Color.secondary)
                        }
                        .font(.footnote)
                    }

                    Text("两个服务商的 Key 分开存，都填好以后，聊天顶部就能随时切换谁来回答。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    SecureField("sk-...", text: $keyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("保存 Key") {
                        settings.setAPIKey(keyInput, for: settings.provider)
                        testResult = settings.hasKey ? "已保存到钥匙串" : "Key 是空的"
                    }
                } header: {
                    Text("API Key")
                } footer: {
                    Text("\(settings.provider.keyHelp)\nKey 存在系统钥匙串，不会写进代码，也不会随工程上传。")
                }

                Section {
                    LabeledContent("Base URL") {
                        TextField(settings.provider == .custom ? "https://your-api.com/v1" : "Base URL", text: Binding(
                            get: { settings.current.baseURL },
                            set: { settings.current.baseURL = $0 }
                        ))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    }

                    if settings.provider == .custom {
                        Text("填 OpenAI 兼容的接口地址，结尾自动补 /chat/completions。比如 https://openrouter.ai/api/v1")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("接口")
                }

                Section {
                    let presets = ModelCatalog.options(for: settings.provider)

                    if !presets.isEmpty {
                        Picker("预设", selection: Binding(
                            get: { settings.current.model },
                            set: { settings.current.model = $0 }
                        )) {
                            ForEach(presets) { option in
                                Text(option.display).tag(option.value)
                            }
                            if !presets.contains(where: { $0.value == settings.current.model }) {
                                Text("自定义（\(settings.current.model)）")
                                    .tag(settings.current.model)
                            }
                        }
                    }

                    LabeledContent("模型名") {
                        TextField("deepseek-flash", text: Binding(
                            get: { settings.current.model },
                            set: { settings.current.model = $0 }
                        ))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }

                    if let note = presets.first(where: { $0.value == settings.current.model })?.note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Picker("思考深度", selection: Binding(
                        get: { settings.current.thinking },
                        set: { settings.current.thinking = $0 }
                    )) {
                        ForEach(ThinkingDepth.allCases) { depth in
                            Text(depth.title).tag(depth)
                        }
                    }

                    Text(settings.current.thinking.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("模型")
                } footer: {
                    Text("模型名可以随便改，填什么就发什么。DeepSeek 现在的主力是 deepseek-flash（V4.1 Flash，支持读图）和 deepseek-v4-pro。")
                }

                Section {
                    Toggle("把图片一起发给模型", isOn: $settings.sendImages)

                    Text("打开后图片会作为 image_url 发出去，要选支持读图的模型（V4.1 Flash、豆包 vision）。关掉也能用——图片里的文字已经在本机 OCR 过了。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("记忆") {
                    NavigationLink {
                        MemoryView()
                    } label: {
                        LabeledContent("长期记忆") {
                            Text("\(MemoryStore.shared.items.count) 条")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle("自动记忆", isOn: Binding(
                        get: { MemoryStore.shared.autoCapture },
                        set: { MemoryStore.shared.autoCapture = $0 }
                    ))
                }

                Section {
                    Toggle("允许小深操控设备", isOn: $settings.remoteControlEnabled)

                    LabeledContent("WDA 地址") {
                        TextField("http://127.0.0.1:8100", text: $settings.wdaURL)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }

                    Button {
                        Task { await checkWDA() }
                    } label: {
                        HStack {
                            Text("检查连接")
                            Spacer()
                            if isCheckingWDA { ProgressView() }
                        }
                    }

                    if let wdaResult {
                        Text(wdaResult)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("设备操控（WebDriverAgent）")
                } footer: {
                    Text("""
                    小深要靠 WebDriverAgent（WDA）才能点屏幕、开 App。先在 iPad 上装好并运行 WebDriverAgentRunner，看到 ServerURLHere 后再回来点「检查连接」。

                    默认连本机 127.0.0.1:8100；也可以填电脑上 Appium 的地址（http://电脑IP:4723），那就变成从外面控制这台设备。
                    """)
                }

                Section("人设 / 系统提示词") {
                    TextEditor(text: $settings.systemPrompt)
                        .frame(minHeight: 150)
                        .font(.system(.footnote, design: .monospaced))
                }

                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack {
                            Text("测试连接")
                            Spacer()
                            if isTesting { ProgressView() }
                        }
                    }
                    if let testResult {
                        Text(testResult)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("这个 App 能做到 / 做不到") {
                    Text("""
                    能做：读设备信息、通讯录、相册（含 OCR）、日历、提醒事项、剪贴板；打开 App、拨号、发短信、朗读。

                    不能做：卸载其他 App、修改本机名称、读别的 App 里的数据、后台截屏或监听。

                    后面这些不是懒得写，是 iOS 沙盒不允许：普通 App 没有 root，也没有对应的 entitlement。只有 MDM 监管设备、越狱，或者用私有权限签名才可能碰，个人证书签不出来，也上不了 App Store。
                    """)
                    .font(.footnote)
                }

                Section {
                    Button("清空所有配置", role: .destructive) {
                        settings.resetAll()
                        keyInput = ""
                        testResult = nil
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                keyInput = settings.apiKey(for: settings.provider)
            }
            .onChange(of: settings.provider) { _ in
                keyInput = settings.apiKey(for: settings.provider)
                testResult = nil
            }
        }
    }

    private func checkWDA() async {
        isCheckingWDA = true
        wdaResult = nil
        defer { isCheckingWDA = false }

        do {
            let status = try await WDAClient.shared.status()
            let screen = (try? await WDAClient.shared.windowSize()) ?? .zero
            wdaResult = "\(status)\n屏幕 \(Int(screen.width))×\(Int(screen.height))"
        } catch {
            wdaResult = error.localizedDescription
        }
    }

    private func test() async {
        isTesting = true
        testResult = nil
        defer { isTesting = false }

        do {
            let answer = try await LLMClient.shared.complete(
                messages: [
                    APIMessage(role: "system", content: .text("你是一个测试助手。")),
                    APIMessage(role: "user", content: .text("只回复两个字：正常"))
                ],
                baseURL: settings.current.baseURL,
                apiKey: settings.apiKey(for: settings.provider),
                model: settings.current.model
            )
            testResult = "连接成功：\(answer.prefix(40))"
        } catch {
            testResult = "失败：\(error.localizedDescription)"
        }
    }
}
