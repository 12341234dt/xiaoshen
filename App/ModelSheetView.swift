import SwiftUI

/// 底部弹层：选模型 + 选推理强度
struct ModelSheetView: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var editingCustom = false
    @State private var customText = ""

    private var presets: [ModelOption] {
        ModelCatalog.options(for: settings.provider)
    }

    private var isCustomModel: Bool {
        !presets.contains(where: { $0.value == settings.current.model })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(presets) { option in
                        row(title: option.title,
                            subtitle: option.value,
                            trailing: nil,
                            selected: settings.current.model == option.value) {
                            settings.current.model = option.value
                            editingCustom = false
                        }
                    }

                    Button {
                        customText = isCustomModel ? settings.current.model : ""
                        editingCustom.toggle()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("自定义模型")
                                    .foregroundStyle(.primary)
                                Text(isCustomModel ? settings.current.model : "手填任意模型名")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if isCustomModel {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    if editingCustom {
                        HStack(spacing: 8) {
                            TextField("模型名，比如 qwen3-max", text: $customText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.callout)

                            Button("用这个") {
                                let value = customText.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !value.isEmpty { settings.current.model = value }
                                editingCustom = false
                            }
                            .font(.callout)
                            .disabled(customText.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                } header: {
                    Text("模型 · \(settings.provider.shortTitle)")
                } footer: {
                    Text(settings.current.model.isEmpty
                         ? "还没填模型名，先在这里或者设置页填一个。"
                         : "当前：\(settings.current.model)")
                }

                Section {
                    ForEach(ThinkingDepth.allCases) { depth in
                        row(title: depth.title,
                            subtitle: depth.summary,
                            trailing: nil,
                            selected: settings.current.thinking == depth) {
                            settings.current.thinking = depth
                        }
                    }
                } header: {
                    Text("推理强度")
                } footer: {
                    Text(settings.current.thinking.detail)
                }

                if settings.provider == .custom {
                    Section {
                        LabeledContent("Base URL") {
                            Text(settings.current.baseURL.isEmpty ? "没填" : settings.current.baseURL)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                        }
                    } footer: {
                        Text("自定义接口的地址和 Key 在设置页里改。")
                    }
                }
            }
            .navigationTitle("模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(title: String,
                     subtitle: String,
                     trailing: String?,
                     selected: Bool,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
        }
        .buttonStyle(.plain)
    }
}