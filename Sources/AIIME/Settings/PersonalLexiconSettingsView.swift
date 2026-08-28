import AIIMEAI
import SwiftUI

struct PersonalLexiconSettingsView: View {
    @StateObject private var model = PersonalLexiconSettingsModel()
    @State private var pendingRemoval: LocalCandidateMemoryEntry?
    @State private var showClearLearnedConfirmation = false
    @State private var showClearAllConfirmation = false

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

                Label(
                    "手动词条立即生效；自动学习的 AI/英文候选选择 2 次后出现。",
                    systemImage: "checkmark.circle"
                )
                .font(.callout)
                Label(
                    "所有 Ni 记忆都排在 Rime 的本地首选之后，不会抢走第 1 候选。",
                    systemImage: "list.number"
                )
                .font(.callout)
                Label(
                    "普通中文的使用频率仍由 Rime 自动学习，无需手动维护数据库。",
                    systemImage: "internaldrive"
                )
                .font(.callout)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    private var addCard: some View {
        GroupBox("添加词条") {
            VStack(alignment: .leading, spacing: 10) {
                TextField("拼音或英文编码，例如 xianzai", text: $model.newComposition)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 10) {
                    TextField("候选词，例如 现在", text: $model.newCandidate)
                        .textFieldStyle(.roundedBorder)
                    Button("添加并固定") {
                        model.addEntry()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canAdd)
                }
                Text("空格、声调符号和大小写会自动归一化；同一词条重复添加会安全合并。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                                ? "手动添加，或在候选窗中连续选择 AI/英文候选 2 次。"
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
                Text(entry.composition)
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
}
