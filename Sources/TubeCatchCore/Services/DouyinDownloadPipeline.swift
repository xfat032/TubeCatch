import AVFoundation
import Foundation

struct DouyinMediaSource: Sendable {
    let url: URL
    let referer: URL
    let userAgent: String
}

/// Performs one resolution per attempt, then transfers, validates and atomically saves that source.
struct DouyinDownloadPipeline: Sendable {
    typealias Progress = @Sendable (DownloadProgressUpdate) async -> Void
    let resolve: @Sendable (URL) async throws -> DouyinMediaSource
    var transfer: @Sendable (URLRequest, Progress?) async throws -> (URL, URLResponse) = { request, progress in
        try await DouyinMediaTransfer.download(request, onProgress: progress)
    }
    var validate: @Sendable (URL) async throws -> Void = Self.validateVideo

    func download(task: DownloadTaskItem, onProgress: Progress?,
                  onDiagnostic: (@Sendable (DouyinDownloadDiagnostic) -> Void)?) async throws -> DownloadResult {
        var task = task
        let started = ProcessInfo.processInfo.systemUptime
        var phaseStart = started
        var resolutionCount = 0
        var phase = "folder-preparation"
        func log(_ event: String, since time: TimeInterval, error: Error? = nil) {
            onDiagnostic?(DouyinDownloadDiagnostic(task: task, phase: event,
                elapsed: ProcessInfo.processInfo.systemUptime - time, mediaResolutionCallCount: resolutionCount, error: error))
        }
        do {
            try Task.checkCancellation()
            // Download roots may be aliases into a removable volume. Resolve on this worker,
            // so directory probes and the final write use the same user-authorized destination.
            task.outputFolder = task.outputFolder.resolvingSymlinksInPath()
            try FolderPlanner.preparePlannedFolder(FolderPlan(keywordFolder: task.outputFolder,
                videoFolder: task.outputFolder, baseFileName: task.baseFileName))
            try Task.checkCancellation()
            log("folder-preparation-completed", since: phaseStart)
            phase = "media-resolution"
            phaseStart = ProcessInfo.processInfo.systemUptime
            resolutionCount += 1
            log("media-resolution-start", since: phaseStart)
            let source = try await resolve(task.sourceURL)
            try Task.checkCancellation()
            log("media-resolution-completed", since: phaseStart)
            guard DouyinChromeDownloadService.isMediaURL(source.url) else { throw DouyinChromeError.invalidMP4 }
            var request = URLRequest(url: source.url, timeoutInterval: 30)
            request.setValue(source.referer.absoluteString, forHTTPHeaderField: "Referer")
            request.setValue(source.userAgent, forHTTPHeaderField: "User-Agent")

            phase = "transfer"
            phaseStart = ProcessInfo.processInfo.systemUptime
            log("transfer-start", since: phaseStart)
            await onProgress?(DownloadProgressUpdate(progress: nil, status: "downloading", downloadedBytes: 0,
                totalBytes: nil, speedBytesPerSecond: nil, etaSeconds: nil, filename: nil))
            let (temporary, response) = try await transfer(request, onProgress)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try Task.checkCancellation()
            log("transfer-completed", since: phaseStart)

            phase = "final-validation"
            phaseStart = ProcessInfo.processInfo.systemUptime
            log("final-validation-start", since: phaseStart)
            guard let http = response as? HTTPURLResponse, http.url.map(DouyinChromeDownloadService.isMediaURL) == true,
                  http.statusCode == 200, ["video/mp4", "application/octet-stream"].contains(http.mimeType ?? "") else {
                throw DouyinChromeError.invalidMP4
            }
            let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, http.expectedContentLength < 0 || Int64(size) == http.expectedContentLength else {
                throw DouyinChromeError.invalidMP4
            }
            await onProgress?(DownloadProgressUpdate(progress: 1, status: "verifyingFinalFile", downloadedBytes: Int64(size),
                totalBytes: Int64(size), speedBytesPerSecond: nil, etaSeconds: nil, filename: nil))
            try await validate(temporary)
            try Task.checkCancellation()
            try Self.save(temporary, task: task)
            log("final-validation-completed", since: phaseStart)
            log("task-completed", since: started)
            return DownloadResult(commandLog: "[Douyin] Chrome 已完成 MP4 下载（\(size) 字节）", outputFolder: task.outputFolder)
        } catch {
            let effectiveError: Error = Task.isCancelled || DownloadRetryPolicy.isCancellation(error) ? CancellationError() : error
            log("\(phase)-failed", since: phaseStart, error: effectiveError)
            log(DownloadRetryPolicy.isCancellation(effectiveError) ? "task-cancelled" : "task-failed", since: started, error: effectiveError)
            throw effectiveError
        }
    }

    private static func validateVideo(_ url: URL) async throws {
        do {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: url, options: [AVURLAssetOverrideMIMETypeKey: "video/mp4"])
            guard try await !asset.loadTracks(withMediaType: .video).isEmpty,
                  try await asset.load(.duration).seconds > 0 else { throw DouyinChromeError.invalidMP4 }
        } catch {
            if Task.isCancelled || DownloadRetryPolicy.isCancellation(error) { throw CancellationError() }
            throw DouyinChromeError.invalidMP4
        }
    }

    private static func save(_ temporary: URL, task: DownloadTaskItem) throws {
        let fileManager = FileManager.default
        let result = task.outputFolder.appendingPathComponent(task.baseFileName).appendingPathExtension("mp4")
        let staging = task.outputFolder.appendingPathComponent(".\(task.id.uuidString).part")
        defer { try? fileManager.removeItem(at: staging) }
        try fileManager.copyItem(at: temporary, to: staging)
        try Task.checkCancellation()
        if fileManager.fileExists(atPath: result.path) {
            _ = try fileManager.replaceItemAt(result, withItemAt: staging)
        } else {
            try fileManager.moveItem(at: staging, to: result)
        }
    }
}
