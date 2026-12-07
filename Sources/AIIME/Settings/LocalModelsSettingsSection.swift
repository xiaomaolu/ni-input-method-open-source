import AIIMELocalModels
import SwiftUI

struct LocalModelsSettingsSection: View {
    @ObservedObject private var models = LocalModelCenter.shared
    @State private var removing: LocalModelDescriptor?
    @State private var isLibraryExpanded = false

    var body: some View {
        Section("模型管理") {
            DisclosureGroup("下载与切换模型", isExpanded: $isLibraryExpanded) {
                ForEach(LocalModelCatalog.models) { model in
                    modelRow(model)
                }
            }

            if models.serviceState == .ready {
                HStack(spacing: 12) {
                    Button { models.test() } label: {
                        Label("测试翻译", systemImage: "character.bubble")
                    }
                    .disabled(models.testing)
                    if models.testing { ProgressView().controlSize(.small) }
                    if let message = models.testMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            SettingsHelp("模型与下载说明") {
                Text("可下载多个模型，每次只启用一个。Ni Lite 与 Ni Classic 支持 AI 候选和翻译，PLaMo 支持中英互译，OPUS-MT 轻量版支持中译英。下载完成后点‘启用’，无需 API Key。")
                Text("下载显示实际接收的字节，校验显示实际读取的字节；文件安装与模型加载无法取得准确百分比时，只显示当前阶段。")
                Text("下载会连接 Hugging Face；安装后在本机推理。轻量模型适合短句，专名及复杂翻译请核对。")
            }
        }
        .task {
            models.refreshInstalled()
            if models.installedModels.isEmpty { isLibraryExpanded = true }
        }
        .confirmationDialog("移除本地模型？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { model in
            Button("移除 \(model.name)", role: .destructive) {
                Task { await models.remove(model) }
                removing = nil
            }
        } message: { model in
            Text("释放 \(model.formattedSize) 空间，之后可以重新下载。")
        }
    }

    private func byteProgress(_ label: String, bytes: Int64, total: Int64) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ProgressView(value: Double(min(bytes, total)), total: Double(total))
                .accessibilityLabel(label)
            HStack {
                Text(label)
                Spacer()
                Text("\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
                    .monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func phaseProgress(_ label: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ProgressView().progressViewStyle(.linear).accessibilityLabel(label)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func modelRow(_ model: LocalModelDescriptor) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(model.name).fontWeight(.medium)
                        if model.recommended {
                            Text("推荐").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("\(model.modelName) · \(model.formattedSize)\(models.transfers[model.id] == .installed ? " · 已安装" : "")")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(model.detail).font(.caption).foregroundStyle(.secondary)
                    if model.id == "plamo3-08b-q4" {
                        Link("PLaMo 许可与商用登记说明", destination: URL(string: "https://plamo.preferredai.jp/info/plamo-community-license-en")!)
                            .font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                actions(model)
            }
            if case let .downloading(bytes) = models.transfers[model.id] {
                byteProgress("下载中", bytes: bytes, total: model.byteCount)
            }
            if case let .paused(bytes) = models.transfers[model.id] {
                byteProgress("已暂停", bytes: bytes, total: model.byteCount)
            }
            if case let .verifying(bytes) = models.transfers[model.id] {
                byteProgress("校验下载文件", bytes: bytes, total: model.byteCount)
            }
            if case .installing = models.transfers[model.id] {
                phaseProgress("正在安装文件…")
            }
            if case let .failed(message) = models.transfers[model.id] {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .disabled(models.removingIDs.contains(model.id))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("local-model-\(model.id)")
    }

    @ViewBuilder
    private func actions(_ model: LocalModelDescriptor) -> some View {
        switch models.transfers[model.id] ?? .available {
        case .available, .failed:
            Button("下载") { models.download(model) }
                .disabled(!models.supported).controlSize(.small)
                .accessibilityLabel("下载 \(model.name)")
        case .downloading:
            Button("暂停") { models.pause(model) }.controlSize(.small)
        case .paused:
            HStack(spacing: 8) {
                Button("继续下载") { models.download(model) }.controlSize(.small)
                Menu {
                    Button("取消下载", role: .destructive) { Task { await models.discardDownload(model) } }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().help("下载选项")
            }
        case .verifying:
            Button("取消") { models.pause(model) }.controlSize(.small)
        case .installing:
            Text("安装中").font(.caption).foregroundStyle(.secondary)
        case .installed:
            HStack(spacing: 8) {
                if models.enabled && models.selectedID == model.id {
                    Text(models.serviceState == .ready ? "使用中" : "已选择")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("启用") {
                        models.select(model)
                        if !model.supportsCandidates {
                            UserDefaults.standard.set(AITranslationModelSource.local.rawValue,
                                forKey: AIIMEPreferences.Key.aiTranslationModelSource)
                        }
                    }.controlSize(.small)
                }
                Menu {
                    Button("移除模型…", role: .destructive) { removing = model }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().help("管理 \(model.name)")
            }
        }
    }
}
