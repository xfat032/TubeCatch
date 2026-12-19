import Foundation
import Testing
@testable import TubeCatchCore

struct DouyinChromePlayerSourceTests {
    @Test("播放器 blob 回退必须匹配视频元素、作品 ID 和 HTTPS CDN，拒绝加密媒体", .enabled(if: FileManager.default.isExecutableFile(atPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")))
    func validatesPlayerOwnership() throws {
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatchPlayerTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: profile) }
        let browser = try ChromeDevToolsPipe(chrome: URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"), profile: profile, headless: true)
        defer { try? browser.closeAndWait() }
        let target = try #require(browser.call("Target.createTarget", params: ["url": "about:blank"])["targetId"] as? String)
        let session = try #require(browser.call("Target.attachToTarget", params: ["targetId": target, "flatten": true])["sessionId"] as? String)
        let expression = #"""
        (() => {
            const sourceFor = \#(DouyinChromePlayerSource.function);
            const url = 'https://v26-web.douyinvod.com/sample.mp4';
            const video = {videoWidth: 1080, mediaKeys: null, currentSrc: 'blob:sample'};
            const player = {video, config: {awemeInfo: {awemeId: '123', video: {playAddr: [{src: url}]}}}};
            const results = [sourceFor(video, player, '123') === url,
                sourceFor({...video, currentSrc: url}, null, '123') === url,
                sourceFor(video, player, '456') === '',
                sourceFor(video, {...player, video: {}}, '123') === '',
                sourceFor({...video, mediaKeys: {}}, player, '123') === '',
                sourceFor({...video, videoWidth: 0}, player, '123') === '',
                sourceFor(video, player, null) === ''];
            for (const bad of ['http://v26-web.douyinvod.com/a', 'https://douyinvod.com.evil.test/a',
                               'https://user@v26-web.douyinvod.com/a', 'https://v26-web.douyinvod.com:8443/a']) {
                player.config.awemeInfo.video.playAddr = [{src: bad}];
                results.push(sourceFor(video, player, '123') === '');
            }
            player.config.awemeInfo.video.playAddr = null;
            results.push(sourceFor(video, player, '123') === '');
            return results;
        })()
        """#
        let result = try browser.call("Runtime.evaluate", params: ["expression": expression, "returnByValue": true], session: session)
        let checks = try #require((result["result"] as? [String: Any])?["value"] as? [Bool])
        #expect(checks.count == 12)
        #expect(checks.allSatisfy { $0 })
    }
}
