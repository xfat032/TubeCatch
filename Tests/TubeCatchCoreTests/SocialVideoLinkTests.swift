import Foundation
import Testing
@testable import TubeCatchCore

struct SocialVideoLinkTests {
    @Test("分享文案提取、域名校验与去追踪参数")
    func extractLinks() {
        let instagram = SocialVideoLinkService.extractURLs("看这个 https://www.instagram.com/reel/Ab_-12/?igsh=secret。 再看 https://instagram.com/reel/Ab_-12/", platform: .instagram)
        #expect(instagram.detected == 2)
        #expect(instagram.urls.map(\.absoluteString) == ["https://www.instagram.com/reel/Ab_-12/"])
        let tiktok = SocialVideoLinkService.extractURLs("https://vm.tiktok.com/Abc12/ https://www.tiktok.com/@name/video/123456?is_from_webapp=1", platform: .tiktok)
        #expect(tiktok.urls.count == 2)
        for link in ["https://instagram.com.evil.test/reel/abc/", "https://instagram.com/author/", "https://instagram.com/stories/a/123/", "https://tiktok.com/@a/photo/123", "https://tiktok.com/@a/live", "https://tiktok.com/@a", "https://www.tiktok.com/collection/123", "https://user:pass@www.instagram.com/p/a/"] {
            #expect(SocialVideoLinkService.normalizedURL(URL(string: link)!, platform: .instagram) == nil)
            #expect(SocialVideoLinkService.normalizedURL(URL(string: link)!, platform: .tiktok) == nil)
        }
    }

    @Test("批量解析保留成功项、去重且不把 CDN 链接当视频来源")
    func partialBatch() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = try script(in: root, body: #"""
        for arg in "$@"; do
          case "$arg" in
            *bad*) echo 'ERROR: [Instagram] You need to log in to access this content' >&2; exit 1 ;;
          esac
        done
        echo '{"id":"same","title":"视频","duration":8,"uploader":"作者","webpage_url":"https://cdn.test/signed.mp4?token=secret","formats":[{"ext":"mp4","url":"https://cdn.test/video.mp4"}]}'
        """#)
        let response = try await SocialVideoLinkService(ytdlpPath: executable.path).resolveLinks(
            "https://instagram.com/p/ok/ https://instagram.com/reel/same/ https://instagram.com/p/bad/ https://instagram.com/p/ok/?igsh=1", platform: .instagram)
        #expect(response.videos.map(\.id) == ["instagram-same"])
        #expect(response.videos.first?.url.absoluteString == "https://www.instagram.com/p/ok/")
        #expect(response.batchSummary?.duplicateCount == 2)
        #expect(response.failedLinks.count == 1)
        #expect(response.failedLinks.first?.message.contains("Instagram 需要登录") == true)
        #expect(response.failedLinks.first?.message.contains("YouTube") == false)
    }

    @Test("拒绝图集、图片、直播和无视频格式的结果")
    func rejectsUnsupportedResults() throws {
        for output in [#"{"id":"a","entries":[{"id":"b"}]}"#,
                       #"{"id":"a","is_live":true}"#,
                       #"{"id":"a","formats":[{"ext":"jpg","url":"https://cdn.test/image.jpg"}]}"#,
                       #"{"id":"a","formats":[{"ext":"mp4","vcodec":"none","url":"https://cdn.test/audio.mp4"}]}"#] {
            #expect(throws: (any Error).self) {
                try SocialVideoLinkService.parseVideo(output, platform: .instagram, originalURL: URL(string: "https://instagram.com/p/a/")!)
            }
        }
    }

    @Test("取消解析会停止真实子进程")
    func cancellation() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = try script(in: root, body: "touch '\(root.appendingPathComponent("started").path)'\nexec /bin/sleep 20")
        let service = SocialVideoLinkService(ytdlpPath: executable.path, registry: DownloadProcessRegistry())
        let worker = Task { try await service.resolveLinks("https://www.tiktok.com/@a/video/123", platform: .tiktok) }
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("started").path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let start = Date()
        worker.cancel()
        do { _ = try await worker.value; Issue.record("Cancelled parse returned success") }
        catch { #expect(error is CancellationError) }
        #expect(Date().timeIntervalSince(start) < 3)
    }

    @Test("认证文件按平台隔离并保留 HttpOnly，旧历史可读取")
    func authentication() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = "# Netscape HTTP Cookie File\n#HttpOnly_.instagram.com\tTRUE\t/\tTRUE\t0\tsessionid\tfixture\n.tiktok.com\tTRUE\t/\tTRUE\t0\tsessionid\tother\ninstagram.com.evil.test\tTRUE\t/\tTRUE\t0\tsessionid\tbad\n"
        let filtered = SocialVideoAuthSettings.filteredCookieText(text, platform: .instagram)
        #expect(filtered.contains("#HttpOnly_.instagram.com"))
        #expect(!filtered.contains("tiktok"))
        #expect(!filtered.contains("evil"))
        let file = root.appendingPathComponent("auth.txt")
        try filtered.write(to: file, atomically: true, encoding: .utf8)
        #expect(SocialVideoAuthSettings.isValidCookieFile(file, platform: .instagram))
        #expect(!SocialVideoAuthSettings.isValidCookieFile(file, platform: .tiktok))
        let bookmark = try file.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let auth = SocialVideoAuthSettings(platform: .instagram, cookiesFileBookmark: bookmark)
        let same = try SocialVideoAuthContext(settings: auth, platform: .instagram)
        defer { same.stopAccessing() }
        #expect(same.arguments.first == "--cookies")
        #expect(try String(contentsOfFile: same.arguments[1], encoding: .utf8) == filtered)
        #expect(try SocialVideoAuthContext(settings: auth, platform: .tiktok).arguments.isEmpty)
        let old = try JSONDecoder().decode(DownloadOptions.self, from: Data(#"{"exportMP4":true}"#.utf8))
        #expect(old.socialVideoAuthSettings == nil)
        let options = DownloadOptions(socialVideoAuthSettings: auth)
        #expect(try JSONDecoder().decode(DownloadOptions.self, from: JSONEncoder().encode(options)) == options)
    }

    @Test("下载目录保留完整作品 ID，避免相同前缀误判已下载")
    func fullVideoIdentifiers() {
        #expect(FolderPlanner.outputFileBaseName(platform: .tiktok, titleName: "样例", videoID: "tiktok-6742501081818877190") == "样例_6742501081818877190")
        #expect(FolderPlanner.outputFileBaseName(platform: .instagram, titleName: "样例", videoID: "instagram-Chunk8-jurw_") == "样例_Chunk8-jurw_")
    }

    @Test("Ins/TikTok 登录及验证错误不会被标为 YouTube", arguments: [PlatformType.instagram, .tiktok])
    func failureMessages(_ platform: PlatformType) {
        for message in ["You need to log in to access this content", "Use --cookies-from-browser or --cookies for the authentication", "CAPTCHA challenge", "HTTP Error 429"] {
            let error = DownloadServiceError.processFailed(command: "", message: "[\(platform.title)] \(message)", log: "")
            #expect(error.category == .platform)
            #expect(error.userFacingMessage.contains(platform.title))
            #expect(!error.userFacingMessage.contains("YouTube"))
            #expect(!error.isRetryable)
        }
        let ffmpeg = DownloadServiceError.processFailed(command: "", message: "ffmpeg conversion failed", log: "[SocialVideoAuth] platform=\(platform.rawValue) mode=localFile\n--cookies <cookies.txt>")
        #expect(ffmpeg.category == .ffmpegPostProcess)
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SocialVideoTests-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func script(in root: URL, body: String) throws -> URL {
        let url = root.appendingPathComponent("extractor")
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }
}
