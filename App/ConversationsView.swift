import SwiftUI

// MARK: - 会话列表

struct ConversationsView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss

    @State private var showMemory = false
    @State private var renaming: Conversation?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        store.newChat()
                        dismiss()
                    } label: {
                        Label("新对话", systemImage: "square.and.pencil")
                    }
                }

                Section {
                    ForEach(store.sortedConversations) { conversation in
                        Button {
                            store.open(conversation)
                            dismiss()
                        } label: {
                            row(conversation)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                store.delete(conversation)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }

                            Button {
                                renaming = conversation
                                renameText = conversation.title
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }
                            .tint(.orange)
                        }
                    }
                } header: {
                    Text("历史对话（\(store.conversations.count)）")
                }
            }
            .navigationTitle("对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showMemory = true
                    } label: {
                        Label("记忆", systemImage: "brain")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showMemory) {
                MemoryView()
            }
            .alert("重命名", isPresented: Binding(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } }
            )) {
                TextField("标题", text: $renameText)
                Button("取消", role: .cancel) { renaming = nil }
                Button("保存") {
                    if let target = renaming {
                        store.rename(target.id, to: renameText)
                    }
                    renaming = nil
                }
            }
        }
    }

    private func row(_ conversation: Conversation) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(conversation.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if conversation.id == store.currentID {
                        Text("当前")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.15))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                }

                Text(conversation.preview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(conversation.dateLabel)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }
}

// MARK: - 记忆库

struct MemoryView: View {
    @ObservedObject private var memory = MemoryStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var newText = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("自动记忆", isOn: $memory.autoCapture)
                } footer: {
                    Text("打开后，每轮对话结束会让模型顺手提炼 1–3 条值得长期记住的信息（你的身份、偏好、习惯、正在做的事），跨对话生效。觉得 Token 花得多可以关掉，改成手动加。")
                }

                Section {
                    HStack {
                        TextField("例如：我更喜欢简洁的回答", text: $newText, axis: .vertical)
                            .lineLimit(1...3)
                        Button("添加") {
                            if memory.add(newText) {
                                newText = ""
                            }
                        }
                        .disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: {
                    Text("手动添加")
                }

                Section {
                    if memory.items.isEmpty {
                        Text("还没有任何记忆。")
                            .foregroundStyle(.secondary)
                    }

                    ForEach(memory.items) { item in
                        Button {
                            memory.toggle(item.id)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: item.enabled ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(item.enabled ? Color.accentColor : Color.secondary)
                                    .padding(.top, 1)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.text)
                                        .font(.subheadline)
                                        .foregroundStyle(item.enabled ? Color.primary : Color.secondary)
                                        .multilineTextAlignment(.leading)
                                    Text("\(item.source) · \(item.dateLabel)")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { memory.delete(at: $0) }
                } header: {
                    HStack {
                        Text("已记住 \(memory.items.count) 条")
                        if memory.isExtracting {
                            Spacer()
                            ProgressView().scaleEffect(0.6)
                        }
                    }
                } footer: {
                    Text("点一下可以临时停用（不会删掉）。左滑删除。所有记忆只存在这台设备的本地存储里。")
                }

                if !memory.items.isEmpty {
                    Section {
                        Button("清空全部记忆", role: .destructive) {
                            memory.removeAll()
                        }
                    }
                }
            }
            .navigationTitle("长期记忆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}