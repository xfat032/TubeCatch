import Foundation
import Testing
import TubeCatchCore
@testable import TubeCatch

@MainActor
struct SocialVideoSearchStoreTests {
    @Test("两平台关键词搜索接入全选、反选和批量队列，并复用对应 Cookie")
    func searchesAndEnqueues() async throws {
        let fixture = try fixture()
        defer { fixture.cleanup() }
        let fake = FakeSocialSearch()
        let store = makeStore(fixture, service: fake)
        for (offset, platform) in [PlatformType.instagram, .tiktok].enumerated() {
            store.setPlatform(platform)
            if platform == .tiktok { store.setTikTokMode(.cookies) }
            store.searchKeyword = "咖啡 \(platform.title)"
            store.runSearch(socialSearchService: fake)
            try await settle { !store.isSearching }
            #expect(store.searchResults.count == 2)
            #expect(store.selectedVideoIDs.isEmpty)
            #expect(store.socialVideo.state(for: platform) == .valid)
            store.selectAllVisible()
            #expect(store.selectedVideoIDs.count == 2)
            store.invertVisibleSelection()
            #expect(store.selectedVideoIDs.isEmpty)
            store.selectAllVisible()
            store.enqueueSelectedVideos()
            #expect(store.downloadTasks.filter { $0.platform == platform }.count == 2)
            #expect(store.downloadTasks.filter { $0.platform == platform }.allSatisfy {
                $0.options.socialVideoAuthSettings?.platform == platform && $0.keyword == "咖啡 \(platform.title)"
                    && !$0.options.subtitleSettings.isEnabled
            })
            try await settle { store.completedCount == (offset + 1) * 2 }
        }
        let requests = await fake.requests
        #expect(requests.map(\.keyword) == ["咖啡 Instagram", "咖啡 TikTok"])
        #expect(requests.allSatisfy { $0.platform == $0.authPlatform })
        store.setPlatform(.instagram)
        #expect(store.searchKeyword == "咖啡 Instagram")
        await store.shutdown()
    }

    @Test("TikTok 默认游客模式，搜索和队列均不带已保存的 Cookie，切换模式不会升级排队任务")
    func guestBatch() async throws {
        let fixture = try fixture()
        defer { fixture.cleanup() }
        let fake = FakeSocialSearch()
        let store = makeStore(fixture, service: fake)
        store.setPlatform(.tiktok)
        #expect(store.socialVideo.tikTokMode == .guest)
        #expect(store.socialVideo.settings(for: .tiktok) != nil)
        #expect(store.socialVideo.requestSettings(for: .tiktok) == nil)
        #expect(store.socialVideo.requestSettings(for: .instagram)?.platform == .instagram)
        store.searchKeyword = "latte art"
        store.runSearch(socialSearchService: fake)
        try await settle { !store.isSearching }
        #expect(await fake.requests.count == 1)
        #expect(await fake.requests.first?.authPlatform == nil)
        #expect(await fake.verifications.isEmpty)
        #expect(store.socialVideo.state(for: .tiktok) == .unconfirmed)
        #expect(store.searchResults.count == 2)
        #expect(store.selectedVideoIDs.isEmpty)
        store.selectAllVisible()
        store.enqueueSelectedVideos()
        #expect(store.downloadTasks.count == 2)
        #expect(store.downloadTasks.last?.status == .queued)
        store.setTikTokMode(.cookies)
        #expect(store.searchResults.isEmpty && store.selectedVideoIDs.isEmpty)
        #expect(store.searchKeyword == "latte art")
        #expect(store.socialVideo.requestSettings(for: .tiktok)?.platform == .tiktok)
        let restored = SocialVideoStore(defaults: fixture.defaults, directory: fixture.root)
        #expect(restored.tikTokMode == .cookies)
        try await settle { store.completedCount == 2 }
        #expect(store.downloadTasks.allSatisfy { $0.options.socialVideoAuthSettings == nil && $0.keyword == "latte art" })
        store.setTikTokMode(.guest)
        #expect(SocialVideoStore(defaults: fixture.defaults, directory: fixture.root).tikTokMode == .guest)
        await store.shutdown()
    }

    @Test("游客受限不污染 Cookie 验证状态，模式切换后清除旧提示")
    func guestErrorIsIndependent() async throws {
        let fixture = try fixture()
        defer { fixture.cleanup() }
        let service = FakeSocialSearch(guestError: .guestVerification)
        let store = makeStore(fixture, service: service)
        store.setPlatform(.tiktok)
        store.socialVideo.confirm(.tiktok, settings: store.socialVideo.settings(for: .tiktok))
        store.searchKeyword = "coffee"
        store.runSearch(socialSearchService: service)
        try await settle { !store.isSearching }
        #expect(store.searchError?.contains("真人验证") == true)
        #expect(store.socialVideo.state(for: .tiktok) == .valid)
        store.setTikTokMode(.cookies)
        #expect(store.searchError == nil)
        store.setTikTokMode(.guest)
        let slow = FakeSocialSearch(delay: .milliseconds(100))
        store.runSearch(socialSearchService: slow)
        try await settle { store.isSearching }
        store.setTikTokMode(.cookies)
        try await Task.sleep(for: .milliseconds(180))
        #expect(!store.isSearching && store.searchResults.isEmpty)
        await store.shutdown()
    }

    @Test("游客批量解析不向子进程传入本机登录，切换 Cookie 模式后复用原文件")
    func guestLinkIsolation() async throws {
        let fixture = try fixture()
        defer { fixture.cleanup() }
        let store = makeStore(fixture, service: FakeSocialSearch())
        let executable = fixture.root.appendingPathComponent("link-parser")
        let body = #"""
        #!/bin/sh
        mode=guest
        for arg in "$@"; do
            case "$arg" in
                --cookies) mode=authenticated ;;
                --cookies-from-browser) exit 1 ;;
                */video/123/) id=123 ;;
                */video/456/) id=456 ;;
            esac
        done
        printf '{"id":"%s","title":"%s","duration":8,"formats":[{"ext":"mp4","url":"https://cdn.test/a.mp4"}]}' "$id" "$mode"
        """#
        try body.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        store.setPlatform(.tiktok)
        store.socialVideo.links[.tiktok] = "https://www.tiktok.com/@a/video/123 https://www.tiktok.com/@b/video/456"
        for mode in [TikTokAccessMode.guest, .cookies] {
            store.setTikTokMode(mode)
            store.resolveSocialVideoLinks(service: SocialVideoLinkService(ytdlpPath: executable.path))
            try await settle { !store.isSearching }
            #expect(store.searchResults.count == 2)
            #expect(store.searchResults.allSatisfy { $0.title == (mode == .guest ? "guest" : "authenticated") })
        }
        await store.shutdown()
    }

    @Test("切换平台和取消后，迟到的搜索结果及验证回执不能更新当前页面")
    func discardsStaleResults() async throws {
        let fixture = try fixture()
        defer { fixture.cleanup() }
        let fake = FakeSocialSearch(delay: .milliseconds(120))
        let store = makeStore(fixture, service: fake)
        store.setPlatform(.instagram)
        store.searchKeyword = "coffee"
        store.runSearch(socialSearchService: fake)
        await Task.yield()
        store.setPlatform(.youtube)
        try await Task.sleep(for: .milliseconds(250))
        #expect(store.selectedPlatform == .youtube)
        #expect(store.searchResults.isEmpty)
        #expect(store.socialVideo.state(for: .instagram) == .unconfirmed)
        store.setPlatform(.tiktok)
        store.searchKeyword = "coffee"
        store.runSearch(socialSearchService: fake)
        store.cancelSocialVideoLinks()
        try await Task.sleep(for: .milliseconds(200))
        #expect(!store.isSearching)
        #expect(store.searchResults.isEmpty)
        #expect(store.searchError == nil)
        await store.shutdown()
    }

    @Test("Cookie 验证以远端成功为准，失效与网络错误不会混淆")
    func verificationStates() async throws {
        let fixture = try fixture()
        defer { fixture.cleanup() }
        let good = FakeSocialSearch()
        let social = SocialVideoStore(defaults: fixture.defaults, directory: fixture.root, searchService: good)
        #expect(social.state(for: .instagram) == .unconfirmed)
        social.verifyCookies(.instagram)
        try await settle { !social.isBusy }
        #expect(social.state(for: .instagram) == .valid)
        #expect(social.state(for: .tiktok) == .unconfirmed)
        social.record(SocialVideoSearchError.network(.instagram), platform: .instagram, settings: social.settings(for: .instagram))
        #expect(social.state(for: .instagram) == .unconfirmed)
        social.record(SocialVideoSearchError.cookiesExpired(.instagram), platform: .instagram, settings: social.settings(for: .instagram))
        #expect(social.state(for: .instagram) == .expired)
        social.record(SocialVideoSearchError.verificationRequired(.tiktok), platform: .tiktok, settings: social.settings(for: .tiktok))
        #expect(social.state(for: .tiktok) == .needsVerification)
        #expect(social.settings(for: .instagram) != nil)
        await social.shutdown()
    }

    @Test("导入 Cookie 不要求先粘贴视频，保存后自动验证且不保留其他平台 Cookie")
    func importsWithoutVideoLink() async throws {
        let fixture = try fixture()
        defer { fixture.cleanup() }
        let fake = FakeSocialSearch()
        let social = SocialVideoStore(defaults: fixture.defaults, directory: fixture.root, searchService: fake)
        let executable = fixture.root.appendingPathComponent("cookie-exporter")
        try #"""
        #!/bin/sh
        while [ "$#" -gt 0 ]; do
          if [ "$1" = "--cookies" ]; then shift; destination="$1"; fi
          shift
        done
        printf '# Netscape HTTP Cookie File\n#HttpOnly_.instagram.com\tTRUE\t/\tTRUE\t0\tsessionid\tfixture\n.tiktok.com\tTRUE\t/\tTRUE\t0\tsessionid\tother\n' > "$destination"
        """#.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        #expect(social.links[.instagram] == nil)
        social.importBrowser(.instagram, ytdlpPath: executable.path)
        try await settle { !social.isBusy }
        #expect(social.state(for: .instagram) == .valid)
        let saved = fixture.root.appendingPathComponent("instagram-cookies.txt")
        let text = try String(contentsOf: saved, encoding: .utf8)
        #expect(text.contains("#HttpOnly_.instagram.com"))
        #expect(!text.contains("tiktok"))
        let permissions = try FileManager.default.attributesOfItem(atPath: saved.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o600)
        #expect(await fake.verifications == [.instagram])
        await social.shutdown()
    }

    @Test("取消 Cookie 验证后不保留假成功或正在验证状态")
    func cancelsVerification() async throws {
        let fixture = try fixture()
        defer { fixture.cleanup() }
        let fake = FakeSocialSearch(delay: .seconds(2))
        let social = SocialVideoStore(defaults: fixture.defaults, directory: fixture.root, searchService: fake)
        social.verifyCookies(.instagram)
        await Task.yield()
        social.cancelAuthentication()
        try await settle { !social.isBusy }
        #expect(social.state(for: .instagram) == .unconfirmed)
        #expect(social.authMessages[.instagram] == "已取消 Cookie 验证。")
        await social.shutdown()
    }

    private struct Fixture {
        let root: URL
        let defaults: UserDefaults
        let suite: String
        func cleanup() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func fixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SocialSearchStore-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "SocialSearchStore-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        for platform in [PlatformType.instagram, .tiktok] {
            let url = root.appendingPathComponent("\(platform.rawValue)-cookies.txt")
            try "# Netscape HTTP Cookie File\n.\(platform.rawValue).com\tTRUE\t/\tTRUE\t0\tsessionid\tfixture\n".write(to: url, atomically: true, encoding: .utf8)
            let auth = SocialVideoAuthSettings(platform: platform,
                cookiesFileBookmark: try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
            defaults.set(try JSONEncoder().encode(auth), forKey: "socialVideoAuth.\(platform.rawValue)")
        }
        return Fixture(root: root, defaults: defaults, suite: suite)
    }

    private func makeStore(_ fixture: Fixture, service: any SocialVideoSearching) -> AppStore {
        AppStore(downloadRoot: fixture.root, logger: AppLogger(directory: fixture.root.appendingPathComponent("logs")),
            historyStore: DownloadTaskHistoryStore(directory: fixture.root.appendingPathComponent("history")),
            otherDownloader: { task in DownloadResult(commandLog: "fixture", outputFolder: task.outputFolder) },
            socialVideo: SocialVideoStore(defaults: fixture.defaults, directory: fixture.root, searchService: service),
            performsStartupChecks: false, terminateDownloadProcesses: {})
    }

    private func settle(_ predicate: () -> Bool) async throws {
        for _ in 0..<300 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for social search state")
    }
}

private actor FakeSocialSearch: SocialVideoSearching {
    struct Request: Sendable { let keyword: String; let platform: PlatformType; let authPlatform: PlatformType? }
    var requests: [Request] = []
    var verifications: [PlatformType] = []
    let delay: Duration
    let guestError: SocialVideoSearchError?
    init(delay: Duration = .zero, guestError: SocialVideoSearchError? = nil) {
        self.delay = delay
        self.guestError = guestError
    }

    func search(keyword: String, platform: PlatformType, auth: SocialVideoAuthSettings?, maxResults: Int,
                onAuthenticated: @escaping @Sendable () async -> Void) async throws -> SearchResponse {
        requests.append(Request(keyword: keyword, platform: platform, authPlatform: auth?.platform))
        if delay != .zero { try? await Task.sleep(for: delay) }
        await onAuthenticated()
        let videos = (0..<2).map { index in
            let id = platform == .instagram ? "Reel_\(index)" : "674250108181887719\(index)"
            let address = platform == .instagram ? "https://www.instagram.com/reel/\(id)/" : "https://www.tiktok.com/@coffee/video/\(id)/"
            return VideoItem(id: "\(platform.rawValue)-\(id)", platform: platform, title: "搜索视频\(index)",
                url: URL(string: address)!, channel: "coffee", durationSeconds: 12, publishedText: "")
        }
        return SearchResponse(videos: Array(videos.prefix(maxResults)))
    }

    func searchTikTokAsGuest(keyword: String, maxResults: Int) async throws -> SearchResponse {
        if let guestError { throw guestError }
        return try await search(keyword: keyword, platform: .tiktok, auth: nil, maxResults: maxResults, onAuthenticated: {})
    }

    func verifyCookies(platform: PlatformType, auth: SocialVideoAuthSettings?) async throws {
        verifications.append(platform)
        if delay != .zero { try await Task.sleep(for: delay) }
        guard auth?.platform == platform else { throw SocialVideoSearchError.cookiesRequired(platform) }
    }
}
