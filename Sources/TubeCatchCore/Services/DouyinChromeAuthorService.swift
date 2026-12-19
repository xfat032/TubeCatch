import Foundation

private enum AuthorReadLimits {
    static let initialTimeout: TimeInterval = 30
    static let idleTimeout: TimeInterval = 20
    static let totalTimeout: TimeInterval = 600
    static let maximumPosts = 20_000
    static let pollInterval: Duration = .milliseconds(650)
}

/// Enumerates public posts in the dedicated official Chrome session, closing its page on every exit.
extension DouyinChromeDownloadService: DouyinAuthorLoading {
    public func loadAuthor(_ url: URL, mode: DouyinAuthorLoadMode,
                           onUpdate: @escaping @Sendable (DouyinAuthorPage) async -> Void) async throws -> DouyinAuthorPage {
        let url = try DouyinAuthorAddress.parse(url.absoluteString)
        try Task.checkCancellation()
        guard activePageChecks == 0 else { throw DouyinChromeError.browserBusy }
        let browser = try browserForBackgroundPage()
        activePageChecks += 1
        defer { activePageChecks -= 1 }
        let target = try createPage(browser, address: url.absoluteString)
        defer { _ = try? browser.call("Target.closeTarget", params: ["targetId": target.target]) }
        var result = DouyinAuthorAccumulator(url: url)
        let started = ProcessInfo.processInfo.systemUptime
        var lastProgress = started
        var receivedPage = false
        while ProcessInfo.processInfo.systemUptime - started < AuthorReadLimits.totalTimeout {
            try Task.checkCancellation()
            let now = ProcessInfo.processInfo.systemUptime
            if let state = try evaluate(DouyinAuthorPageReader.expression, browser: browser, session: target.session) as? [String: Any] {
                if state["verification"] as? Bool == true { throw DouyinChromeError.searchVerificationRequired }
                if state["ready"] as? Bool == true {
                    if state["restricted"] as? Bool == true { throw DouyinAuthorError.unavailable }
                    if state["loggedIn"] as? Bool != true { throw DouyinChromeError.loginRequired }
                    let changed = try result.append(state)
                    if changed { lastProgress = now }
                    receivedPage = true
                    if changed || result.page.isComplete { await onUpdate(result.page) }
                    if result.page.isComplete || (mode == .preview && result.page.scannedCount > 0) { return result.page }
                    if result.page.scannedCount >= AuthorReadLimits.maximumPosts { break }
                    _ = try evaluate(DouyinAuthorPageReader.scroll, browser: browser, session: target.session)
                } else if receivedPage,
                          (state["page"] as? String).flatMap(URL.init(string:)).flatMap(DouyinAuthorAddress.canonicalProfile) != result.page.url {
                    throw DouyinAuthorError.changedPage
                }
            }
            if receivedPage && now - lastProgress > AuthorReadLimits.idleTimeout { break }
            if !receivedPage && now - started > AuthorReadLimits.initialTimeout { throw DouyinAuthorError.unavailable }
            try await Task.sleep(for: AuthorReadLimits.pollInterval)
        }
        guard receivedPage else { throw DouyinAuthorError.unavailable }
        var partial = result.page
        partial.warning = "官网未确认作品列表已结束，当前为部分结果。请重试读取全部，或勾选已加载的视频下载。"
        return partial
    }
}
