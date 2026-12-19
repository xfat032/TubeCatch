import Foundation
import Testing
@testable import TubeCatchCore

struct DouyinChromeDownloadServiceTests {
    @Test("Chrome 媒体下载仅接受抖音 HTTPS 媒体地址")
    func restrictsMediaToDouyinCDN() throws {
        let allowed = try #require(URL(string: "https://v26-web.douyinvod.com/video/sample"))
        #expect(DouyinChromeDownloadService.isMediaURL(allowed))
        for address in ["http://v26-web.douyinvod.com/sample", "https://x.douyinvod.com.example.com/sample",
                        "https://user@v26-web.douyinvod.com/sample", "https://v26-web.douyinvod.com:8080/sample"] {
            let url = try #require(URL(string: address))
            #expect(!DouyinChromeDownloadService.isMediaURL(url))
        }
    }

    @Test("新下载方式随队列保存，历史任务按旧下载方式恢复")
    func preservesDownloadMode() throws {
        let old = try JSONDecoder().decode(DownloadOptions.self, from: Data("{}".utf8))
        #expect(!old.usesDouyinChromeDownload)
        var options = DownloadOptions()
        options.usesDouyinChromeDownload = true
        let restored = try JSONDecoder().decode(DownloadOptions.self, from: JSONEncoder().encode(options))
        #expect(restored.usesDouyinChromeDownload)
    }

}
