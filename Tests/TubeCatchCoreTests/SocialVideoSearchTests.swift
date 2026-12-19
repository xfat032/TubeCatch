import Foundation
import Testing
@testable import TubeCatchCore

struct SocialVideoSearchTests {
    @Test("关键词编码不会改变搜索页面或插入额外参数", arguments: [PlatformType.instagram, .tiktok])
    func keywordEncoding(_ platform: PlatformType) throws {
        let query = "咖啡 & coffee #latte \"test\""
        let url = try #require(SocialVideoSearchService.searchURL(keyword: query, platform: platform))
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.queryItems == [URLQueryItem(name: "q", value: query)])
        #expect(url.host == "www.\(platform.rawValue).com")
        #expect(parts.fragment == nil)
    }

    @Test("搜索要求对应平台 Cookie，空关键词与失效会话不启动浏览器", arguments: [PlatformType.instagram, .tiktok])
    func requiresValidCookieFile(_ platform: PlatformType) async throws {
        let service = SocialVideoSearchService(chrome: URL(fileURLWithPath: "/does-not-exist"))
        await #expect(throws: SocialVideoSearchError.cookiesRequired(platform)) {
            try await service.search(keyword: "coffee", platform: platform, auth: nil)
        }
        await #expect(throws: SearchServiceError.emptyKeyword) {
            try await service.search(keyword: "  ", platform: platform, auth: nil)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SocialSearchCookie-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("cookies.txt")
        try "# Netscape HTTP Cookie File\n.\(platform.rawValue).com\tTRUE\t/\tTRUE\t0\tcsrftoken\tfixture\n".write(to: file, atomically: true, encoding: .utf8)
        let auth = SocialVideoAuthSettings(platform: platform,
            cookiesFileBookmark: try file.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
        let expected = platform == .tiktok ? SocialVideoSearchError.missingLoginSession : .cookiesExpired(platform)
        await #expect(throws: expected) {
            try await service.search(keyword: "coffee", platform: platform, auth: auth)
        }
    }

    @Test("游客搜索不读取 Cookie，显式验证和普通搜索仍要求凭证")
    func guestPreflight() async throws {
        let service = SocialVideoSearchService(chrome: URL(fileURLWithPath: "/missing-chrome"))
        await #expect(throws: SocialVideoSearchError.chromeMissing) {
            try await service.searchTikTokAsGuest(keyword: "coffee")
        }
        await #expect(throws: SearchServiceError.emptyKeyword) {
            try await service.searchTikTokAsGuest(keyword: "  ")
        }
        await #expect(throws: SocialVideoSearchError.cookiesRequired(.tiktok)) {
            try await service.verifyCookies(platform: .tiktok, auth: nil)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("TikTok-expired-\(UUID())")
        defer { try? FileManager.default.removeItem(at: file) }
        try "# Netscape HTTP Cookie File\n.tiktok.com\tTRUE\t/\tTRUE\t12\tsessionid\tfixture\n".write(to: file, atomically: true, encoding: .utf8)
        let auth = SocialVideoAuthSettings(platform: .tiktok,
            cookiesFileBookmark: try file.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
        await #expect(throws: SocialVideoSearchError.cookiesExpired(.tiktok)) {
            try await service.verifyCookies(platform: .tiktok, auth: auth)
        }
    }

    @Test("游客页有登录入口仍可提取本次搜索视频，公开卡片不确认账号", .enabled(if: chromeExists))
    func guestCardsAndAuthentication() throws {
        let html = #"""
        <nav><button>登入</button></nav>
        <main><a href="https://www.tiktok.com/@x/video/123">X</a><a href="https://www.tiktok.com/@x/video/456">Y</a></main>
        """#
        let state = try renderedState(html, platform: .tiktok)
        #expect(state.loginRequired && !state.loginWall)
        var guest = SocialVideoSearchSession(platform: .tiktok, purpose: .guest, limit: 2)
        var initial = state
        initial.videos = []
        for _ in 0..<5 { _ = try guest.consume(initial) }
        guard case .scroll = try guest.consume(state) else { Issue.record("未等待延迟封面"); return }
        var loaded = state
        loaded.videos.reverse()
        for index in loaded.videos.indices {
            loaded.videos[index].thumbnailURL = URL(string: "https://cdn.test/\(loaded.videos[index].id).jpg")
        }
        guard case let .finish(videos) = try guest.consume(loaded) else { Issue.record("没有返回游客搜索结果"); return }
        #expect(videos.map(\.id) == ["tiktok-123", "tiktok-456"])
        #expect(videos.map { $0.thumbnailURL?.lastPathComponent } == ["tiktok-123.jpg", "tiktok-456.jpg"])
        #expect(!guest.authenticated)
        var signedIn = SocialVideoSearchSession(platform: .tiktok, purpose: .authenticatedSearch, limit: 20)
        _ = try signedIn.consume(state)
        #expect(!signedIn.authenticated)
        var verification = SocialVideoSearchSession(platform: .tiktok, purpose: .verify, limit: 0)
        _ = try verification.consume(state)
        #expect(!verification.authenticated && verification.videos.isEmpty)
    }

    @Test("游客登录墙、验证码、网络错误与无结果分开提示", .enabled(if: chromeExists))
    func guestRestrictions() throws {
        var guest = SocialVideoSearchSession(platform: .tiktok, purpose: .guest, limit: 6)
        let wall = try renderedState("<main>登入後查看搜尋結果</main>", platform: .tiktok)
        #expect(throws: SocialVideoSearchError.guestLoginRequired) { _ = try guest.consume(wall) }
        let modal = try renderedState("<div role='dialog'>Log in to TikTok</div>", platform: .tiktok)
        #expect(throws: SocialVideoSearchError.guestLoginRequired) { _ = try guest.consume(modal) }
        let verify = try renderedState("<main>請完成驗證</main>", platform: .tiktok)
        #expect(throws: SocialVideoSearchError.guestVerification) { _ = try guest.consume(verify) }
        let network = try renderedState("<main>ERR_TUNNEL_CONNECTION_FAILED</main>", platform: .tiktok)
        #expect(throws: SocialVideoSearchError.network(.tiktok)) { _ = try guest.consume(network) }
        let empty = try renderedState("<main>找不到任何結果</main>", platform: .tiktok)
        #expect(throws: SearchServiceError.noResults) { _ = try guest.consume(empty) }
        #expect(!guest.authenticated)
    }

    @Test("公开主题仅允许安全路径，其他关键词保留原文交给官网搜索")
    func publicTopicURL() {
        #expect(SocialVideoSearchService.tikTokTopicURL("  Latte   Art ")?.path == "/discover/latte-art")
        #expect(SocialVideoSearchService.tikTokTopicURL("#咖啡拉花")?.path == "/discover/咖啡拉花")
        for query in ["", " # ", "a/b", "x?d=1", "../login", "C++", "cats & dogs", "foo#bar"] {
            #expect(SocialVideoSearchService.tikTokTopicURL(query) == nil)
        }
    }

    @Test("TikTok 公开主题只读取本次主题视频卡片，忽略相关推荐、照片和其他网页", .enabled(if: chromeExists))
    func topicGrid() throws {
        let html = #"""
        <div data-e2e="kep-page">
          <h1 data-e2e="keyword-name">Latte Art</h1>
          <div class="grid-container">
            <div data-e2e="channel-item"><a href="https://www.tiktok.com/@barista/video/123"><img alt="Latte art">15K</a></div>
            <div data-e2e="channel-item"><a href="https://www.tiktok.com/@barista/video/123">duplicate</a></div>
            <div data-e2e="channel-item"><a href="https://www.tiktok.com/@barista/photo/234">photo</a></div>
            <a href="https://www.tiktok.com/@barista/video/234">other link</a>
          </div>
          <div data-e2e="channel-item"><a href="https://www.tiktok.com/@other/video/456">related</a></div>
        </div>
        """#
        let topic = "https://www.tiktok.com/discover/latte-art"
        let result = try renderedState(html, platform: .tiktok, expectedURL: topic)
        #expect(result.videos.map(\.id) == ["tiktok-123"])
        #expect(result.videos.first?.title == "Latte art")
        #expect(result.videos.first?.channel == "barista")
        #expect(!result.authenticated)
        let mismatch = try renderedState(html, platform: .tiktok, actualURL: "https://www.tiktok.com/discover/coffee", expectedURL: topic)
        #expect(mismatch.videos.isEmpty)
    }

    @Test("Cookie 过滤过期项及其他平台，保留 HttpOnly 和会话时间")
    func cookieFiltering() {
        let text = """
        # Netscape HTTP Cookie File
        #HttpOnly_.instagram.com\tTRUE\t/\tTRUE\t0\tsessionid\tfixture
        .instagram.com\tTRUE\t/\tTRUE\t10\texpired\told
        .instagram.com.evil.test\tTRUE\t/\tTRUE\t0\tsessionid\tforeign
        .tiktok.com\tTRUE\t/\tTRUE\t0\tsessionid\tother
        .instagram.com\tTRUE\t/\tTRUE\tNaN\tbroken\tvalue
        """
        let cookies = SocialVideoCookieJar.cookies(from: text, platform: .instagram, now: Date(timeIntervalSince1970: 100))
        #expect(cookies.count == 1)
        #expect(cookies.first?.httpOnly == true)
        #expect(cookies.first?.expires == nil)
        #expect(SocialVideoCookieJar.hasSession(cookies, platform: .instagram))
        #expect(!SocialVideoCookieJar.hasSession([], platform: .tiktok))
    }

    @Test("TikTok 官网卡片保留标题、作者和时长，排除图片、直播、隐藏及站外结果", .enabled(if: chromeExists))
    func tiktokRenderedCards() throws {
        let html = #"""
        <script type="application/json" id="__UNIVERSAL_DATA_FOR_REHYDRATION__">{"__DEFAULT_SCOPE__":{"webapp.app-context":{"user":{"isLogin":true}}}}</script>
        <main id="main-content-search_video">
          <div data-e2e="search_top-item"><a href="https://www.tiktok.com/@barista/video/6742501081818877190"><img alt="fallback"></a>
            <h3 data-e2e="search-card-video-caption">Coffee art #latte</h3><a href="/@barista" data-e2e="search-card-user-unique-id">barista</a><span>00:27</span></div>
          <div style="display:none"><a href="https://www.tiktok.com/@hidden/video/6742501081818877191">hidden</a></div>
          <a href="https://www.tiktok.com/@barista/photo/6742501081818877192">photo</a>
          <a href="https://www.tiktok.com/@barista/live">live</a>
          <a href="https://www.tiktok.com.evil.test/@x/video/6742501081818877193">foreign</a>
          <nav><a href="https://www.tiktok.com/@recommended/video/6742501081818877194">navigation recommendation</a></nav>
        </main>
        """#
        let state = try renderedState(html, platform: .tiktok)
        #expect(state.authenticated)
        #expect(state.videos.map(\.id) == ["tiktok-6742501081818877190"])
        #expect(state.videos.first?.title == "Coffee art #latte")
        #expect(state.videos.first?.channel == "barista")
        #expect(state.videos.first?.durationSeconds == 27)
    }

    @Test("Instagram 搜索只读取视频帖与 Reel，去重并保留完整作品 ID", .enabled(if: chromeExists))
    func instagramRenderedCards() throws {
        let html = #"""
        <a href="/direct/inbox/">Inbox</a>
        <main>
          <a href="https://www.instagram.com/reel/Abc_-123/"><img alt="Latte art"></a>
          <a href="https://www.instagram.com/reel/Abc_-123/">duplicate</a>
          <a href="https://www.instagram.com/barista/reel/UserScoped/"><img alt="Scoped reel"></a>
          <a href="https://www.instagram.com/p/VideoPost/"><svg aria-label="Clip"></svg><img alt="Video post"></a>
          <a href="https://www.instagram.com/p/ImagePost/"><img alt="Image of video camera"></a>
          <a style="display:none" href="https://www.instagram.com/reel/Hidden/">hidden</a>
        </main>
        <script type="application/json">{"query":"PolarisKeywordSearchExplorePageRelayQuery","data":{"media_type":2,"code":"Streamed","caption":{"text":"Streamed result"},"video_duration":7.5,"user":{"username":"coffee"}}}</script>
        <script type="application/json">{"query":"HomeFeedQuery","data":{"media_type":2,"code":"UnrelatedFeed"}}</script>
        """#
        let state = try renderedState(html, platform: .instagram)
        #expect(state.authenticated)
        #expect(state.videos.map(\.id) == ["instagram-Abc_-123", "instagram-UserScoped", "instagram-VideoPost", "instagram-Streamed"])
        #expect(state.videos.first?.title == "Latte art")
        #expect(state.videos.last?.channel == "coffee")
        #expect(state.videos.last?.durationSeconds == 7)
    }

    @Test("只读取本次查询，登录、官网验证、网络故障与空结果分别识别", .enabled(if: chromeExists))
    func pageStates() throws {
        let html = #"<main><a href="https://www.tiktok.com/@a/video/6742501081818877190">video</a></main>"#
        let mismatch = try renderedState(html, platform: .tiktok, actualURL: "https://www.tiktok.com/search/video?q=other")
        #expect(mismatch.videos.isEmpty)
        let login = try renderedState("<main>Log in</main>", platform: .instagram, actualURL: "https://www.instagram.com/accounts/login/")
        #expect(login.loginRequired)
        let challenge = try renderedState("<main><iframe id='captcha-verify' width='300' height='200'></iframe></main>", platform: .tiktok)
        #expect(challenge.verificationRequired)
        let empty = try renderedState("<main>No results found</main>", platform: .instagram)
        #expect(empty.empty)
        let network = try renderedState("<main>ERR_PROXY_CONNECTION_FAILED</main>", platform: .tiktok, actualURL: "chrome-error://chromewebdata/")
        #expect(network.networkError)
    }

    @Test("注入浏览器的 Cookie 不会跨平台传递", .enabled(if: chromeExists))
    func browserCookieIsolation() throws {
        try withBrowser { browser, session in
            let text = "#HttpOnly_.instagram.com\tTRUE\t/\tTRUE\t0\tsessionid\tfixture\n.tiktok.com\tTRUE\t/\tTRUE\t0\tsessionid\tother\n"
            let cookies = SocialVideoCookieJar.cookies(from: text, platform: .instagram)
            _ = try browser.call("Network.setCookies", params: ["cookies": cookies.map(\.devToolsValue)], session: session)
            let current = try browser.call("Network.getCookies", params: ["urls": ["https://www.instagram.com/", "https://www.tiktok.com/"]], session: session)
            let saved = current["cookies"] as? [[String: Any]] ?? []
            #expect(saved.count == 1)
            #expect(saved.first?["domain"] as? String == ".instagram.com")
            #expect(saved.first?["httpOnly"] as? Bool == true)
        }
    }

    @Test("TikTok 个人主页入口仅带真实用户名时确认会话，空 /@ 不代表登录", .enabled(if: chromeExists))
    func tiktokProfileMarkers() throws {
        let loggedIn = try renderedState("<nav><a data-e2e='nav-profile' href='https://www.tiktok.com/@barista'>Profile</a></nav><main></main>", platform: .tiktok)
        #expect(loggedIn.authenticated)
        let guest = try renderedState("<nav><a data-e2e='nav-profile' href='https://www.tiktok.com/@'>Profile</a><button>登入</button></nav><main></main>", platform: .tiktok)
        #expect(!guest.authenticated)
        #expect(guest.loginRequired)
    }

    private static var chromeExists: Bool { FileManager.default.isExecutableFile(atPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome") }

    private func renderedState(_ html: String, platform: PlatformType, actualURL: String? = nil, expectedURL: String? = nil) throws -> SocialVideoSearchPage.State {
        try withBrowser { browser, session in
            let tree = try #require(browser.call("Page.getFrameTree", session: session)["frameTree"] as? [String: Any])
            let frame = try #require((tree["frame"] as? [String: Any])?["id"] as? String)
            _ = try browser.call("Page.setDocumentContent", params: ["frameId": frame, "html": html], session: session)
            let expected = expectedURL ?? SocialVideoSearchService.searchURL(keyword: "coffee", platform: platform)!.absoluteString
            let args = try JSONSerialization.data(withJSONObject: [platform.rawValue, expected, ["href": actualURL ?? expected]])
            let expression = "(\(SocialVideoSearchPage.function))(...\(String(decoding: args, as: UTF8.self)))"
            let result = try browser.call("Runtime.evaluate", params: ["expression": expression, "returnByValue": true], session: session)
            let value = try #require((result["result"] as? [String: Any])?["value"] as? [String: Any])
            return SocialVideoSearchPage.state(from: value, platform: platform)
        }
    }

    private func withBrowser<T>(_ body: (ChromeDevToolsPipe, String) throws -> T) throws -> T {
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent("SocialSearchDOM-\(UUID())")
        let browser = try ChromeDevToolsPipe(chrome: URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"), profile: profile, headless: true)
        defer { try? browser.closeAndWait(); try? FileManager.default.removeItem(at: profile) }
        let target = try #require(browser.call("Target.createTarget", params: ["url": "about:blank"])["targetId"] as? String)
        let session = try #require(browser.call("Target.attachToTarget", params: ["targetId": target, "flatten": true])["sessionId"] as? String)
        return try body(browser, session)
    }
}
