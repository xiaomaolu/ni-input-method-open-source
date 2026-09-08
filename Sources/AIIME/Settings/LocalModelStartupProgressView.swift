import AIIMELocalModels
import SwiftUI

/// Keep preparation visible beside the active service even with the library closed.
struct LocalModelStartupProgressView: View {
    let stage: LocalModelStartupStage

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            switch stage {
            case let .checking(bytes, total):
                ProgressView(value: Double(min(bytes, total)), total: Double(max(1, total)))
                    .accessibilityLabel("校验模型")
                HStack {
                    Text("校验模型")
                    Spacer()
                    Text("\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
                        .monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
            case .loading, .warming:
                ProgressView().progressViewStyle(.linear)
                    .accessibilityLabel(stage == .warming ? "预热模型" : "加载模型")
                Text(stage == .warming ? "正在预热，完成后即可使用…" : "正在加载到内存…")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
