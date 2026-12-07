import AIIMEAI
import Combine
import Foundation

public enum LocalModelTransferState: Equatable, Sendable {
    case available, downloading(Int64), paused(Int64), verifying(Int64), installing, installed, failed(String)
}

public enum LocalModelServiceState: Equatable, Sendable {
    case off, loading, ready, failed(String)
}

@MainActor
public final class LocalModelCenter: ObservableObject {
    public static let shared = LocalModelCenter()
    public nonisolated static let enabledKey = "localModel.enabled"
    public nonisolated static let selectedKey = "localModel.selectedID"
    public nonisolated static let candidateKey = "localModel.candidateEnhancement"
    @Published public private(set) var transfers: [String: LocalModelTransferState] = [:]
    @Published public private(set) var enabled: Bool
    @Published public private(set) var source: AIInferenceSource
    @Published public private(set) var selectedID: String?
    @Published public private(set) var candidateEnhancement: Bool
    @Published public private(set) var serviceState: LocalModelServiceState = .off
    @Published public private(set) var startupStage: LocalModelStartupStage = .loading
    @Published public private(set) var testMessage: String?
    @Published public private(set) var testing = false
    public let files: LocalModelFiles
    public let runtime: LocalModelRuntime
    private let defaults: UserDefaults
    private var tasks: [String: Task<Void, Never>] = [:]
    private var transferIDs: [String: UUID] = [:]
    private var transitionTask: Task<Void, Never>?
    private var transitionID = UUID()
    private var monitor: Task<Void, Never>?
    private var testTask: Task<Void, Never>?
    private var started = false
    @Published public private(set) var removingIDs = Set<String>()

    public init(files: LocalModelFiles = .init(), defaults: UserDefaults = .standard,
                runtime: LocalModelRuntime? = nil) {
        self.files = files; self.defaults = defaults; self.runtime = runtime ?? LocalModelRuntime()
        let initialSource = AIInferenceSource.selected(in: defaults)
        source = initialSource
        defaults.set(initialSource.rawValue, forKey: AIInferenceSource.defaultsKey)
        enabled = initialSource == .local && defaults.bool(forKey: Self.enabledKey)
        selectedID = LocalModelCatalog.model(defaults.string(forKey: Self.selectedKey))?.id
        candidateEnhancement = AIInferenceSource.localCandidatesEnabled(in: defaults)
        refreshInstalled()
    }

    public var supported: Bool {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }

    public var selectedModel: LocalModelDescriptor? { LocalModelCatalog.model(selectedID) }
    public var installedModels: [LocalModelDescriptor] {
        LocalModelCatalog.models.filter { transfers[$0.id] == .installed && !removingIDs.contains($0.id) }
    }

    public func startIfNeeded() {
        guard !started else { return }; started = true
        if enabled { transition() }
    }

    public func setCandidateEnhancement(_ value: Bool) {
        candidateEnhancement = value
        defaults.set(value, forKey: Self.candidateKey)
    }

    public func setSource(_ value: AIInferenceSource) {
        guard source != value else { return }
        source = value
        defaults.set(value.rawValue, forKey: AIInferenceSource.defaultsKey)
        // A deliberate source selection may start the installed local model.
        // It never grants the separate online permission.
        setEnabled(value == .local && !installedModels.isEmpty)
    }

    public func refreshInstalled() {
        for model in LocalModelCatalog.models where tasks[model.id] == nil {
            let partial = files.partialSize(model)
            transfers[model.id] = files.isInstalled(model) ? .installed
                : partial > 0 ? .paused(partial) : .available
        }
    }

    public func download(_ model: LocalModelDescriptor) {
        guard supported, !removingIDs.contains(model.id), tasks[model.id] == nil, transfers[model.id] != .installed else { return }
        let identifier = UUID(); transferIDs[model.id] = identifier
        let files = self.files
        transfers[model.id] = .downloading(files.partialSize(model))
        tasks[model.id] = Task { [weak self] in
            do {
                try files.prepare(model)
                let payload = try files.partialURL(model)
                var completed: Int64 = 0
                for part in model.downloadParts {
                    let destination = model.artifacts == nil ? payload
                        : payload.appendingPathComponent(URL(fileURLWithPath: part.filename).lastPathComponent)
                    let offset = completed
                    if LocalModelFiles.size(destination) != part.byteCount {
                        let transfer = LocalModelDownload(model: part, destination: destination) { [weak self] bytes in
                            Task { @MainActor [weak self] in
                                guard let self, self.transferIDs[model.id] == identifier,
                                      case .downloading = self.transfers[model.id] else { return }
                                self.transfers[model.id] = .downloading(offset + bytes)
                            }
                        }
                        try await transfer.run()
                    }
                    completed += part.byteCount
                }
                try Task.checkCancellation()
                guard self?.transferIDs[model.id] == identifier else { return }
                self?.transfers[model.id] = .verifying(0)
                let worker = Task.detached(priority: .utility) { [weak self] in
                    try files.finishInstall(model, progress: { [weak self] bytes in
                        Task { @MainActor [weak self] in
                            guard let self, self.transferIDs[model.id] == identifier,
                                  case let .verifying(previous) = self.transfers[model.id] else { return }
                            self.transfers[model.id] = .verifying(max(previous, bytes))
                        }
                    }, installing: { [weak self] in
                        Task { @MainActor [weak self] in
                            guard let self, self.transferIDs[model.id] == identifier,
                                  case .verifying = self.transfers[model.id] else { return }
                            self.transfers[model.id] = .installing
                        }
                    })
                }
                try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                guard self?.transferIDs[model.id] == identifier else { return }
                self?.transfers[model.id] = .installed
            } catch {
                guard self?.transferIDs[model.id] == identifier else { return }
                if Task.isCancelled || error is CancellationError {
                    let count = files.partialSize(model)
                    self?.transfers[model.id] = files.isInstalled(model) ? .installed
                        : count > 0 ? .paused(count) : .available
                } else {
                    if [.invalidDigest, .invalidFormat, .tooLarge].contains(error as? LocalModelError) {
                        try? files.discardPartial(model)
                    }
                    self?.transfers[model.id] = .failed(error.localizedDescription)
                }
            }
            if self?.transferIDs[model.id] == identifier { self?.tasks[model.id] = nil }
        }
    }

    public func pause(_ model: LocalModelDescriptor) { tasks[model.id]?.cancel() }

    public func discardDownload(_ model: LocalModelDescriptor) async {
        guard removingIDs.insert(model.id).inserted else { return }
        defer { removingIDs.remove(model.id) }
        let task = tasks[model.id]; task?.cancel(); await task?.value
        do {
            try files.discardPartial(model)
            transfers[model.id] = files.isInstalled(model) ? .installed : .available
        } catch { transfers[model.id] = .failed(error.localizedDescription) }
    }

    public func setEnabled(_ value: Bool) {
        if value {
            guard supported, runtime.available, !installedModels.isEmpty else {
                serviceState = .failed((runtime.available ? LocalModelError.notInstalled : .missingRuntime).localizedDescription)
                return
            }
            if !installedModels.contains(where: { $0.id == selectedID }) { select(installedModels[0]); return }
            source = .local
            defaults.set(source.rawValue, forKey: AIInferenceSource.defaultsKey)
        }
        enabled = value
        defaults.set(value, forKey: Self.enabledKey)
        transition()
    }

    public func select(_ model: LocalModelDescriptor) {
        guard !removingIDs.contains(model.id), transfers[model.id] == .installed else { return }
        selectedID = model.id; defaults.set(model.id, forKey: Self.selectedKey)
        source = .local; defaults.set(source.rawValue, forKey: AIInferenceSource.defaultsKey)
        enabled = true; defaults.set(true, forKey: Self.enabledKey)
        transition()
    }

    public func remove(_ model: LocalModelDescriptor) async {
        guard removingIDs.insert(model.id).inserted else { return }
        defer { removingIDs.remove(model.id) }
        if model.id == selectedID {
            setEnabled(false)
            await transitionTask?.value
            if selectedID == model.id {
                selectedID = nil; defaults.removeObject(forKey: Self.selectedKey)
            }
        }
        let task = tasks[model.id]; task?.cancel(); await task?.value
        do { try files.remove(model); transfers[model.id] = .available }
        catch { transfers[model.id] = .failed(error.localizedDescription) }
    }

    public func test() {
        guard serviceState == .ready, let config = LocalModelConnection.shared.configuration else { return }
        testTask?.cancel(); testing = true; testMessage = nil
        let id = transitionID
        testTask = Task { [weak self] in
            let start = Date()
            do {
                let result = try await OpenAICompatibleClient(configuration: config, timeout: 15).complete(
                    messages: AIStreamingTranslationGenerator.messages(text: "明天见。"), purpose: .translation)
                try Task.checkCancellation()
                guard let self, self.transitionID == id else { return }
                self.testMessage = "\(result) · \(Int(Date().timeIntervalSince(start) * 1000)) ms"
            } catch {
                guard let self, self.transitionID == id, !Task.isCancelled else { return }
                self.testMessage = error.localizedDescription
            }
            if self?.transitionID == id { self?.testing = false }
        }
    }

    public func shutdown() {
        LocalModelConnection.shared.set(nil)
        transitionTask?.cancel(); monitor?.cancel(); testTask?.cancel()
        for task in tasks.values { task.cancel() }
        runtime.closeLifetimePipe()
    }

    private func transition() {
        LocalModelConnection.shared.set(nil)
        monitor?.cancel(); testTask?.cancel(); testing = false; testMessage = nil
        let previous = transitionTask; previous?.cancel()
        let id = UUID(); transitionID = id
        let model = selectedModel; let shouldStart = enabled
        serviceState = shouldStart ? .loading : .off
        startupStage = .loading
        let runtime = self.runtime; let files = self.files
        transitionTask = Task { [weak self] in
            await previous?.value
            // Cleanup must continue even when a later switch cancels this task.
            let cleanup = Task { await runtime.stop() }
            await cleanup.value
            guard !Task.isCancelled, self?.transitionID == id else { return }
            guard shouldStart else { return }
            do {
                guard let model, files.isInstalled(model) else { throw LocalModelError.notInstalled }
                self?.startupStage = .checking(0, model.byteCount)
                let worker = Task.detached(priority: .utility) { [weak self] in
                    try files.verify(files.modelURL(model), model: model) { [weak self] bytes in
                        Task { @MainActor [weak self] in
                            guard let self, self.transitionID == id, self.serviceState == .loading,
                                  case let .checking(previous, _) = self.startupStage else { return }
                            self.startupStage = .checking(max(previous, bytes), model.byteCount)
                        }
                    }
                }
                try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                let configuration = try await runtime.start(model: model, files: files) { [weak self] stage in
                    guard self?.transitionID == id else { return }
                    self?.startupStage = stage
                }
                try Task.checkCancellation()
                guard let self, self.transitionID == id else { return }
                LocalModelConnection.shared.set(configuration)
                self.serviceState = .ready
                self.monitor = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        guard let self, self.transitionID == id else { return }
                        if !runtime.isRunning {
                            LocalModelConnection.shared.set(nil)
                            self.serviceState = .failed(LocalModelError.startFailed.localizedDescription)
                            return
                        }
                    }
                }
            } catch {
                let cleanup = Task { await runtime.stop() }; await cleanup.value
                guard let self, self.transitionID == id, !Task.isCancelled else { return }
                self.serviceState = .failed(error.localizedDescription)
            }
        }
    }
}
