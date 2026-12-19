import Foundation
import Testing
@testable import TubeCatchCore

@Suite("BilibiliSearchService")
struct BilibiliSearchServiceTests {
    @Test("解析 B站 yt-dlp JSON 搜索结果")
    func parseBilibiliSearchOutput() throws {
        let output = """
        {"id":"BV1xx411c7mD","title":"国蛋 Test","uploader":"UP 主","duration":390,"timestamp":1716163200,"thumbnail":"https://i0.hdslb.com/bfs/archive/test.jpg","webpage_url":"https://www.bilibili.com/video/BV1xx411c7mD"}
        """

        let videos = try BilibiliSearchService.parseSearchOutput(output)

        #expect(videos.count == 1)
        #expect(videos[0].id == "bilibili-BV1xx411c7mD")
        #expect(videos[0].platform == .bilibili)
        #expect(videos[0].title == "国蛋 Test")
        #expect(videos[0].channel == "UP 主")
        #expect(videos[0].durationSeconds == 390)
        #expect(videos[0].url.absoluteString == "https://www.bilibili.com/video/BV1xx411c7mD")
    }

    @Test("解析 B站网页搜索 API 结果并清理高亮标签")
    func parseBilibiliWebSearchOutput() throws {
        let output = """
        {
          "code": 0,
          "message": "OK",
          "data": {
            "result": [
              {
                "type": "video",
                "aid": 1603459913,
                "bvid": "BV1Rm421x7CQ",
                "title": "孩子的天空<em class=\\"keyword\\">视频背景</em>舞台<em class=\\"keyword\\">LED视频</em>",
                "author": "视频剪辑和制作",
                "duration": "3:41",
                "pubdate": 1713671545,
                "pic": "//i2.hdslb.com/bfs/archive/test.jpg",
                "arcurl": "http://www.bilibili.com/video/av1603459913"
              }
            ]
          }
        }
        """

        let response = try BilibiliSearchService.parseWebSearchOutput(Data(output.utf8), maxResults: 20)

        #expect(response.videos.count == 1)
        #expect(response.videos[0].id == "bilibili-BV1Rm421x7CQ")
        #expect(response.videos[0].title == "孩子的天空视频背景舞台LED视频")
        #expect(response.videos[0].channel == "视频剪辑和制作")
        #expect(response.videos[0].durationSeconds == 221)
        #expect(response.videos[0].url.absoluteString == "https://www.bilibili.com/video/BV1Rm421x7CQ")
        #expect(response.videos[0].thumbnailURL?.absoluteString == "https://i2.hdslb.com/bfs/archive/test.jpg")
        #expect(response.videos[0].publishedText != "未知日期")
    }

    @Test("逐条解析 B站链接")
    func resolveLinks() async throws {
        let fakeYTDLP = try Self.makeFakeSearchYTDLP(
            stdout: """
            {"id":"BVLink123","title":"链接视频","uploader":"UP","duration":120,"webpage_url":"https://www.bilibili.com/video/BVLink123"}
            """,
            stderr: "",
            exitCode: 0
        )
        let service = BilibiliSearchService(ytdlpPath: fakeYTDLP.path)

        let response = try await service.resolveLinks("https://www.bilibili.com/video/BVLink123")

        #expect(response.videos.map(\.title) == ["链接视频"])
        #expect(response.videos.first?.platform == .bilibili)
    }

    private static func makeFakeSearchYTDLP(stdout: String, stderr: String, exitCode: Int32) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TubeCatchBilibiliSearchTests-\(UUID().uuidString)", isDirectory: true)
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
