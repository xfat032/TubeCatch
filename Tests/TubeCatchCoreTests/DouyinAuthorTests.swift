import Foundation
import Testing
@testable import TubeCatchCore

struct DouyinAuthorTests {
    let profile = URL(string: "https://www.douyin.com/user/MS4wAuthor123")!

    @Test("作者链接只接受官方 HTTPS 主页或分享短链")
    func validatesAddresses() throws {
        #expect(try DouyinAuthorAddress.parse("作者分享 https://www.douyin.com/user/MS4wAuthor123?modal_id=123。") == profile)
        #expect(try DouyinAuthorAddress.parse("https://v.douyin.com/AbCdEf1/").host == "v.douyin.com")
        for input in ["http://www.douyin.com/user/MS4wAuthor123", "https://www.douyin.com.evil.test/user/MS4wAuthor123",
                      "https://user@www.douyin.com/user/MS4wAuthor123", "https://www.douyin.com:8443/user/MS4wAuthor123",
                      "https://www.douyin.com/video/12345678", "https://www.douyin.com/user/self", "不是链接"] {
            #expect(throws: DouyinAuthorError.self) { try DouyinAuthorAddress.parse(input) }
        }
    }

    @Test("分页去重、图文过滤、末尾与总数核对，空闲不等于全部")
    func accumulatesPages() throws {
        var accumulator = DouyinAuthorAccumulator(url: profile)
        func state(_ cards: [[String: Any]], end: Bool = false) -> [String: Any] {
            ["page": profile.absoluteString, "name": "作者", "cards": cards, "expected": 3, "end": end]
        }
        let first: [String: Any] = ["id": "12345678", "kind": "video", "title": "第一条", "duration": 8103.0]
        let second: [String: Any] = ["id": "12345679", "kind": "video", "title": "第二条", "duration": 5015.0]
        let image: [String: Any] = ["id": "12345680", "kind": "image", "title": "图文"]
        _ = try accumulator.append(state([first]))
        #expect(!accumulator.page.isComplete)
        _ = try accumulator.append(state([first]))
        #expect(accumulator.page.scannedCount == 1)
        _ = try accumulator.append(state([first], end: true))
        #expect(!accumulator.page.isComplete)
        _ = try accumulator.append(state([first, second, image], end: true))
        #expect(accumulator.page.isComplete)
        #expect(accumulator.page.scannedCount == 3)
        #expect(accumulator.page.videos.map(\.id) == ["douyin-12345678", "douyin-12345679"])
        #expect(accumulator.page.videos.map(\.durationSeconds) == [8, 5])
        #expect(throws: DouyinAuthorError.self) {
            _ = try accumulator.append(["page": "https://www.douyin.com/user/OtherAuthor", "cards": []])
        }
    }

    @Test("作者 DOM 读取排除喜欢、推荐、图文与私密卡片", .enabled(if: FileManager.default.isExecutableFile(atPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")))
    func scopesRenderedCards() throws {
        let profileDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatchAuthorTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: profileDirectory) }
        let browser = try ChromeDevToolsPipe(chrome: URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"), profile: profileDirectory, headless: true)
        defer { try? browser.closeAndWait() }
        let target = try #require(browser.call("Target.createTarget", params: ["url": "about:blank"])["targetId"] as? String)
        let session = try #require(browser.call("Target.attachToTarget", params: ["targetId": target, "flatten": true])["sessionId"] as? String)
        let setup = #"""
        document.body.innerHTML = `<div id="douyin-header"><a href="/user/self">我的</a></div>
          <div data-e2e="user-info"><h1>测试作者</h1></div><div role="tab">作品<span data-e2e="user-tab-count">3</span></div>
          <div data-e2e="user-like-tab"><li><a href="https://www.douyin.com/video/99999999">喜欢列表</a></li></div>
          <div data-e2e="user-post-list"><ul>
          <li id="public"><a href="https://www.douyin.com/video/12345678"><p>作品标题</p></a></li>
          <li><a href="https://www.douyin.com/note/12345679"><p>图文</p></a></li>
          <li id="private"><a href="https://www.douyin.com/video/12345680"><p>私密作品</p></a></li>
          </ul><div>暂时没有更多了</div></div>
          <footer><a href="https://www.douyin.com/video/88888888">推荐</a></footer>`;
        document.getElementById('public').__reactFiber$fixture = {return: {memoizedProps:{itemInfo:{awemeId:'12345678',awemeType:0,desc:'完整标题',video:{duration:8103,cover:'https://p3.douyinpic.com/test.jpg'}}}}};
        document.getElementById('private').__reactFiber$fixture = {return: {memoizedProps:{itemInfo:{awemeId:'12345680',isPrivate:true}}}};
        """#
        _ = try browser.call("Runtime.evaluate", params: ["expression": setup], session: session)
        let expression = "(\(DouyinAuthorPageReader.function))('\(profile.absoluteString)')"
        let result = try browser.call("Runtime.evaluate", params: ["expression": expression, "returnByValue": true], session: session)
        let state = try #require((result["result"] as? [String: Any])?["value"] as? [String: Any])
        var accumulator = DouyinAuthorAccumulator(url: profile)
        _ = try accumulator.append(state)
        #expect(accumulator.page.isComplete)
        #expect(accumulator.page.scannedCount == 3)
        #expect(accumulator.page.videos.count == 1)
        #expect(accumulator.page.videos.first?.title == "完整标题")
        #expect(accumulator.page.videos.first?.durationSeconds == 8)
    }
}
