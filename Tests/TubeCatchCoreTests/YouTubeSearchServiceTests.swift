import Foundation
import Testing
@testable import TubeCatchCore

@Suite("YouTubeSearchService")
struct YouTubeSearchServiceTests {
    @Test("解析 yt-dlp 逐行 JSON 搜索结果")
    func parseSearchOutput() throws {
        let output = """
        {"id":"abc123","title":"蛋堡 Test","uploader":"Soft Lipa","duration":390,"upload_date":"20240520","thumbnail":"https://i.ytimg.com/vi/abc123/hqdefault.jpg","webpage_url":"https://www.youtube.com/watch?v=abc123","live_status":"not_live"}
        {"id":"live123","title":"直播","uploader":"Live Channel","duration":0,"upload_date":"20240521","thumbnail":"https://i.ytimg.com/vi/live123/hqdefault.jpg","webpage_url":"https://www.youtube.com/watch?v=live123","live_status":"is_live"}
        """

        let videos = try YouTubeSearchService.parseSearchOutput(output)

        #expect(videos.count == 2)
        #expect(videos[0].id == "youtube-abc123")
        #expect(videos[0].platform == .youtube)
        #expect(videos[0].title == "蛋堡 Test")
        #expect(videos[0].channel == "Soft Lipa")
        #expect(videos[0].durationSeconds == 390)
        #expect(videos[0].isLive == false)
        #expect(videos[1].isLive == true)
    }

    @Test("解析 yt-dlp flat 搜索结果的 url 字段")
    func parseFlatSearchOutputURL() throws {
        let output = """
        {"_type":"url","ie_key":"Youtube","id":"TVqEwvbZP30","url":"https://www.youtube.com/watch?v=TVqEwvbZP30","title":"RIIZE Fame","duration":226.0,"uploader":"SMTOWN and RIIZE","thumbnails":[{"url":"https://i.ytimg.com/vi/TVqEwvbZP30/hqdefault.jpg","width":480,"height":360}]}
        """

        let videos = try YouTubeSearchService.parseSearchOutput(output)

        #expect(videos.count == 1)
        #expect(videos[0].id == "youtube-TVqEwvbZP30")
        #expect(videos[0].url.absoluteString == "https://www.youtube.com/watch?v=TVqEwvbZP30")
        #expect(videos[0].title == "RIIZE Fame")
        #expect(videos[0].durationSeconds == 226)
    }

    @Test("解析时过滤不可用和年龄限制视频")
    func parseSearchOutputFiltersUnavailableItems() throws {
        let output = """
        {"id":"ok123","title":"可用视频","uploader":"Channel","duration":120,"upload_date":"20240520","webpage_url":"https://www.youtube.com/watch?v=ok123","live_status":"not_live","availability":"public"}
        {"id":"private123","title":"Private video","uploader":"Channel","duration":120,"upload_date":"20240520","webpage_url":"https://www.youtube.com/watch?v=private123","live_status":"not_live","availability":"private"}
        {"id":"age123","title":"Age limited","uploader":"Channel","duration":120,"upload_date":"20240520","webpage_url":"https://www.youtube.com/watch?v=age123","live_status":"not_live","age_limit":18}
        """

        let videos = try YouTubeSearchService.parseSearchOutput(output)

        #expect(videos.map(\.id) == ["youtube-ok123"])
    }

    @Test("单条视频不可用不会让整个搜索失败")
    func searchContinuesWhenOneItemUnavailable() async throws {
        let fakeYTDLP = try Self.makeFakeSearchYTDLP(
            stdout: """
            {"id":"ok123","title":"正常视频","uploader":"Channel","duration":120,"upload_date":"20240520","webpage_url":"https://www.youtube.com/watch?v=ok123","live_status":"not_live"}
            """,
            stderr: "ERROR: [youtube] dead123: This video is not available",
            exitCode: 1
        )
        let service = YouTubeSearchService(ytdlpPath: fakeYTDLP.path)

        let response = try await service.searchWithDiagnostics(keyword: "失效混合结果", maxResults: 50)

        #expect(response.videos.map(\.id) == ["youtube-ok123"])
        #expect(response.skippedUnavailableCount == 1)
        #expect(response.warningMessage == "部分视频不可用，已自动跳过")
    }

    @Test("逐条解析 YouTube 链接")
    func resolveLinks() async throws {
        let fakeYTDLP = try Self.makeFakeSearchYTDLP(
            stdout: """
            {"id":"link123","title":"链接视频","uploader":"Channel","duration":180,"upload_date":"20240520","webpage_url":"https://www.youtube.com/watch?v=link123","live_status":"not_live"}
            """,
            stderr: "",
            exitCode: 0
        )
        let service = YouTubeSearchService(ytdlpPath: fakeYTDLP.path)

        let response = try await service.resolveLinks("https://www.youtube.com/watch?v=link123")

        #expect(response.videos.map(\.title) == ["链接视频"])
        #expect(response.videos.first?.platform == .youtube)
        #expect(response.videos.first?.url.absoluteString == "https://www.youtube.com/watch?v=link123")
    }

    @Test("解析 yt-dlp upload_date")
    func parseUploadDate() {
        #expect(YouTubeSearchService.parseUploadDate("20240520") != nil)
        #expect(YouTubeSearchService.parseUploadDate(nil) == nil)
        #expect(YouTubeSearchService.parseUploadDate("bad") == nil)
    }

    private static func makeFakeSearchYTDLP(stdout: String, stderr: String, exitCode: Int32) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TubeCatchSearchTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let scriptURL = folder.appendingPathComponent("yt-dlp")
        let script = """
        #!/bin/sh
        cat <<'STDOUT'
        \(stdout)
        STDOUT
        cat >&2 <<'STDERR'
        \(stderr)
        STDERR
        exit \(exitCode)
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        return scriptURL
    }
}
