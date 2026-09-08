import Foundation

/// File IO and delegate callbacks use one serial queue. Cancellation never
/// discards completed bytes, so Range resume also works after app relaunch.
public final class LocalModelDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let model: LocalModelDescriptor
    private let destination: URL
    private let progress: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false
    private var session: URLSession?
    private var continuation: CheckedContinuation<Void, Error>?
    private var file: FileHandle?
    private var written: Int64 = 0
    private var requestOffset: Int64 = 0
    private var failure: Error?
    private var lastProgress = Date.distantPast

    public init(model: LocalModelDescriptor, destination: URL,
                progress: @escaping @Sendable (Int64) -> Void) {
        self.model = model; self.destination = destination; self.progress = progress
    }

    public func run(configuration: URLSessionConfiguration = .ephemeral) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                defer { lock.unlock() }
                guard !cancelled else { continuation.resume(throwing: CancellationError()); return }
                self.continuation = continuation
                let queue = OperationQueue()
                queue.maxConcurrentOperationCount = 1
                queue.qualityOfService = .utility
                configuration.timeoutIntervalForRequest = 40
                configuration.timeoutIntervalForResource = 24 * 60 * 60
                configuration.urlCache = nil
                configuration.httpCookieStorage = nil
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
                self.session = session
                requestOffset = LocalModelFiles.size(destination)
                if requestOffset > model.byteCount { requestOffset = 0 }
                var request = URLRequest(url: model.downloadURL)
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                if requestOffset > 0 { request.setValue("bytes=\(requestOffset)-", forHTTPHeaderField: "Range") }
                let task = session.dataTask(with: request)
                self.task = task
                task.resume()
            }
        } onCancel: { self.cancel() }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let current = task
        lock.unlock()
        current?.cancel()
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest,
                           completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Hugging Face redirects to its CDN; transport must remain HTTPS.
        guard request.url?.scheme == "https" else {
            failure = LocalModelError.invalidResponse
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                           didReceive response: URLResponse,
                           completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw LocalModelError.invalidResponse }
            written = try Self.validatedOffset(status: http.statusCode,
                contentRange: http.value(forHTTPHeaderField: "Content-Range"),
                requestedOffset: requestOffset, expectedSize: model.byteCount)
            let fileManager = FileManager.default
            if !fileManager.fileExists(atPath: destination.path) {
                guard fileManager.createFile(atPath: destination.path, contents: nil,
                    attributes: [.posixPermissions: 0o600]) else { throw LocalModelError.invalidPath }
            }
            let values = try destination.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw LocalModelError.invalidPath }
            file = try FileHandle(forWritingTo: destination)
            if written == 0 { try file?.truncate(atOffset: 0) }
            try file?.seek(toOffset: UInt64(written))
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    public static func validatedOffset(status: Int, contentRange: String?,
                                       requestedOffset: Int64, expectedSize: Int64) throws -> Int64 {
        if status == 200 { return 0 } // Host ignored Range: safely restart.
        guard status == 206, let range = contentRange,
              range.hasPrefix("bytes \(requestedOffset)-"),
              let end = range.split(separator: "-").last?.split(separator: "/").first,
              let endValue = Int64(end), endValue == expectedSize - 1,
              range.hasSuffix("/\(expectedSize)") else { throw LocalModelError.invalidResponse }
        return requestedOffset
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            guard Int64(data.count) <= model.byteCount - written else { throw LocalModelError.tooLarge }
            try file?.write(contentsOf: data)
            written += Int64(data.count)
            if Date().timeIntervalSince(lastProgress) >= 0.1 || written == model.byteCount {
                lastProgress = Date(); progress(written)
            }
        } catch { failure = error; dataTask.cancel() }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? file?.close(); file = nil
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        self.task = nil
        let wasCancelled = cancelled
        lock.unlock()
        session.finishTasksAndInvalidate()
        self.session = nil
        if let failure { continuation?.resume(throwing: failure) }
        else if wasCancelled { continuation?.resume(throwing: CancellationError()) }
        else if let error { continuation?.resume(throwing: error) }
        else if written != model.byteCount { continuation?.resume(throwing: LocalModelError.incomplete) }
        else { continuation?.resume() }
    }
}
