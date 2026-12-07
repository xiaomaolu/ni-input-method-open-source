import Foundation

public struct LocalModelArtifact: Codable, Equatable, Sendable {
    public let filename: String
    public let byteCount: Int64
    public let sha256: String
}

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
    public let artifacts: [LocalModelArtifact]?

    public var downloadURL: URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(filename)?download=true")!
    }

    public var supportsCandidates: Bool { id != "plamo3-08b-q4" && !isOpus }
    public var isOpus: Bool { id == "opus-zh-en-int8" }

    public var downloadParts: [LocalModelDescriptor] {
        guard let artifacts else { return [self] }
        return artifacts.map { part in
            LocalModelDescriptor(id: id, name: name, modelName: modelName, detail: detail,
                repository: repository, revision: revision, filename: part.filename,
                byteCount: part.byteCount, sha256: part.sha256, recommended: recommended)
        }
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
    }

    public init(id: String, name: String, modelName: String, detail: String,
                repository: String, revision: String, filename: String,
                byteCount: Int64, sha256: String, recommended: Bool, artifacts: [LocalModelArtifact]? = nil) {
        self.id = id; self.name = name; self.modelName = modelName
        self.detail = detail; self.repository = repository; self.revision = revision
        self.filename = filename; self.byteCount = byteCount; self.sha256 = sha256
        self.recommended = recommended; self.artifacts = artifacts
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
        .init(
            id: "plamo3-08b-q4", name: "PLaMo Translate", modelName: "PLaMo 3 Translate · 0.8B",
            detail: "离线翻译专用 · Built with PLaMo", repository: "pfnet/plamo-3-translate-0.8b-GGUF",
            revision: "1cf96ae02133958a20074bfdfab76517bb737d00",
            filename: "plamo-3-translate-0.8b-Q4_K_M.gguf", byteCount: 573126848,
            sha256: "70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6",
            recommended: false
        ),
        .init(
            id: "opus-zh-en-int8", name: "OPUS-MT 轻量翻译", modelName: "OPUS-MT · 中译英 · INT8",
            detail: "中文候选与短句译成英文 · 离线运行", repository: "Xenova/opus-mt-zh-en",
            revision: "39d480d52a9ea3065a1f117adfe4dbc55de10e6f",
            filename: "onnx/encoder_model_quantized.onnx", byteCount: 116473048,
            sha256: "84d5e171b626bc8b6b220d022ac58696e9528c25deeacca62b5cbf4364547a99",
            recommended: false, artifacts: [
                .init(filename: "onnx/encoder_model_quantized.onnx", byteCount: 52899742, sha256: "84d5e171b626bc8b6b220d022ac58696e9528c25deeacca62b5cbf4364547a99"),
                .init(filename: "onnx/decoder_model_merged_quantized.onnx", byteCount: 60212804, sha256: "c6b7f04ff1ba0fbd1bf6852599b4c0cad6fe512d57cd887f44ef36cf705424cb"),
                .init(filename: "source.spm", byteCount: 804677, sha256: "e27a3a1b539f4959ec72ea60e453f49156289f95d4e6000b29332efc45616203"),
                .init(filename: "target.spm", byteCount: 806530, sha256: "6a881f4717cd7265f53fea54fd3dc689c767c05338fac7a4590f3088cb2d7855"),
                .init(filename: "vocab.json", byteCount: 1747906, sha256: "08a119a1defd522fa047cb5e3bfe3e89633e96caa38ced0dc9cee7ef1021a011"),
                .init(filename: "config.json", byteCount: 1389, sha256: "293d318fce41dbf04114eac45037bb88a32d7c4ee21011a75e24a8b98ca45ad1"),
            ]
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
