import Foundation

/// Derives throttled progress from delegate byte counters and a monotonic clock.
struct DouyinTransferProgress {
    private var lastTime: TimeInterval
    private var lastBytes: Int64 = 0
    private let startedAt: TimeInterval

    init(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        startedAt = now
        lastTime = now
    }

    mutating func update(bytes: Int64, expected: Int64, now: TimeInterval, force: Bool = false) -> DownloadProgressUpdate? {
        let interval = now - lastTime
        guard force || interval >= 0.25 else { return nil }
        let speed = interval > 0 && bytes > lastBytes ? Double(bytes - lastBytes) / interval : nil
        let total = expected > 0 ? expected : nil
        let fraction = total.map { min(1, Double(bytes) / Double($0)) }
        let remaining = total.map { max(0, $0 - bytes) }
        let eta = now - startedAt >= 1 && speed != nil && remaining != nil
            ? Int(ceil(Double(remaining!) / speed!)) : nil
        lastTime = now
        lastBytes = bytes
        return DownloadProgressUpdate(progress: fraction, status: "downloading", downloadedBytes: bytes,
                                      totalBytes: total, speedBytesPerSecond: speed, etaSeconds: eta, filename: nil)
    }
}

/// Owns one URLSession download and its temporary file until the caller takes ownership.
enum DouyinMediaTransfer {
    static func download(_ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral,
                         temporaryDirectory: URL = FileManager.default.temporaryDirectory,
                         onProgress: (@Sendable (DownloadProgressUpdate) async -> Void)? = nil) async throws -> (URL, URLResponse) {
        let delegate = DouyinMediaDownloadDelegate(temporaryDirectory: temporaryDirectory)
        defer { delegate.stop() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            delegate.start(request, configuration: configuration)
            for try await event in delegate.events {
                try Task.checkCancellation()
                switch event {
                case .progress(let progress): await onProgress?(progress)
                case .finished(let url, let response):
                    try Task.checkCancellation()
                    try delegate.releaseFile(url)
                    return (url, response)
                }
            }
            // AsyncThrowingStream may end normally when its consumer is cancelled.
            try Task.checkCancellation()
            throw DouyinChromeError.invalidMP4
        } onCancel: {
            delegate.stop()
        }
    }
}

// URLSession serializes delegate callbacks. The lock also protects ownership against task cancellation.
private final class DouyinMediaDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case progress(DownloadProgressUpdate)
        case finished(URL, URLResponse)
    }

    let events: AsyncThrowingStream<Event, Error>
    private let continuation: AsyncThrowingStream<Event, Error>.Continuation
    private let lock = NSLock()
    private var session: URLSession?
    private let temporaryDirectory: URL
    private var stopped = false
    private var file: URL?
    private var fileError: Error?
    private var progress = DouyinTransferProgress()

    init(temporaryDirectory: URL) {
        self.temporaryDirectory = temporaryDirectory
        (events, continuation) = AsyncThrowingStream.makeStream()
        super.init()
    }

    func start(_ request: URLRequest, configuration: URLSessionConfiguration) {
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 300
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        let task = session.downloadTask(with: request)
        lock.lock()
        if stopped {
            lock.unlock()
            session.invalidateAndCancel()
            return
        }
        self.session = session
        task.resume()
        lock.unlock()
    }

    func stop() {
        lock.lock()
        stopped = true
        let session = self.session
        self.session = nil
        let file = self.file
        self.file = nil
        lock.unlock()
        session?.invalidateAndCancel()
        continuation.finish(throwing: CancellationError())
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    func releaseFile(_ url: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, file == url else { throw CancellationError() }
        file = nil
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if let update = progress.update(bytes: totalBytesWritten, expected: totalBytesExpectedToWrite,
                                        now: ProcessInfo.processInfo.systemUptime) {
            continuation.yield(.progress(update))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let destination = temporaryDirectory.appendingPathComponent("TubeCatch-transfer-\(UUID()).mp4")
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        do {
            // URLSession deletes location when this delegate call returns.
            try FileManager.default.moveItem(at: location, to: destination)
            file = destination
        } catch { fileError = error }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let error = error ?? fileError
        let file = self.file
        let stopped = stopped
        self.session = nil
        lock.unlock()
        session.finishTasksAndInvalidate()
        if stopped || (error as? URLError)?.code == .cancelled {
            continuation.finish(throwing: CancellationError())
        } else if let error {
            continuation.finish(throwing: error)
        } else if let file, let response = task.response {
            if let update = progress.update(bytes: task.countOfBytesReceived, expected: task.countOfBytesExpectedToReceive,
                                            now: ProcessInfo.processInfo.systemUptime, force: true) {
                continuation.yield(.progress(update))
            }
            continuation.yield(.finished(file, response))
            continuation.finish()
        } else {
            continuation.finish(throwing: DouyinChromeError.invalidMP4)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(request.url.map(DouyinChromeDownloadService.isMediaURL) == true ? request : nil)
    }
}
