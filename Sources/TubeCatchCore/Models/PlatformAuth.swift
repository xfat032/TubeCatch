import Foundation

public enum BrowserCookieSource: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case chrome
    case safari
    case firefox
    case edge
    case brave

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .chrome:
            return "Chrome"
        case .safari:
            return "Safari"
        case .firefox:
            return "Firefox"
        case .edge:
            return "Edge"
        case .brave:
            return "Brave"
        }
    }

    public var systemImage: String {
        switch self {
        case .chrome:
            return "circle.hexagongrid"
        case .safari:
            return "safari"
        case .firefox:
            return "flame"
        case .edge:
            return "globe"
        case .brave:
            return "shield"
        }
    }

    public var ytdlpArgument: String { rawValue }
}

public enum PlatformAuthMode: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case anonymous
    case browserCookies

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .anonymous:
            return "匿名模式"
        case .browserCookies:
            return "浏览器状态"
        }
    }
}

public struct DouyinAuthSettings: Codable, Equatable, Sendable {
    public var douyinAuthMode: PlatformAuthMode
    public var douyinBrowserCookieSource: BrowserCookieSource
    public var douyinCookiesFileBookmarkData: Data?
    public var douyinCookiesFileDisplayName: String?

    public init(
        douyinAuthMode: PlatformAuthMode = .anonymous,
        douyinBrowserCookieSource: BrowserCookieSource = .chrome,
        douyinCookiesFileBookmarkData: Data? = nil,
        douyinCookiesFileDisplayName: String? = nil
    ) {
        self.douyinAuthMode = douyinAuthMode
        self.douyinBrowserCookieSource = douyinBrowserCookieSource
        self.douyinCookiesFileBookmarkData = douyinCookiesFileBookmarkData
        self.douyinCookiesFileDisplayName = douyinCookiesFileDisplayName
    }

    public var hasSelectedCookiesFile: Bool {
        douyinCookiesFileBookmarkData != nil
    }

    public func resolvingCookiesFileURL() -> URL? {
        guard douyinAuthMode == .browserCookies,
              let bookmarkData = douyinCookiesFileBookmarkData else {
            return nil
        }

        var stale = false
        if let url = try? URL(
            resolvingBookmarkData: bookmarkData,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) {
            return url
        }

        stale = false
        return try? URL(
            resolvingBookmarkData: bookmarkData,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
    }
}

public enum DouyinAuthState: String, Codable, Equatable, Sendable {
    case notChecked
    case checking
    case valid
    case browserReadFailed
    case cookiesRejected
}

public enum LinkResolutionFailureReason: String, Codable, Equatable, Sendable {
    case invalidURL
    case resolveFailed
    case metadataFailed
    case videoUnavailable
    case cookieRequired
    case browserCookiesReadFailed
    case cookiesRejected
    case platformRestricted
    case unknown

    public var requiresBrowserValidation: Bool {
        switch self {
        case .cookieRequired, .cookiesRejected:
            return true
        case .invalidURL, .resolveFailed, .metadataFailed, .videoUnavailable, .browserCookiesReadFailed, .platformRestricted, .unknown:
            return false
        }
    }

    public var userMessage: String {
        switch self {
        case .invalidURL:
            return "没有找到有效的抖音视频链接。"
        case .resolveFailed:
            return "无法解析这个抖音链接。链接可能已失效，或抖音页面结构发生变化。"
        case .metadataFailed:
            return "无法获取这个抖音视频，请稍后重试。"
        case .videoUnavailable:
            return "这个抖音视频当前不可用，可能已删除、设为私密或受到访问限制。"
        case .cookieRequired:
            return "该视频需要登录后才能继续。"
        case .browserCookiesReadFailed:
            return "无法读取浏览器登录状态，请确认已登录后重试。"
        case .cookiesRejected:
            return "登录状态不可用，请更新登录后重试。"
        case .platformRestricted:
            return "抖音暂时限制了当前请求，请稍后再试。"
        case .unknown:
            return "抖音请求失败。"
        }
    }
}

public struct LinkResolutionFailure: Equatable, Sendable {
    public var url: URL
    public var reason: LinkResolutionFailureReason
    public var message: String

    public init(url: URL, reason: LinkResolutionFailureReason, message: String? = nil) {
        self.url = url
        self.reason = reason
        self.message = message ?? reason.userMessage
    }
}

public struct DouyinCookiesFileValidation: Equatable, Sendable {
    public var exists: Bool
    public var isReadable: Bool
    public var hasValidHeader: Bool
    public var containsDouyinCookie: Bool
    public var size: Int64

    public var isValid: Bool {
        exists && isReadable && size > 0 && hasValidHeader && containsDouyinCookie
    }
}

public enum DouyinCookiesFileValidator {
    private static let acceptedDomains = [
        "douyin.com",
        ".douyin.com",
        "www.douyin.com",
        ".www.douyin.com",
        "iesdouyin.com",
        ".iesdouyin.com",
        "amemv.com",
        ".amemv.com",
        "snssdk.com",
        ".snssdk.com",
        "bytedance.com",
        ".bytedance.com",
        "byteimg.com",
        ".byteimg.com",
        "douyinvod.com",
        ".douyinvod.com",
        "ibytedtos.com",
        ".ibytedtos.com",
        "byteoversea.com",
        ".byteoversea.com",
        "toutiao.com",
        ".toutiao.com"
    ]

    public static func validate(_ url: URL) -> DouyinCookiesFileValidation {
        let fileManager = FileManager.default
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else {
            return DouyinCookiesFileValidation(
                exists: false,
                isReadable: false,
                hasValidHeader: false,
                containsDouyinCookie: false,
                size: 0
            )
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return DouyinCookiesFileValidation(
                exists: true,
                isReadable: false,
                hasValidHeader: false,
                containsDouyinCookie: false,
                size: size.int64Value
            )
        }
        defer {
            try? handle.close()
        }

        let sampleData = handle.readData(ofLength: 256 * 1024)
        let sample = String(data: sampleData, encoding: .utf8) ?? ""
        let firstLines = sample
            .components(separatedBy: .newlines)
            .prefix(8)
            .joined(separator: "\n")
            .lowercased()
        let lowercasedSample = sample.lowercased()
        return DouyinCookiesFileValidation(
            exists: true,
            isReadable: true,
            hasValidHeader: firstLines.contains("# netscape http cookie file")
                || firstLines.contains("# http cookie file"),
            containsDouyinCookie: acceptedDomains.contains { lowercasedSample.contains($0) },
            size: size.int64Value
        )
    }
}
