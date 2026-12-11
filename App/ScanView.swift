import SwiftUI
import PhotosUI

struct ScanView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss

    @State private var pickerItem: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var text: String = ""
    @State private var isWorking = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let imageData, let image = UIImage(data: imageData) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 240)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color(uiColor: .secondarySystemBackground))
                            .frame(height: 200)
                            .overlay(
                                Text("选一张图片")
                                    .foregroundStyle(.secondary)
                            )
                    }

                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("从相册选图", systemImage: "photo")
                    }
                    .buttonStyle(.borderedProminent)

                    if isWorking {
                        ProgressView("识别中…")
                    }

                    if !text.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("识别结果")
                                .font(.headline)
                            Text(text)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color(uiColor: .secondarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                        HStack(spacing: 12) {
                            Button(copied ? "已复制" : "复制") {
                                UIPasteboard.general.string = text
                                copied = true
                            }
                            .buttonStyle(.bordered)

                            Button("发给小深") {
                                let image = imageData
                                let content = text
                                dismiss()
                                store.send("帮我看看这张图里的内容：\n\n\(content)", image: image)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("识图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onChange(of: pickerItem) { item in
                guard let item else { return }
                Task { await load(item) }
            }
        }
    }

    @MainActor
    private func load(_ item: PhotosPickerItem) async {
        isWorking = true
        text = ""
        copied = false
        defer { isWorking = false }

        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        let prepared = ImageTools.prepare(data) ?? data
        imageData = prepared

        do {
            text = try await OCR.recognize(data: prepared)
            if text.isEmpty { text = "这张图里没有识别到文字。" }
        } catch {
            text = "识别失败：\(error.localizedDescription)"
        }
    }
}
