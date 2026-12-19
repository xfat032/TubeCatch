import Foundation
import Testing
@testable import TubeCatchCore

@Suite("DouyinSearchService")
struct DouyinSearchServiceTests {
    @Test("从分享文案中提取并去重抖音链接")
    func extractDouyinURLs() throws {
        let input = """
        3.21 复制打开抖音，看看【某某的作品】这是分享内容……
        https://v.douyin.com/aaa1/。
        https://v.douyin.com/aaa1/,
        https://www.example.com/not-douyin
        https://www.douyin.com/video/1234567890
        """

        let urls = DouyinSearchService.extractDouyinURLs(from: input)

        #expect(urls.map(\.absoluteString) == [
            "https://v.douyin.com/aaa1/",
            "https://www.douyin.com/video/1234567890"
        ])
    }

    @Test("无抖音链接时报错")
    func resolveLinksWithoutDouyinURL() async {
        let service = DouyinSearchService(ytdlpPath: "/bin/echo")

        await #expect(throws: SearchServiceError.douyinInvalidURL) {
            _ = try await service.resolveLinks("这里只是普通文本，没有抖音链接")
        }
    }

    @Test("逐条解析、按视频 ID 去重并保留失败统计")
    func resolveLinksDeduplicatesByVideoID() async throws {
        let fakeYTDLP = try Self.makeFakeSearchYTDLP()
        let service = DouyinSearchService(ytdlpPath: fakeYTDLP.path)

        let response = try await service.resolveLinks(
            """
            https://v.douyin.com/aaa1/
            https://v.douyin.com/aaa2/
            https://www.douyin.com/video/999888777666555444
            https://v.douyin.com/dead1/
            """
        )

        #expect(response.videos.count == 2)
        #expect(response.videos.map(\.id) == [
            "douyin-1234567890123456789",
            "douyin-999888777666555444"
        ])
        #expect(response.videos.first?.platform == .douyin)
        #expect(response.videos.first?.url.absoluteString == "https://www.douyin.com/video/1234567890123456789")
        #expect(response.batchSummary?.successCount == 2)
        #expect(response.batchSummary?.duplicateCount == 1)
        #expect(response.batchSummary?.failedCount == 1)
    }

    @Test("匿名模式会把抖音 Fresh Cookies 识别为需要浏览器验证")
    func anonymousCookieFailureIsMarkedAsProtected() async throws {
        let fakeYTDLP = try Self.makeFakeSearchYTDLP()
        let service = DouyinSearchService(ytdlpPath: fakeYTDLP.path)

        let response = try await service.resolveLinks("https://v.douyin.com/cookie1/")

        #expect(response.videos.isEmpty)
        #expect(response.failedLinks.count == 1)
        #expect(response.failedLinks.first?.reason == .cookieRequired)
    }

    @Test("抖音已保存登录状态后会复用独立本机认证文件")
    func savedDouyinAuthUsesLocalCookiesFile() async throws {
        let fakeYTDLP = try Self.makeFakeSearchYTDLP()
        let service = DouyinSearchService(ytdlpPath: fakeYTDLP.path)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TubeCatchDouyinAuth-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cookiesFile = try Self.makeValidDouyinCookiesFile(in: folder)
        let authSettings = DouyinAuthSettings(
            douyinAuthMode: .browserCookies,
            douyinBrowserCookieSource: .chrome,
            douyinCookiesFileBookmarkData: try Self.makeBookmarkData(for: cookiesFile),
            douyinCookiesFileDisplayName: "douyin-cookies.txt"
        )

        let success = try await service.resolveLink(
            URL(string: "https://v.douyin.com/browser-ok/")!,
            authSettings: authSettings,
            requireSavedAuth: true
        )
        #expect(success.id == "douyin-browser-cookie-ok")

        let response = try await service.resolveLinks(
            """
            https://v.douyin.com/browser-rejected/
            """,
            authSettings: authSettings
        )

        #expect(response.failedLinks.map(\.reason) == [.cookiesRejected])
    }

    @Test("下载前校验要求本机认证文件")
    func downloadVerificationRequiresSavedAuth() async throws {
        let executable = try Self.makeFakeSearchYTDLP()
        let service = DouyinSearchService(ytdlpPath: executable.path)
        let url = try #require(URL(string: "https://v.douyin.com/aaa1/"))
        await #expect(throws: SearchServiceError.douyinCookieRequired) {
            _ = try await service.resolveLink(url, requireSavedAuth: true)
        }
    }

    @Test("HTTP 403 与 Cookie 提示同时出现时识别为平台限制")
    func platformRestrictionIsNotCookieRejection() async throws {
        let executable = try Self.makeFakeSearchYTDLP()
        let service = DouyinSearchService(ytdlpPath: executable.path)
        let url = try #require(URL(string: "https://v.douyin.com/blocked1/"))
        await #expect(throws: SearchServiceError.douyinPlatformRestricted) {
            _ = try await service.resolveLink(url)
        }
    }

    private static func makeFakeSearchYTDLP() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TubeCatchDouyinSearchTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let scriptURL = folder.appendingPathComponent("yt-dlp")
        let script = """
        #!/bin/sh
        for last_arg do :; done
        case "$last_arg" in
          *aaa1*|*aaa2*)
            cat <<'STDOUT'
        {"id":"1234567890123456789","title":"重复视频","uploader":"作者 A","duration":18,"webpage_url":"https://www.douyin.com/video/1234567890123456789","thumbnail":"https://example.com/a.jpg"}
        STDOUT
            exit 0
            ;;
          *999888777666555444*)
            cat <<'STDOUT'
        {"id":"999888777666555444","title":"另一个视频","uploader":"作者 B","duration":24,"webpage_url":"https://www.douyin.com/video/999888777666555444","thumbnail":"https://example.com/b.jpg"}
        STDOUT
            exit 0
            ;;
          *browser-ok*)
            case " $* " in
              *" --cookies "*)
                cat <<'STDOUT'
        {"id":"browser-cookie-ok","title":"浏览器验证通过","uploader":"作者 C","duration":12,"webpage_url":"https://www.douyin.com/video/browser-cookie-ok","thumbnail":"https://example.com/c.jpg"}
        STDOUT
                exit 0
                ;;
              *)
                cat >&2 <<'STDERR'
        ERROR: [douyin] Fresh cookies are needed
        STDERR
                exit 1
                ;;
            esac
            ;;
          *browser-rejected*|*cookie1*)
            cat >&2 <<'STDERR'
        ERROR: [douyin] Fresh cookies are needed
        STDERR
            exit 1
            ;;
          *blocked1*)
            case " $* " in
              *" --no-warnings "*) ;;
              *) printf '%s\n' 'WARNING: [Douyin] HTTP Error 403: Forbidden' >&2 ;;
            esac
            printf '%s\n' 'ERROR: [Douyin] Fresh cookies (not necessarily logged in) are needed' >&2
            exit 1
            ;;
          *dead1*)
            cat >&2 <<'STDERR'
        ERROR: [douyin] dead1: Video unavailable
        STDERR
            exit 1
            ;;
          *)
            cat >&2 <<'STDERR'
        ERROR: [douyin] unsupported url
        STDERR
            exit 1
            ;;
        esac
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        return scriptURL
    }

    private static func makeValidDouyinCookiesFile(in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("douyin-cookies.txt")
        let contents = """
        # Netscape HTTP Cookie File
        .douyin.com\tTRUE\t/\tTRUE\t1893456000\todin_tt\tredacted
        www.douyin.com\tFALSE\t/\tTRUE\t1893456000\ts_v_web_id\tredacted
        """
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func makeBookmarkData(for url: URL) throws -> Data {
        try url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }
}
