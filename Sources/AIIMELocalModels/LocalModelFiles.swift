import CryptoKit
import Foundation

public struct LocalModelFiles: Sendable {
    public let root: URL
    public static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // The settings preview must not contend with the installed input method
        // for runtime.lock or mutate its downloaded models.
        let directory = Bundle.main.bundleIdentifier == "com.bluuemp.ni.localmodels.preview"
            ? "NiInputMethod/PreviewModels" : "NiInputMethod/Models"
        return support.appendingPathComponent(directory)
    }

    public init(root: URL = Self.defaultRoot) {
        self.root = root.standardizedFileURL
    }

    public func directory(for model: LocalModelDescriptor) throws -> URL {
        guard !model.id.isEmpty,
              model.id.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-").contains($0) })
        else { throw LocalModelError.invalidPath }
        let result = root.appendingPathComponent(model.id, isDirectory: true)
        guard result.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
                == root.resolvingSymlinksInPath().standardizedFileURL.path else { throw LocalModelError.invalidPath }
        return result
    }

    public func modelURL(_ model: LocalModelDescriptor) throws -> URL {
        try directory(for: model).appendingPathComponent(model.artifacts == nil ? "model.gguf" : "model-files")
    }

    public func partialURL(_ model: LocalModelDescriptor) throws -> URL {
        try directory(for: model).appendingPathComponent("download.partial")
    }

    public func prepare(_ model: LocalModelDescriptor) throws {
        let directory = try directory(for: model)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        if model.artifacts != nil {
            let partial = try partialURL(model)
            if FileManager.default.fileExists(atPath: partial.path) {
                let values = try partial.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                guard values.isDirectory == true, values.isSymbolicLink != true else { throw LocalModelError.invalidPath }
            }
            try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        let capacity = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        let needed = max(0, model.byteCount - partialSize(model)) + 64 * 1024 * 1024
        if let capacity, capacity < needed { throw LocalModelError.insufficientSpace }
    }

    public func partialSize(_ model: LocalModelDescriptor) -> Int64 {
        guard let url = try? partialURL(model) else { return 0 }
        if model.artifacts != nil {
            return model.downloadParts.reduce(0) { $0 + Self.size(url.appendingPathComponent(URL(fileURLWithPath: $1.filename).lastPathComponent)) }
        }
        return Self.size(url)
    }

    public func isInstalled(_ model: LocalModelDescriptor) -> Bool {
        guard let directory = try? directory(for: model),
              let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")),
              let receipt = try? JSONDecoder().decode(LocalModelDescriptor.self, from: data),
              receipt.id == model.id, receipt.repository == model.repository,
              receipt.revision == model.revision, receipt.filename == model.filename,
              receipt.byteCount == model.byteCount, receipt.sha256 == model.sha256,
              receipt.artifacts == model.artifacts,
              let payload = try? modelURL(model),
              model.artifacts == nil ? Self.size(payload) == model.byteCount : model.downloadParts.allSatisfy({
                  Self.size(payload.appendingPathComponent(URL(fileURLWithPath: $0.filename).lastPathComponent)) == $0.byteCount
              })
        else { return false }
        return true
    }

    /// Called on a worker task, never in the keyboard event or UI path.
    public func verify(_ url: URL, model: LocalModelDescriptor,
                       progress: @Sendable (Int64) -> Void = { _ in }) throws {
        if model.artifacts != nil {
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw LocalModelError.invalidPath }
            var verified: Int64 = 0
            for part in model.downloadParts {
                let offset = verified
                try verify(url.appendingPathComponent(URL(fileURLWithPath: part.filename).lastPathComponent), model: part) {
                    progress(offset + $0)
                }
                verified += part.byteCount
            }
            return
        }
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw LocalModelError.invalidPath
        }
        guard Self.size(url) == model.byteCount else { throw LocalModelError.incomplete }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        if !model.isOpus {
            guard try handle.read(upToCount: 4) == Data("GGUF".utf8) else { throw LocalModelError.invalidFormat }
        }
        try handle.seek(toOffset: 0)
        var hasher = SHA256()
        var processed: Int64 = 0
        var lastReport = Date.distantPast
        progress(0)
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: data)
            processed += Int64(data.count)
            if Date().timeIntervalSince(lastReport) >= 0.05 {
                progress(processed)
                lastReport = Date()
            }
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == model.sha256 else { throw LocalModelError.invalidDigest }
        progress(processed)
    }

    public func finishInstall(_ model: LocalModelDescriptor,
                              progress: @Sendable (Int64) -> Void = { _ in },
                              installing: @Sendable () -> Void = {}) throws {
        let partial = try partialURL(model)
        try verify(partial, model: model, progress: progress)
        try Task.checkCancellation()
        installing()
        let target = try modelURL(model)
        // rename(2) is atomic; never remove the prior model before replacement.
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: target)
        }
        try JSONEncoder().encode(model).write(
            to: try directory(for: model).appendingPathComponent("manifest.json"), options: .atomic)
    }

    public func discardPartial(_ model: LocalModelDescriptor) throws {
        let url = try partialURL(model)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    public func remove(_ model: LocalModelDescriptor) throws {
        let url = try directory(for: model)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    static func size(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }
}
