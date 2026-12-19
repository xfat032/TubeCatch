import Foundation

public enum SocialVideoSearchError: LocalizedError, Equatable, Sendable {
    case cookiesRequired(PlatformType), cookiesExpired(PlatformType), verificationRequired(PlatformType)
    case chromeMissing, network(PlatformType), unavailable(PlatformType)
    case guestLoginRequired, guestVerification, missingLoginSession

    public var errorDescription: String? {
        switch self {
        case .cookiesRequired(let platform): return "请先导入并验证 \(platform.title) 的 Cookie，再搜索视频。"
        case .cookiesExpired(let platform): return "\(platform.title) Cookie 已失效，请在所选浏览器登录后更新 Cookie。"
        case .verificationRequired(let platform): return "\(platform.title) 需要官网验证，请在所选浏览器完成验证后更新 Cookie。"
        case .guestLoginRequired: return "TikTok 要求登录才能查看这次搜索。已有账号可切换到 Cookie 模式。"
        case .guestVerification: return "TikTok 要求真人验证，本次游客搜索已停止。"
        case .missingLoginSession: return "未检测到 TikTok 登录会话。可切换到游客模式，或登录后更新 Cookie。"
        case .chromeMissing: return "应用内搜索需要已安装 Google Chrome。Cookie 可从所选浏览器导入。"
        case .network(let platform): return "无法连接 \(platform.title)，请确认当前网络可以打开本平台的搜索网页。"
        case .unavailable(let platform): return "\(platform.title) 搜索页尚未返回可用结果，请稍后重试。"
        }
    }
}

public protocol SocialVideoSearching: Sendable {
    func search(keyword: String, platform: PlatformType, auth: SocialVideoAuthSettings?, maxResults: Int,
                onAuthenticated: @escaping @Sendable () async -> Void) async throws -> SearchResponse
    func searchTikTokAsGuest(keyword: String, maxResults: Int) async throws -> SearchResponse
    func verifyCookies(platform: PlatformType, auth: SocialVideoAuthSettings?) async throws
}

/// Runs public and signed-in requests in separate, disposable Chrome profiles.
public struct SocialVideoSearchService: SocialVideoSearching {
    private let chrome: URL?

    public init(chrome: URL? = nil) { self.chrome = chrome }

    public static func searchURL(keyword: String, platform: PlatformType) -> URL? {
        guard platform.isInstagramOrTikTok else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = platform == .instagram ? "www.instagram.com" : "www.tiktok.com"
        parts.path = platform == .instagram ? "/explore/search/keyword/" : "/search/video"
        parts.queryItems = [URLQueryItem(name: "q", value: keyword)]
        return parts.url
    }

    public func search(keyword: String, platform: PlatformType, auth: SocialVideoAuthSettings?, maxResults: Int = 20,
                       onAuthenticated: @escaping @Sendable () async -> Void = {}) async throws -> SearchResponse {
        try await searchPage(keyword: keyword, platform: platform, auth: auth, maxResults: maxResults,
                             purpose: .authenticatedSearch, onAuthenticated: onAuthenticated)
    }

    public func searchTikTokAsGuest(keyword: String, maxResults: Int = 20) async throws -> SearchResponse {
        // Discover exposes public topic grids even when the video tab renders only navigation.
        if maxResults > 0, let topic = Self.tikTokTopicURL(keyword) {
            do {
                return try await run(platform: .tiktok, auth: nil, url: topic, limit: min(maxResults, 50),
                                     purpose: .guest, onAuthenticated: {})
            } catch SocialVideoSearchError.unavailable(.tiktok) {
                // A topic does not exist for every query. A login wall or challenge must stop here.
            } catch SearchServiceError.noResults { }
            try Task.checkCancellation()
        }
        return try await searchPage(keyword: keyword, platform: .tiktok, auth: nil, maxResults: maxResults,
                                    purpose: .guest, onAuthenticated: {})
    }

    static func tikTokTopicURL(_ keyword: String) -> URL? {
        var query = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.hasPrefix("#") { query.removeFirst() }
        // Preserve complex keywords in the ordinary search query instead of dropping punctuation.
        guard query.range(of: #"^[\p{L}\p{M}\p{N}_\s-]+$"#, options: .regularExpression) != nil else { return nil }
        let slug = query.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).joined(separator: "-")
        guard !slug.isEmpty else { return nil }
        return URL(string: "https://www.tiktok.com/discover/")?.appendingPathComponent(slug)
    }

    private func searchPage(keyword: String, platform: PlatformType, auth: SocialVideoAuthSettings?, maxResults: Int,
                            purpose: SocialVideoSearchSession.Purpose,
                            onAuthenticated: @escaping @Sendable () async -> Void) async throws -> SearchResponse {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw SearchServiceError.emptyKeyword }
        guard let url = Self.searchURL(keyword: query, platform: platform), maxResults > 0 else { throw SearchServiceError.noResults }
        return try await run(platform: platform, auth: auth, url: url, limit: min(maxResults, 50), purpose: purpose,
                             onAuthenticated: onAuthenticated)
    }

    public func verifyCookies(platform: PlatformType, auth: SocialVideoAuthSettings?) async throws {
        guard platform.isInstagramOrTikTok else { throw SocialVideoSearchError.cookiesRequired(platform) }
        let url = URL(string: platform == .instagram ? "https://www.instagram.com/" : "https://www.tiktok.com/")!
        _ = try await run(platform: platform, auth: auth, url: url, limit: 0, purpose: .verify, onAuthenticated: {})
    }

    private func timeout(for purpose: SocialVideoSearchSession.Purpose, url: URL) -> Duration {
        guard purpose == .guest else { return .seconds(60) }
        return url.path.hasPrefix("/discover/") ? .seconds(25) : .seconds(35)
    }

    private func run(platform: PlatformType, auth: SocialVideoAuthSettings?, url: URL, limit: Int, purpose: SocialVideoSearchSession.Purpose,
                     onAuthenticated: @escaping @Sendable () async -> Void) async throws -> SearchResponse {
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let cookies = purpose == .guest ? [] : try SocialVideoCookieJar.sessionCookies(auth: auth, platform: platform)
            let page = try SocialVideoSearchBrowser(chrome: chrome, cookies: cookies, platform: platform)
            defer { page.close() }
            do { try page.navigate(url) }
            catch SocialVideoSearchError.network(.tiktok) where purpose == .guest {
                // Retry only a failed initial connection, never a login or verification page.
                try await Task.sleep(for: .seconds(2))
                try page.navigate(url)
            }
            let deadline = ContinuousClock.now + timeout(for: purpose, url: url)
            var session = SocialVideoSearchSession(platform: platform, purpose: purpose, limit: limit)
            while ContinuousClock.now < deadline {
                try Task.checkCancellation()
                let wasAuthenticated = session.authenticated
                let action = try session.consume(page.state(platform: platform))
                if !wasAuthenticated && session.authenticated { await onAuthenticated() }
                switch action {
                case .finish(let videos): return SearchResponse(videos: videos)
                case .scroll: try page.scroll()
                case .wait: break
                }
                try await Task.sleep(for: .milliseconds(650))
            }
            if !session.videos.isEmpty { return SearchResponse(videos: session.videos) }
            throw SocialVideoSearchError.unavailable(platform)
        }
        do {
            return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        } catch is CancellationError { throw CancellationError() }
        catch let error as SocialVideoSearchError { throw error }
        catch let error as SearchServiceError { throw error }
        catch { throw SocialVideoSearchError.unavailable(platform) }
    }
}
