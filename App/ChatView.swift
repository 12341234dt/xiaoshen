import SwiftUI
import PhotosUI

struct ChatView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings

    @State private var showSettings = false
    @State private var showScanner = false
    @State private var showConversations = false
    @State private var showMemory = false
    @State private var showModelSheet = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var pendingImage: Data?
    @StateObject private var speech = SpeechInput()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                modelBar
                Divider()
                messageList

                if let errorText = store.errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }

                inputBar
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle(store.currentTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button {
                        showConversations = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }

                    Button {
                        store.newChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(store.isBusy)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showMemory = true
                    } label: {
                        Image(systemName: "brain")
                    }
                    Button {
                        showScanner = true
                    } label: {
                        Image(systemName: "text.viewfinder")
                    }
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView().environmentObject(settings)
            }
            .sheet(isPresented: $showConversations) {
                ConversationsView().environmentObject(store)
            }
            .sheet(isPresented: $showMemory) {
                MemoryView()
            }
            .sheet(isPresented: $showModelSheet) {
                ModelSheetView().environmentObject(settings)
            }
            .sheet(isPresented: $showScanner) {
                ScanView()
                    .environmentObject(store)
                    .environmentObject(settings)
            }
            .task {
                if !settings.hasKey { showSettings = true }
            }
        }
    }

    // MARK: - 顶部模型切换

    private var modelBar: some View {
        VStack(spacing: 6) {
            Picker("模型", selection: $store.provider) {
                ForEach(Provider.allCases) { item in
                    Text(item.shortTitle).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .disabled(store.isBusy)

            if !settings.hasKey(for: store.provider) {
                Button {
                    showSettings = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("还没填 \(store.provider.shortTitle) 的 API Key，点这里去填")
                    }
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            } else {
                Button {
                    showModelSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "cpu")
                        Text(ModelCatalog.title(for: settings.current.model, provider: store.provider))
                            .lineLimit(1)
                        Text("·").opacity(0.4)
                        Text("推理 \(settings.current.thinking.title)")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(store.isBusy)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - 消息列表

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if store.visibleMessages.isEmpty {
                        EmptyStateView()
                            .padding(.top, 40)
                    }

                    ForEach(store.visibleMessages) { message in
                        MessageBubble(message: message)
                            .id(message.id)
                    }

                    if store.isBusy {
                        TypingBubble()
                            .id("typing")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.scrollTick) { _ in
                scrollToBottom(proxy)
            }
            .onChange(of: store.messages.count) { _ in
                scrollToBottom(proxy)
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        let target: UUID? = store.isBusy ? nil : store.visibleMessages.last?.id
        withAnimation(.easeOut(duration: 0.15)) {
            if let target {
                proxy.scrollTo(target, anchor: .bottom)
            } else {
                proxy.scrollTo("typing", anchor: .bottom)
            }
        }
    }

    // MARK: - 输入栏

    private var inputBar: some View {
        VStack(spacing: 8) {
            if let pendingImage, let image = UIImage(data: pendingImage) {
                HStack(spacing: 10) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    Text("发送前会先在本机做文字识别")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        self.pendingImage = nil
                        self.pickerItem = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
            }

            HStack(spacing: 10) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 20))
                }
                .onChange(of: pickerItem) { item in
                    guard let item else { return }
                    Task {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            pendingImage = data
                        }
                    }
                }

                Button {
                    Task { await speech.toggle() }
                } label: {
                    Image(systemName: speech.isRecording ? "waveform.circle.fill" : "mic")
                        .font(.system(size: 20))
                        .foregroundStyle(speech.isRecording ? Color.red : Color.primary)
                }

                TextField("说点什么…", text: $store.draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(uiColor: .secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 18))

                Button {
                    let image = pendingImage
                    pendingImage = nil
                    pickerItem = nil
                    store.send(store.draft, image: image)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(store.isBusy ? Color.secondary : Color.accentColor)
                }
                .disabled(store.isBusy)
            }
            .padding(.horizontal, 14)
        }
        .padding(.vertical, 10)
        .background(.bar)
        .onChange(of: speech.transcript) { value in
            if !value.isEmpty { store.draft = value }
        }
    }
}

// MARK: - 气泡

struct MessageBubble: View {
    let message: ChatMessage

    private var isUser: Bool { message.role == .user }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 36) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
                if let data = message.imageJPEG, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 200, maxHeight: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                if !message.text.isEmpty {
                    Text(message.text)
                        .textSelection(.enabled)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(isUser ? Color.accentColor : Color(uiColor: .secondarySystemBackground))
                        .foregroundStyle(isUser ? Color.white : Color.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                } else if message.pending {
                    Text("思考中…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if !isUser, let label = message.modelLabel, !label.isEmpty {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }
            }

            if !isUser { Spacer(minLength: 36) }
        }
    }
}

struct TypingBubble: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text("正在调用…")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }
}

struct EmptyStateView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("小深")
                .font(.largeTitle.bold())
            Text("一个装在自己手机里的 AI 助手。")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                hint("“我手机还剩多少电？”")
                hint("“帮我找一下张三的电话”")
                hint("“记住我喜欢喝冰美式”")
                hint("“帮我点开设置里的 Wi-Fi”")
                hint("“明天下午三点提醒我交作业”")
                hint("“新开一个对话”")
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hint(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkle")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
