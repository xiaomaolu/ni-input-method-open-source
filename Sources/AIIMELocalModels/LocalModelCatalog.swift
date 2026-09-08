import Foundation

public struct LocalModelDescriptor: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let modelName: String
    public let detail: String
    public let repository: String
    public let revision: String
    public let filename: String
    public let byteCount: Int64
    public let sha256: String
    public let recommended: Bool

    public var downloadURL: URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(filename)?download=true")!
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
    }

    public init(id: String, name: String, modelName: String, detail: String,
                repository: String, revision: String, filename: String,
                byteCount: Int64, sha256: String, recommended: Bool) {
        self.id = id; self.name = name; self.modelName = modelName
        self.detail = detail; self.repository = repository; self.revision = revision
        self.filename = filename; self.byteCount = byteCount; self.sha256 = sha256
        self.recommended = recommended
    }
}

/// The signed application pins every allowed download, including its digest.
/// A remote catalog cannot silently replace executable code or model weights.
public enum LocalModelCatalog {
    public static let models: [LocalModelDescriptor] = [
        .init(
            id: "qwen35-08b-q4", name: "Ni Lite", modelName: "Qwen3.5 · 0.8B",
            detail: "候选优化与多语翻译", repository: "ggml-org/Qwen3.5-0.8B-GGUF",
            revision: "8fea620810c4afa23dd6443f999a48574c1611a3",
            filename: "Qwen3.5-0.8B-Q4_0.gguf", byteCount: 563036064,
            sha256: "57d1997790d1744fba5b40a7317df71ea5e2acee28c47e78f0cce39c0703f8cf",
            recommended: true
        ),
        .init(
            id: "qwen3-06b-q8", name: "Ni Classic", modelName: "Qwen3 · 0.6B",
            detail: "候选优化与多语翻译 · 对照模型", repository: "Qwen/Qwen3-0.6B-GGUF",
            revision: "23749fefcc72300e3a2ad315e1317431b06b590a",
            filename: "Qwen3-0.6B-Q8_0.gguf", byteCount: 639446688,
            sha256: "9465e63a22add5354d9bb4b99e90117043c7124007664907259bd16d043bb031",
            recommended: false
        ),
    ]

    public static func model(_ id: String?) -> LocalModelDescriptor? {
        models.first { $0.id == id }
    }
}

public enum LocalModelError: LocalizedError, Equatable {
    case invalidPath, invalidResponse, tooLarge, incomplete, invalidDigest, invalidFormat
    case insufficientSpace, missingRuntime, notInstalled, alreadyRunning, startFailed, startTimeout

    public var errorDescription: String? {
        switch self {
        case .invalidPath: "模型目录无效。"
        case .invalidResponse: "下载服务器返回异常，请重试。"
        case .tooLarge: "文件超过预期大小，下载已停止。"
        case .incomplete: "模型文件不完整，请重新下载。"
        case .invalidDigest: "模型校验未通过，请重新下载。"
        case .invalidFormat: "文件不是受支持的模型格式。"
        case .insufficientSpace: "磁盘空间不足，请释放空间后重试。"
        case .missingRuntime: "此版本未包含本地推理引擎，请安装完整的 Ni 安装包。"
        case .notInstalled: "请先下载一个本地模型。"
        case .alreadyRunning: "另一个 Ni 进程正在使用本地模型，请关闭重复打开的设置窗口。"
        case .startFailed: "本地模型未能启动，请重试或切换模型。"
        case .startTimeout: "模型启动超时，请重试。"
        }
    }
}
