import AIIMEAI
import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor
final class PersonalLexiconSettingsModel: ObservableObject {
    @Published var searchText = "" {
        didSet { refresh() }
    }
    @Published var newComposition = ""
    @Published var newCandidate = ""
    @Published private(set) var entries: [LocalCandidateMemoryEntry] = []
    @Published private(set) var totalPinnedCount = 0
    @Published private(set) var totalLearnedCount = 0
    @Published private(set) var statusMessage: String?

    private let store: LocalCandidateMemoryStore

    init(store: LocalCandidateMemoryStore = PersonalLexiconStore.shared) {
        self.store = store
        refresh()
    }

    var canAdd: Bool {
        !newComposition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !newCandidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func refresh() {
        let allEntries = store.entries()
        totalPinnedCount = allEntries.filter(\.isPinned).count
        totalLearnedCount = allEntries.count - totalPinnedCount
        entries = store.entries(matching: searchText)
    }

    func addEntry() {
        do {
            try store.addPersonalEntry(
                composition: newComposition,
                candidate: newCandidate
            )
            let candidate = newCandidate.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            newComposition = ""
            newCandidate = ""
            statusMessage = "已添加并固定“\(candidate)”；下一次输入即可出现。"
            refresh()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func remove(_ entry: LocalCandidateMemoryEntry) {
        guard store.remove(entry) else { return }
        statusMessage = "已删除“\(entry.candidate)”。"
        refresh()
    }

    func removeLearnedEntries() {
        store.removeLearnedEntries()
        statusMessage = "已清除自动学习记录；手动固定词条已保留。"
        refresh()
    }

    func removeAll() {
        store.removeAll()
        statusMessage = "已清除全部 Ni 个人词条与候选记忆。"
        refresh()
    }

    func exportEntries() {
        let panel = NSSavePanel()
        panel.title = "导出 Ni输入法个人词库"
        panel.nameFieldStringValue = "Ni输入法个人词库.tsv"
        panel.allowedContentTypes = [Self.tsvType]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try store.exportTSV().write(
                to: url,
                atomically: true,
                encoding: .utf8
            )
            statusMessage = "已导出到“\(url.lastPathComponent)”。"
        } catch {
            statusMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    func importEntries() {
        let panel = NSOpenPanel()
        panel.title = "导入 Ni输入法个人词库"
        panel.allowedContentTypes = [Self.tsvType, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let importedCount = try store.importTSV(text)
            statusMessage = "已导入 \(importedCount) 条；同名词条已安全合并。"
            refresh()
        } catch {
            statusMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    private static let tsvType = UTType(filenameExtension: "tsv") ?? .plainText
}
