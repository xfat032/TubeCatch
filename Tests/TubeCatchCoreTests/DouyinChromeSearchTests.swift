import Foundation
import Testing
@testable import TubeCatchCore

struct DouyinChromeSearchTests {
    @Test("取消阻塞的 DevTools 请求仍会关闭页面", .enabled(if: FileManager.default.isExecutableFile(atPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")))
    func cancelsPendingPageAndCleansUp() async throws {
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatchCancelTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: profile) }
        let service = DouyinChromeDownloadService(profile: profile)
        let ready = ChromeTestReadyFlag()
        let worker = Task { try await service.probePendingPage { ready.signal() } }
        for _ in 0..<500 {
            if ready.isReady { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(ready.isReady)
        worker.cancel()
        await #expect(throws: CancellationError.self) { try await worker.value }
        #expect(try await service.probePagesCleanedUp()) // Chrome acknowledges close before destroying the target.
        let creation = Task { try await service.probeCancelledCreation() }
        await #expect(throws: CancellationError.self) { try await creation.value }
        #expect(try await service.probePagesCleanedUp())
        await service.close()
    }

    @Test("网页读取超时后仍能使用同一连接确认状态", .enabled(if: FileManager.default.isExecutableFile(atPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")))
    func pendingPageDoesNotDisconnectBrowser() async throws {
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatchLoginTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: profile) }
        let service = DouyinChromeDownloadService(profile: profile)
        do {
            try await service.probeSlowLoginRead()
            await service.close()
        } catch {
            await service.close()
            throw error
        }
    }

    @Test("后台工作页面保持无窗口模式和桌面浏览器标识", .enabled(if: FileManager.default.isExecutableFile(atPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")))
    func backgroundPageConfiguration() async throws {
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatchBackgroundTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: profile) }
        let service = DouyinChromeDownloadService(profile: profile)
        do {
            let state = try await service.probeBackgroundPage()
            #expect(state.headless)
            #expect(state.agent.contains("Chrome/"))
            #expect(!state.agent.contains("HeadlessChrome/"))
            await service.close()
        } catch {
            await service.close()
            throw error
        }
    }

    @Test("读取视频页卡片并忽略隐藏的综合搜索结果", .enabled(if: FileManager.default.isExecutableFile(atPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")))
    func readsRenderedCards() throws {
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatchSearchTest-\(UUID())")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: profile) }
        let browser = try ChromeDevToolsPipe(chrome: URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"), profile: profile, headless: true)
        defer { try? browser.closeAndWait() }
        let html = """
        <div id="search-content-area">
        <div style="display:none"><div class="search-result-card"><a href="https://www.douyin.com/video/7707297749037590970">
        <div class="videoImage"><span>00:35</span></div><div>旧结果</div><span>@</span><span>作者</span></a></div></div>
        <div class="search-result-card"><a href="https://www.douyin.com/video/7707865102045902291">
        <div class="videoImage"><div>00:50</div><span>410</span></div>
        <div>七天 #翻唱</div><span><span>@</span><span>歌手</span></span><span>3天前</span></a></div>
        <div class="search-result-card"><a href="https://www.douyin.com/video/7707213197085919481">
        <div class="videoImage"><span>图文</span></div><div>图文内容</div><span>@</span><span>作者</span></a></div>
        </div>
        """
        let target = try #require(browser.call("Target.createTarget", params: ["url": "about:blank"])["targetId"] as? String)
        let session = try #require(browser.call("Target.attachToTarget", params: ["targetId": target, "flatten": true])["sessionId"] as? String)
        let frame = try #require(browser.call("Page.getFrameTree", session: session)["frameTree"] as? [String: Any])
        let frameID = try #require((frame["frame"] as? [String: Any])?["id"] as? String)
        _ = try browser.call("Page.setDocumentContent", params: ["frameId": frameID, "html": html], session: session)
        let result = try browser.call("Runtime.evaluate", params: ["expression": DouyinChromeSearchCards.expression, "returnByValue": true], session: session)
        let state = try #require((result["result"] as? [String: Any])?["value"] as? [String: Any])
        let videos = DouyinChromeSearchCards.videos(from: state["cards"] as? [[String: Any]] ?? [], limit: 20)
        #expect(videos.map(\.id) == ["douyin-7707865102045902291"])
        #expect(videos.first?.title == "七天 #翻唱")
        #expect(videos.first?.channel == "歌手")
        #expect(state["verification"] as? Bool == false)
        _ = try browser.call("Runtime.evaluate", params: ["expression": """
            const challenge = document.createElement('iframe');
            challenge.id = 'captcha-verify-frame';
            challenge.width = '280'; challenge.height = '180';
            document.body.appendChild(challenge);
            """], session: session)
        let next = try browser.call("Runtime.evaluate", params: ["expression": DouyinChromeSearchCards.expression, "returnByValue": true], session: session)
        let verifiedPage = try #require((next["result"] as? [String: Any])?["value"] as? [String: Any])
        #expect(verifiedPage["verification"] as? Bool == true)

    }

    @Test("官网卡片保留作品信息，过滤图文和无效 ID，并去重")
    func convertsVideoCards() {
        let video: [String: Any] = ["id": "7707865102045902291", "title": "七天 #翻唱", "duration": "00:50",
                                    "channel": "歌手", "published": "3天前", "thumbnail": "https://p3.douyinpic.com/cover.jpeg"]
        let image: [String: Any] = ["id": "7707297749037590970", "title": "七天图文", "duration": "图文"]
        let invalid: [String: Any] = ["id": "../7707297749037590970", "title": "无效", "duration": "00:50"]
        let videos = DouyinChromeSearchCards.videos(from: [video, image, invalid, video], limit: 20)
        #expect(videos.count == 1)
        #expect(videos.first?.url.absoluteString == "https://www.douyin.com/video/7707865102045902291")
        #expect(videos.first?.title == "七天 #翻唱")
        #expect(videos.first?.durationSeconds == 50)
        #expect(videos.first?.channel == "歌手")
        #expect(videos.first?.publishedText == "3天前")
        #expect(videos.first?.isSelectableForDownload == true)
    }

    @Test("官网卡片支持小时级时长并遵守结果上限")
    func preservesHoursAndLimit() {
        let cards: [[String: Any]] = [
            ["id": "7707865102045902291", "title": "演出", "duration": "1:02:03"],
            ["id": "7707297749037590970", "title": "片段", "duration": "00:35"]
        ]
        let videos = DouyinChromeSearchCards.videos(from: cards, limit: 1)
        #expect(videos.count == 1)
        #expect(videos.first?.durationSeconds == 3723)
    }
}

private extension DouyinChromeDownloadService {
    func probeCancelledCreation() throws {
        let browser = try browserForBackgroundPage()
        withUnsafeCurrentTask { $0?.cancel() }
        _ = try createPage(browser, address: "about:blank")
    }

    func probeSlowLoginRead() throws {
        let browser = try browserForBackgroundPage()
        let page = try createPage(browser, address: "about:blank")
        defer { _ = try? browser.call("Target.closeTarget", params: ["targetId": page.target]) }
        // A late reply to the old read must never be used as the next read's reply.
        let pending = try browser.call("Runtime.evaluate", params: [
            "expression": "new Promise(resolve => setTimeout(() => resolve(false), 8500))",
            "awaitPromise": true, "returnByValue": true
        ], session: page.session, pollingPage: true)
        #expect(pending.isEmpty)
        let confirmed = try browser.call("Runtime.evaluate", params: [
            "expression": "new Promise(resolve => setTimeout(() => resolve(true), 1000))",
            "awaitPromise": true, "returnByValue": true
        ], session: page.session, pollingPage: true)
        #expect((confirmed["result"] as? [String: Any])?["value"] as? Bool == true)
    }

    func probePendingPage(onReady: @Sendable () -> Void) throws {
        let browser = try browserForBackgroundPage()
        let page = try createPage(browser, address: "about:blank")
        defer { _ = try? browser.call("Target.closeTarget", params: ["targetId": page.target]) }
        onReady()
        _ = try browser.call("Runtime.evaluate", params: ["expression": "new Promise(() => {})", "awaitPromise": true], session: page.session)
    }

    func probeRemainingPageCount() throws -> Int {
        let browser = try browserForBackgroundPage()
        let targets = try browser.call("Target.getTargets")["targetInfos"] as? [[String: Any]] ?? []
        return targets.filter { $0["type"] as? String == "page" }.count
    }

    func probePagesCleanedUp() async throws -> Bool {
        for _ in 0..<50 {
            if try probeRemainingPageCount() <= 1 { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    func probeBackgroundPage() throws -> (headless: Bool, agent: String) {
        let browser = try browserForBackgroundPage()
        let page = try createPage(browser, address: "about:blank")
        defer { _ = try? browser.call("Target.closeTarget", params: ["targetId": page.target]) }
        let agent = try evaluate("navigator.userAgent", browser: browser, session: page.session) as? String ?? ""
        return (browser.isHeadless, agent)
    }
}

private final class ChromeTestReadyFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var ready = false
    var isReady: Bool { lock.withLock { ready } }
    func signal() { lock.withLock { ready = true } }
}
