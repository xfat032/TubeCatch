import Foundation

public enum DouyinChromeError: LocalizedError, Equatable, Sendable {
    case chromeMissing, browserUnavailable, browserBusy, invalidPage, loginRequired, noVideo, invalidMP4, searchUnavailable, searchVerificationRequired

    public var errorDescription: String? {
        switch self {
        case .chromeMissing: return "请先安装 Google Chrome，再打开抖音登录。"
        case .browserUnavailable: return "无法连接 TubeCatch 的 Chrome 窗口，请关闭该窗口后重试。"
        case .browserBusy: return "Chrome 正在处理抖音页面，请稍后再打开登录窗口。"
        case .invalidPage: return "这个地址无法打开抖音视频。"
        case .loginRequired: return "请在 TubeCatch 打开的 Chrome 窗口登录抖音，登录后恢复下载。"
        case .noVideo: return "Chrome 未能播放这条抖音视频。请打开抖音窗口检查后重试。"
        case .invalidMP4: return "未拿到完整的 MP4 文件，下载未完成。"
        case .searchUnavailable: return "抖音搜索页尚未返回视频，请稍后重试。"
        case .searchVerificationRequired: return "请点击「打开抖音」完成官网验证，再重试搜索。"
        }
    }
}

/// Uses the official Douyin page in a Chrome profile dedicated to TubeCatch.
public actor DouyinChromeDownloadService: DouyinChromeDownloading {
    public static let shared: DouyinChromeDownloadService = {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["TUBECATCH_TEST_DOUYIN_CHROME_PROFILE"] {
            return DouyinChromeDownloadService(profile: URL(fileURLWithPath: path, isDirectory: true))
        }
        #endif
        return DouyinChromeDownloadService()
    }()
    private let profile: URL
    private var browser: ChromeDevToolsPipe?
    private var loginTarget: String?
    private var confirmedLoginTarget: String?
    var pendingVerificationURL: URL?
    var activePageChecks = 0

    public init(profile: URL? = nil) {
        self.profile = profile ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TubeCatch/DouyinChrome", isDirectory: true)
    }

    public func openLogin() throws {
        guard activePageChecks == 0 else { throw DouyinChromeError.browserBusy }
        let browser = try currentBrowser(headless: false)
        confirmedLoginTarget = nil
        if pendingVerificationURL == nil, let loginTarget,
           (try? browser.call("Target.activateTarget", params: ["targetId": loginTarget])) != nil {
            return
        }
        loginTarget = try browser.call("Target.createTarget", params: ["url": pendingVerificationURL?.absoluteString ?? "https://www.douyin.com/"])["targetId"] as? String
        if loginTarget == nil { throw DouyinChromeError.browserUnavailable }
        pendingVerificationURL = nil
    }

    public func waitForLogin() async throws -> Bool {
        guard let browser, let target = loginTarget else { return false }
        let session = try attachedSession(browser, target: target)
        defer { _ = try? browser.call("Target.detachFromTarget", params: ["sessionId": session]) }
        let deadline = ContinuousClock.now + .seconds(300)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            guard self.browser === browser, loginTarget == target else { return false }
            if try signedIn(browser, session: session, pollingPage: true) {
                confirmedLoginTarget = target
                return true
            }
            try await Task.sleep(for: .seconds(1))
        }
        return false
    }

    public func verify(_ page: URL) async throws {
        _ = try await media(for: page)
    }

    public func close() {
        confirmedLoginTarget = nil
        loginTarget = nil
        try? browser?.closeAndWait()
        browser = nil
    }

    public func download(task: DownloadTaskItem,
                         onProgress: (@Sendable (DownloadProgressUpdate) async -> Void)? = nil,
                         onDiagnostic: (@Sendable (DouyinDownloadDiagnostic) -> Void)? = nil) async throws -> DownloadResult {
        try await DouyinDownloadPipeline(resolve: { page in try await self.media(for: page) })
            .download(task: task, onProgress: onProgress, onDiagnostic: onDiagnostic)
    }

    private func media(for page: URL) async throws -> DouyinMediaSource {
        guard page.scheme == "https", ["www.douyin.com", "douyin.com", "v.douyin.com"].contains(page.host ?? ""),
              page.user == nil, page.password == nil, page.port == nil else { throw DouyinChromeError.invalidPage }
        try Task.checkCancellation()
        let browser = try browserForBackgroundPage()
        activePageChecks += 1
        defer { activePageChecks -= 1 }
        let (target, session) = try createPage(browser, address: page.absoluteString)
        defer { _ = try? browser.call("Target.closeTarget", params: ["targetId": target]) }

        var loggedIn = false
        var loginPrompt = false
        var loadedPage = false
        for attempt in 0..<32 {
            try Task.checkCancellation()
            if let state = try evaluate(Self.playerState, browser: browser, session: session) as? [String: Any] {
                loadedPage = state["loaded"] as? Bool == true
                loggedIn = state["loggedIn"] as? Bool == true
                loginPrompt = state["loginPrompt"] as? Bool == true
                if loggedIn,
                   let address = state["source"] as? String, let url = URL(string: address), Self.isMediaURL(url),
                   let location = state["page"] as? String, let referer = URL(string: location),
                   referer.scheme == "https", referer.host == "www.douyin.com",
                   let videoID = Self.videoID(from: referer.path),
                   page.host == "v.douyin.com" || Self.videoID(from: page.path) == videoID,
                   let canonical = URL(string: "https://www.douyin.com\(referer.path)") {
                    return DouyinMediaSource(url: url, referer: canonical, userAgent: try browser.pageUserAgent())
                }
            }
            if !loggedIn && (loginPrompt || (loadedPage && attempt >= 8)) { break }
            try await Task.sleep(for: .milliseconds(750))
        }
        throw !loggedIn && (loginPrompt || loadedPage) ? DouyinChromeError.loginRequired : DouyinChromeError.noVideo
    }

    func browserForBackgroundPage() throws -> ChromeDevToolsPipe {
        // A confirmed login tab can close immediately; the background page reads its own login state.
        if let browser, !browser.isHeadless, let target = loginTarget, confirmedLoginTarget != target,
           let session = try? attachedSession(browser, target: target) {
            defer { _ = try? browser.call("Target.detachFromTarget", params: ["sessionId": session]) }
            guard try signedIn(browser, session: session) else { throw DouyinChromeError.loginRequired }
        }
        return try currentBrowser(headless: true)
    }

    func createPage(_ browser: ChromeDevToolsPipe, address: String) throws -> (target: String, session: String) {
        // Finish allocating the target before observing cancellation, so cleanup always knows its ID.
        let result = try browser.call("Target.createTarget", params: ["url": "about:blank"], ignoringCancellation: true)
        guard let target = result["targetId"] as? String else { throw DouyinChromeError.browserUnavailable }
        do {
            try Task.checkCancellation()
            let session = try attachedSession(browser, target: target)
            _ = try browser.call("Network.setUserAgentOverride", params: ["userAgent": try browser.pageUserAgent()], session: session)
            _ = try browser.call("Page.navigate", params: ["url": address], session: session)
            return (target, session)
        } catch {
            _ = try? browser.call("Target.closeTarget", params: ["targetId": target])
            throw error
        }
    }

    func attachedSession(_ browser: ChromeDevToolsPipe, target: String) throws -> String {
        let result = try browser.call("Target.attachToTarget", params: ["targetId": target, "flatten": true])
        guard let session = result["sessionId"] as? String else { throw DouyinChromeError.browserUnavailable }
        return session
    }

    func signedIn(_ browser: ChromeDevToolsPipe, session: String, pollingPage: Bool = false) throws -> Bool {
        try evaluate(Self.signedInExpression, browser: browser, session: session, pollingPage: pollingPage) as? Bool == true
    }

    func evaluate(_ expression: String, browser: ChromeDevToolsPipe, session: String, pollingPage: Bool = false) throws -> Any? {
        let evaluation = try browser.call("Runtime.evaluate", params: ["expression": expression, "returnByValue": true], session: session, pollingPage: pollingPage)
        return (evaluation["result"] as? [String: Any])?["value"]
    }

    func currentBrowser(headless: Bool) throws -> ChromeDevToolsPipe {
        if let browser {
            if browser.isHeadless == headless,
               (try? browser.call("Browser.getVersion")) != nil { return browser }
            guard activePageChecks == 0 else { throw DouyinChromeError.browserBusy }
            try browser.closeAndWait()
            self.browser = nil
        }
        confirmedLoginTarget = nil
        loginTarget = nil
        let fileManager = FileManager.default
        let suffix = "Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        let executable = [URL(fileURLWithPath: "/"), fileManager.homeDirectoryForCurrentUser]
            .map { $0.appendingPathComponent(suffix) }
            .first { fileManager.isExecutableFile(atPath: $0.path) }
        guard let executable else { throw DouyinChromeError.chromeMissing }
        try fileManager.createDirectory(at: profile, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let started = try ChromeDevToolsPipe(chrome: executable, profile: profile, headless: headless)
        _ = try started.call("Browser.getVersion")
        browser = started
        return started
    }

    static func isMediaURL(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return false }
        return host == "douyinvod.com" || host.hasSuffix(".douyinvod.com")
    }

    private static func videoID(from path: String) -> String? {
        let parts = path.split(separator: "/")
        guard parts.count == 2, parts[0] == "video", parts[1].allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return String(parts[1])
    }

    private static let signedInExpression = #"""
    location.hostname === 'www.douyin.com' &&
        [...document.querySelectorAll('#douyin-header a')].some(a => a.pathname === '/user/self')
    """#

    private static let playerState = #"""
    (() => {
        if (location.hostname !== 'www.douyin.com') return null;
        const header = document.querySelector('#douyin-header');
        const loggedIn = \#(signedInExpression);
        const loginPrompt = !!header && [...header.querySelectorAll('button, span')].some(
            e => e.textContent.trim() === '登录' && e.clientWidth > 0);
        const pageID = location.pathname.match(/^\/video\/(\d+)\/?$/)?.[1];
        const sourceFor = \#(DouyinChromePlayerSource.function);
        const source = [...document.querySelectorAll('video')]
            .map(video => sourceFor(video, window.player, pageID)).find(Boolean) || '';
        return {loggedIn, loginPrompt, source, page: location.href,
                loaded: !!header && document.readyState === 'complete'};
    })()
    """#
}
