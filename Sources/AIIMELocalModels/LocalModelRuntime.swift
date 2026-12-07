import AIIMEAI
import Darwin
import Foundation

public enum LocalModelStartupStage: Equatable, Sendable {
    case checking(Int64, Int64), loading, warming
}

/// Reading the current route is cheap and never touches disk or starts a model.
public final class LocalModelConnection: @unchecked Sendable {
    public static let shared = LocalModelConnection()
    public static let didChange = Notification.Name("NiLocalModelConnectionDidChange")
    private let lock = NSLock()
    private var value: AIServiceConfiguration?
    public var configuration: AIServiceConfiguration? {
        lock.lock(); defer { lock.unlock() }; return value
    }
    public func set(_ value: AIServiceConfiguration?) {
        lock.lock()
        let changed = self.value != value
        self.value = value
        lock.unlock()
        // Observers may read configuration; never notify while holding the lock.
        if changed { NotificationCenter.default.post(name: Self.didChange, object: self) }
    }
}

@MainActor
public final class LocalModelRuntime {
    private var process: Process?
    private var lifetime: Pipe?
    private var lockDescriptor: Int32 = -1
    public let runtimeDirectory: URL
    public let hostURL: URL

    public init(bundle: Bundle = .main) {
        runtimeDirectory = bundle.bundleURL.appendingPathComponent("Contents/Helpers/LocalAI")
        hostURL = bundle.bundleURL.appendingPathComponent("Contents/Helpers/NiLocalModelHost")
    }

    public init(runtimeDirectory: URL, hostURL: URL) {
        self.runtimeDirectory = runtimeDirectory; self.hostURL = hostURL
    }

    public var available: Bool {
        #if arch(arm64)
        FileManager.default.isExecutableFile(atPath: hostURL.path)
            && FileManager.default.isExecutableFile(atPath: runtimeDirectory.appendingPathComponent("llama-server").path)
        #else
        false
        #endif
    }

    public var isRunning: Bool { process?.isRunning == true }

    public func start(model: LocalModelDescriptor, files: LocalModelFiles,
                      progress: (LocalModelStartupStage) -> Void = { _ in }) async throws -> AIServiceConfiguration {
        guard available else { throw LocalModelError.missingRuntime }
        guard process == nil else { throw LocalModelError.alreadyRunning }
        let lockURL = files.root.appendingPathComponent("runtime.lock")
        lockDescriptor = Darwin.open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lockDescriptor >= 0 else { throw LocalModelError.invalidPath }
        guard flock(lockDescriptor, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(lockDescriptor); lockDescriptor = -1
            throw LocalModelError.alreadyRunning
        }
        do {
            try Task.checkCancellation()
            progress(.loading)
            let port = try Self.availablePort()
            let token = UUID().uuidString + UUID().uuidString
            let configuration = AIServiceConfiguration(endpoint: "http://127.0.0.1:\(port)/v1",
                model: model.id, apiKey: token, requiresAPIKey: true, provider: .niLocal)
            let process = Process()
            process.executableURL = hostURL
            if model.isOpus {
                let executable = runtimeDirectory.appendingPathComponent("NiOpusRuntime")
                guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw LocalModelError.missingRuntime }
                process.arguments = [executable.path, try files.modelURL(model).path, String(port), token]
            } else {
            process.arguments = [runtimeDirectory.appendingPathComponent("llama-server").path,
                "--model", try files.modelURL(model).path, "--alias", model.id,
                "--host", "127.0.0.1", "--port", String(port), "--api-key", token,
                "--ctx-size", "2048", "--parallel", "1", "--n-gpu-layers", "99",
                "--threads", "4", "--jinja", "--reasoning", "off",
                "--chat-template-kwargs", "{\"enable_thinking\":false}",
                "--offline", "--no-agent", "--no-webui", "--no-slots", "--log-disable"]
            }
            process.environment = ProcessInfo.processInfo.environment.filter {
                !$0.key.hasPrefix("LLAMA_") && !$0.key.hasPrefix("HF_")
            }
            let pipe = Pipe()
            lifetime = pipe
            process.standardInput = pipe
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            self.process = process
            try process.run()
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let deadline = Date().addingTimeInterval(45)
            while Date() < deadline {
                try Task.checkCancellation()
                guard process.isRunning else { throw LocalModelError.startFailed }
                var request = URLRequest(url: URL(string: configuration.endpoint + "/models")!)
                request.timeoutInterval = 0.8
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                if let (data, response) = try? await session.data(for: request),
                   (response as? HTTPURLResponse)?.statusCode == 200,
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let models = object["data"] as? [[String: Any]],
                   models.contains(where: { $0["id"] as? String == model.id }) {
                    progress(.warming)
                    _ = try await OpenAICompatibleClient(configuration: configuration, timeout: 15).testConnection()
                    try Task.checkCancellation()
                    return configuration
                }
                try await Task.sleep(for: .milliseconds(150))
            }
            throw LocalModelError.startTimeout
        } catch {
            await stop()
            throw error
        }
    }

    public func stop() async {
        try? lifetime?.fileHandleForWriting.close()
        lifetime = nil
        if let process {
            // The host first terminates and reaps its model child. Do not start
            // another model while that child can still own the GPU allocation.
            for _ in 0..<70 where process.isRunning {
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { continuation.resume() }
                }
            }
            if process.isRunning { process.terminate() }
        }
        process = nil
        if lockDescriptor >= 0 {
            flock(lockDescriptor, LOCK_UN); Darwin.close(lockDescriptor); lockDescriptor = -1
        }
    }

    public func closeLifetimePipe() {
        try? lifetime?.fileHandleForWriting.close()
        lifetime = nil
    }

    private static func availablePort() throws -> UInt16 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw LocalModelError.startFailed }
        defer { Darwin.close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { throw LocalModelError.startFailed }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard result == 0 else { throw LocalModelError.startFailed }
        return UInt16(bigEndian: address.sin_port)
    }
}
