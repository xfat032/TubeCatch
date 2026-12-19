import Foundation

/// Carries timings and identifiers only, never media URLs, headers or authentication data.
public struct DouyinDownloadDiagnostic: Sendable {
    public let taskID: UUID
    public let videoID: String
    public let phase: String
    public let elapsedMilliseconds: Int
    public let retryCount: Int
    public let mediaResolutionCallCount: Int
    public let errorCategory: String

    public init(task: DownloadTaskItem, phase: String, elapsed: TimeInterval,
                mediaResolutionCallCount: Int = 0, error: Error? = nil) {
        taskID = task.id
        videoID = task.videoID ?? "unknown"
        self.phase = phase
        elapsedMilliseconds = Int(max(0, elapsed) * 1_000)
        retryCount = task.automaticRetryCount + task.retryCount
        self.mediaResolutionCallCount = mediaResolutionCallCount
        errorCategory = error.map(DownloadRetryPolicy.category) ?? "none"
    }

    public var logLine: String {
        "[Douyin] \(phase) taskID=\(taskID.uuidString) videoID=\(videoID) phase=\(phase) elapsedMs=\(elapsedMilliseconds) errorCategory=\(errorCategory) retryCount=\(retryCount) mediaResolutionCallCount=\(mediaResolutionCallCount)"
    }
}

public protocol DouyinChromeDownloading: Sendable {
    func download(task: DownloadTaskItem,
                  onProgress: (@Sendable (DownloadProgressUpdate) async -> Void)?,
                  onDiagnostic: (@Sendable (DouyinDownloadDiagnostic) -> Void)?) async throws -> DownloadResult
}
