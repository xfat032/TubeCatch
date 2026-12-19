import Foundation
import Testing
@testable import TubeCatchCore

@Suite("DouyinKeywordSearchService")
struct DouyinKeywordSearchServiceTests {
    @Test("原词无结果时可以补搜相关视频且只补搜一次")
    func expandsEmptySearch() {
        #expect(DouyinKeywordSearchService.queryTerms(for: "七天") == ["七天", "七天 相关视频"])
        #expect(DouyinKeywordSearchService.queryTerms(for: "旅行") == ["旅行", "旅行 相关视频"])
        #expect(DouyinKeywordSearchService.queryTerms(for: "七天 相关视频") == ["七天 相关视频"])
    }

    @Test("读取公开搜索结果标题，过滤非视频网址并按视频 ID 去重")
    func parsesIndividualVideos() {
        let html = """
        <h3 class="res-title">
          <a href="https://www.so.com/link?m=index" data-mdurl="https://www.douyin.com/video/7162837936407350558?from=search">
            <em>咖啡</em>拉花&nbsp;教程 &amp; &#x5B9E;操
          </a>
        </h3>
        <h3><a href="http://douyin.com/video/7162837936407350558/">重复结果</a></h3>
        <h3><a href="https://www.douyin.com/collection/7135730711230679053">合集</a></h3>
        <h3><a href="https://www.douyin.com.example.com/video/7297546850469498139">其他网站</a></h3>
        <h3><a href="https://www.douyin.com/video/7297546850469498139/info">其他页面</a></h3>
        <h3><a href="https://www.douyin.com/video/6877437627226737920">手把手教拉花</a></h3>
        """

        let videos = DouyinKeywordSearchService.parseResults(html)

        #expect(videos.map(\.id) == ["douyin-7162837936407350558", "douyin-6877437627226737920"])
        #expect(videos.map(\.title) == ["咖啡拉花 教程 & 实操", "手把手教拉花"])
        #expect(videos.first?.url.absoluteString == "https://www.douyin.com/video/7162837936407350558")
        #expect(videos.allSatisfy { $0.platform == .douyin && $0.isSelectableForDownload })
    }

    @Test("关键词作为查询参数编码")
    func encodesKeyword() {
        let url = DouyinKeywordSearchService.searchURL(keyword: "猫咪 & 咖啡?", page: 2)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(query == [
            URLQueryItem(name: "q", value: "猫咪 & 咖啡? site:douyin.com"),
            URLQueryItem(name: "pn", value: "2")
        ])
    }
}
