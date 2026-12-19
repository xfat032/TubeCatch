import Foundation

/// Retries only errors known to be transient; Chrome never claims yt-dlp resume support.
public enum DownloadRetryPolicy {
    public static func shouldRetry(_ error: Error, attempt: Int, limit: Int) -> Bool {
        guard attempt < limit, !isCancellation(error) else { return false }
        if error is DouyinChromeError { return false }
        if let error = error as? DownloadServiceError { return error.category == .network && error.isRetryable }
        guard let error = error as? URLError else { return false }
        return [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed].contains(error.code)
    }

    public static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
            || (error as? DownloadServiceError)?.category == .cancelled
    }

    public static func retryMessage(chrome: Bool, automatic: Bool) -> String {
        if chrome { return automatic ? "连接中断，稍后重新尝试下载。" : "用户手动重试：重新获取播放地址并下载。" }
        return automatic ? "5 秒后使用现有 .part 文件续传。" : "用户手动重试：继续使用同一目录中的 .part 文件续传。"
    }

    public static func category(_ error: Error) -> String {
        if isCancellation(error) { return "cancelled" }
        if let error = error as? DouyinChromeError { return String(describing: error) }
        if let error = error as? URLError { return "network-\(error.errorCode)" }
        if error is FolderPlannerError { return "filePermission" }
        return "unknown"
    }
}
