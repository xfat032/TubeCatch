import Foundation

public enum SearchServiceError: LocalizedError, Equatable, Sendable {
    case missingYTDLP
    case cancelled
    case douyinInvalidURL
    case douyinResolveFailed
    case douyinMetadataFailed
    case douyinVideoUnavailable
    case douyinCookieRequired
    case douyinBrowserCookiesReadFailed
    case douyinCookiesRejected
    case douyinPlatformRestricted
    case emptyKeyword
    case emptyLinks
    case noResults
    case processFailed(String)
    case parseFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingYTDLP:
            return "暂时无法开始搜索，请重新打开应用后重试。"
        case .cancelled:
            return "已取消当前解析。"
        case .douyinInvalidURL:
            return "没有找到有效的抖音视频链接。"
        case .douyinResolveFailed:
            return "无法解析这个抖音链接。链接可能已失效，或抖音页面结构发生变化。"
        case .douyinMetadataFailed:
            return "无法获取这个抖音视频的信息。"
        case .douyinVideoUnavailable:
            return "这个抖音视频当前不可用，可能已删除、设为私密或受到访问限制。"
        case .douyinCookieRequired:
            return LinkResolutionFailureReason.cookieRequired.userMessage
        case .douyinBrowserCookiesReadFailed:
            return LinkResolutionFailureReason.browserCookiesReadFailed.userMessage
        case .douyinCookiesRejected:
            return LinkResolutionFailureReason.cookiesRejected.userMessage
        case .douyinPlatformRestricted:
            return "抖音暂时限制了当前请求，请稍后再试。"
        case .emptyKeyword:
            return "请输入搜索关键词。"
        case .emptyLinks:
            return "请输入视频链接。"
        case .noResults:
            return "未找到可用结果。"
        case .processFailed:
            return "搜索暂时不可用，请稍后重试。"
        case .parseFailed:
            return "无法解析结果，请更换关键词或链接后重试。"
        }
    }
}

public struct SearchResponse: Equatable, Sendable {
    public var videos: [VideoItem]
    public var skippedUnavailableCount: Int
    public var batchSummary: LinkBatchSummary?
    public var failedLinks: [LinkResolutionFailure]

    public init(
        videos: [VideoItem],
        skippedUnavailableCount: Int = 0,
        batchSummary: LinkBatchSummary? = nil,
        failedLinks: [LinkResolutionFailure] = []
    ) {
        self.videos = videos
        self.skippedUnavailableCount = skippedUnavailableCount
        self.batchSummary = batchSummary
        self.failedLinks = failedLinks
    }

    public var warningMessage: String? {
        skippedUnavailableCount > 0 ? "部分视频不可用，已自动跳过" : nil
    }
}

public struct LinkBatchSummary: Equatable, Sendable {
    public var detectedURLCount: Int
    public var normalizedURLCount: Int
    public var successCount: Int
    public var duplicateCount: Int
    public var failedCount: Int

    public init(
        detectedURLCount: Int,
        normalizedURLCount: Int,
        successCount: Int,
        duplicateCount: Int,
        failedCount: Int
    ) {
        self.detectedURLCount = detectedURLCount
        self.normalizedURLCount = normalizedURLCount
        self.successCount = successCount
        self.duplicateCount = duplicateCount
        self.failedCount = failedCount
    }
}

public protocol SearchService: Sendable {
    func searchWithDiagnostics(keyword: String, maxResults: Int) async throws -> SearchResponse
}

public extension LinkResolutionFailureReason {
    var searchServiceError: SearchServiceError {
        switch self {
        case .invalidURL:
            return .douyinInvalidURL
        case .resolveFailed:
            return .douyinResolveFailed
        case .metadataFailed:
            return .douyinMetadataFailed
        case .videoUnavailable:
            return .douyinVideoUnavailable
        case .cookieRequired:
            return .douyinCookieRequired
        case .browserCookiesReadFailed:
            return .douyinBrowserCookiesReadFailed
        case .cookiesRejected:
            return .douyinCookiesRejected
        case .platformRestricted:
            return .douyinPlatformRestricted
        case .unknown:
            return .processFailed(userMessage)
        }
    }
}
