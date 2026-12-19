import Foundation

/// A bounded preview or a fully enumerated public author page; completeness is explicit.
public struct DouyinAuthorPage: Equatable, Sendable {
    public var url: URL
    public var name: String
    public var videos: [VideoItem]
    public var scannedCount: Int
    public var expectedCount: Int?
    public var isComplete: Bool
    public var warning: String?

    public init(url: URL, name: String = "", videos: [VideoItem] = [], scannedCount: Int = 0,
                expectedCount: Int? = nil, isComplete: Bool = false, warning: String? = nil) {
        self.url = url; self.name = name; self.videos = videos; self.scannedCount = scannedCount
        self.expectedCount = expectedCount; self.isComplete = isComplete; self.warning = warning
    }
}

public enum DouyinAuthorLoadMode: Sendable { case preview, all }

public protocol DouyinAuthorLoading: Sendable {
    func loadAuthor(_ url: URL, mode: DouyinAuthorLoadMode,
                    onUpdate: @escaping @Sendable (DouyinAuthorPage) async -> Void) async throws -> DouyinAuthorPage
}

public enum DouyinAuthorError: LocalizedError, Sendable {
    case invalidAddress, unavailable, changedPage
    public var errorDescription: String? {
        switch self {
        case .invalidAddress: return "请粘贴抖音作者主页链接，或作者主页的分享文案。"
        case .unavailable: return "作者作品列表暂时无法读取，请打开抖音检查主页后重试。"
        case .changedPage: return "页面已离开该作者主页，已停止读取。"
        }
    }
}

/// Accepts official HTTPS profile/share links and removes unrelated query parameters.
public enum DouyinAuthorAddress {
    public static func parse(_ text: String) throws -> URL {
        let regex = try NSRegularExpression(pattern: #"https://[^\s<>\"“”]+"#)
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            guard let range = Range(match.range, in: text) else { continue }
            let raw = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: "，。；！!）)]}>、"))
            guard let url = URL(string: raw), validOrigin(url) else { continue }
            if let profile = canonicalProfile(url) { return profile }
            if url.host?.lowercased() == "v.douyin.com", url.path.split(separator: "/").count == 1 {
                var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
                parts?.query = nil; parts?.fragment = nil
                if let clean = parts?.url { return clean }
            }
        }
        throw DouyinAuthorError.invalidAddress
    }

    public static func canonicalProfile(_ url: URL) -> URL? {
        guard validOrigin(url), ["www.douyin.com", "douyin.com"].contains(url.host?.lowercased() ?? "") else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count == 2, parts[0] == "user", (6...200).contains(parts[1].count),
              parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return nil }
        return URL(string: "https://www.douyin.com/user/\(parts[1])")
    }

    private static func validOrigin(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && url.port == nil
            && ["www.douyin.com", "douyin.com", "v.douyin.com"].contains(url.host?.lowercased() ?? "")
    }
}
