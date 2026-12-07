import AIIMEAI
import SwiftUI

struct PersonalLexiconSettingsView: View {
    @AppStorage(AIIMEPreferences.Key.personalEnglishLearningEnabled) private var englishLearningEnabled = true
    @StateObject private var model: PersonalLexiconSettingsModel
    @State private var pendingRemoval: LocalCandidateMemoryEntry?
    @State private var showClearLearnedConfirmation = false
    @State private var showClearAllConfirmation = false

    init(store: LocalCandidateMemoryStore = PersonalLexiconStore.shared) {
        _model = StateObject(wrappedValue: PersonalLexiconSettingsModel(store: store))
    }

    var body: some View {
        SettingsPage(
            title: "个人词库",
            subtitle: "添加自己的表达，查看 Ni 已学到的候选，并随时导入、导出或纠正。"
        ) {
            summaryCard
            addCard
            managementCard
            dataCard
        }
        .onAppear { model.refresh() }
        .confirmationDialog(
            "删除“\(pendingRemoval?.candidate ?? "")”？",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            )
        ) {
            Button("删除词条", role: .destructive) {
                guard let entry = pendingRemoval else { return }
                model.remove(entry)
                pendingRemoval = nil
            }
            Button("取消", role: .cancel) { pendingRemoval = nil }
        } message: {
            Text("该词条将不再由 Ni 个人记忆提供；Rime 自身词频不受影响。")
        }
        .confirmationDialog(
            "清除自动学习记录？",
            isPresented: $showClearLearnedConfirmation
        ) {
            Button("清除自动学习", role: .destructive) {
                model.removeLearnedEntries()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("手动添加或导入并固定的词条会保留。")
        }
        .confirmationDialog(
            "清除全部 Ni 个人词库？",
            isPresented: $showClearAllConfirmation
        ) {
            Button("清除全部", role: .destructive) {
                model.removeAll()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作会删除手动词条和自动学习记录，且无法撤销。")
        }
    }

    private var summaryCard: some View {
        GroupBox("工作方式") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 20) {
                    countLabel(
                        title: "手动固定",
                        value: model.totalPinnedCount,
                        symbol: "pin.fill"
                    )
                    countLabel(
                        title: "自动学到",
                        value: model.totalLearnedCount,
                        symbol: "brain.head.profile"
                    )
                    Spacer(minLength: 0)
                }

                Divider()
                Toggle("自动记住常用英文和邮箱", isOn: $englishLearningEnabled)
                Text("同一个英文或邮箱输入 2 次后，下次输入前 3 个字符即可补全。")
                    .font(.callout)
                Text("手动添加的缩写立即生效。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    private var addCard: some View {
        GroupBox("添加词条") {
            VStack(alignment: .leading, spacing: 10) {
                Grid(alignment: .leading) {
                    GridRow {
                        Text("输入缩写")
                        TextField("例如 yx", text: $model.newComposition)
                    }
                    GridRow {
                        Text("上屏内容")
                        TextField("例如 you@example.com", text: $model.newCandidate)
                            .onSubmit { if model.canAdd { model.addEntry() } }
                    }
                }
                .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("添加并固定") { model.addEntry() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canAdd)
                }
            }
            .padding(.top, 4)
        }
    }

    private var managementCard: some View {
        GroupBox("词条与记忆") {
            VStack(alignment: .leading, spacing: 10) {
                TextField("搜索拼音或词语", text: $model.searchText)
                    .textFieldStyle(.roundedBorder)

                if model.entries.isEmpty {
                    ContentUnavailableView(
                        model.searchText.isEmpty ? "还没有个人词条" : "没有匹配词条",
                        systemImage: "character.book.closed",
                        description: Text(
                            model.searchText.isEmpty
                                ? "手动添加词条，或通过 Ni 完成英文、邮箱输入 2 次。"
                                : "换个拼音或词语试试。"
                        )
                    )
                    .frame(maxWidth: .infinity, minHeight: 150)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(model.entries) { entry in
                            entryRow(entry)
                            if entry.id != model.entries.last?.id {
                                Divider()
                            }
                        }
                    }
                    .background(
                        Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private var dataCard: some View {
        GroupBox("备份与清理") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Button("导入 TSV…") { model.importEntries() }
                    Button("导出 TSV…") { model.exportEntries() }
                    Button("打开用户数据文件夹…") {
                        SettingsPlatformActions.openUserDataDirectory()
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    Button("清除自动学习…", role: .destructive) {
                        showClearLearnedConfirmation = true
                    }
                    Button("清除全部…", role: .destructive) {
                        showClearAllConfirmation = true
                    }
                }

                if let statusMessage = model.statusMessage {
                    Label(statusMessage, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    private func countLabel(
        title: String,
        value: Int,
        symbol: String
    ) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(value)")
                    .font(.title2.weight(.semibold))
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
        }
    }

    private func entryRow(_ entry: LocalCandidateMemoryEntry) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.candidate)
                    .font(.body.weight(.medium))
                    .textSelection(.enabled)
                Text("缩写  \(entry.composition)")
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Label(
                    entry.isPinned
                        ? "手动固定"
                        : "已选 \(entry.selectionCount) 次",
                    systemImage: entry.isPinned ? "pin.fill" : "brain"
                )
                .font(.caption)
                .foregroundStyle(entry.isPinned ? Color.accentColor : .secondary)
                Text(entry.lastSelectedAt, format: .dateTime.year().month().day())
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Button {
                pendingRemoval = entry
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("删除词条")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
    static func renderDiagnosticPreview(to url: URL) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalCandidateMemoryStore(fileURL: directory.appendingPathComponent("preview.json"))
        try store.addPersonalEntry(composition: "yx", candidate: "bluue@example.com")
        try store.addPersonalEntry(composition: "name", candidate: "Bluue")
        let controller = NSHostingController(rootView: PersonalLexiconSettingsView(store: store)
            .frame(width: 690, height: 900)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 690, height: 900),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 690, height: 900))
        window.orderFrontRegardless()
        controller.view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        controller.view.layoutSubtreeIfNeeded()
        guard let bitmap = controller.view.bitmapImageRepForCachingDisplay(in: controller.view.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        controller.view.cacheDisplay(in: controller.view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url, options: .atomic)
        window.orderOut(nil)
    }
}
