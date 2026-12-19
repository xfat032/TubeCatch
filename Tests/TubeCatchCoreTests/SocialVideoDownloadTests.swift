import Foundation
import Testing
@testable import TubeCatchCore

struct SocialVideoDownloadTests {
    @Test("仅 TikTok 短暂连接异常自动重试一次，登录、限流、官网验证和网页异常立即停止")
    func guestRetries() {
        for reason in ["ProxyError: tunnel connection failed", "Read timed out", "Connection reset by peer"] {
            let error = DownloadServiceError.processFailed(command: "", message: "[TikTok] " + reason, log: "")
            #expect(DownloadRetryPolicy.shouldRetry(error, attempt: 0, limit: 1))
            #expect(!DownloadRetryPolicy.shouldRetry(error, attempt: 1, limit: 1))
        }
        for reason in ["HTTP Error 403", "HTTP Error 429", "Login required", "CAPTCHA", "Unexpected response from webpage request"] {
            let error = DownloadServiceError.processFailed(command: "", message: "[TikTok] " + reason, log: "--socket-timeout 30")
            #expect(error.category == .platform)
            #expect(!DownloadRetryPolicy.shouldRetry(error, attempt: 0, limit: 1))
        }
    }

    @Test("视频与 MP3 共用本平台认证，命令隐藏认证路径", arguments: [PlatformType.instagram, .tiktok])
    func authenticatedCommands(_ platform: PlatformType) async throws {
        try await checkCommands(platform, useCookies: true)
    }

    @Test("TikTok 游客 MP4 和 MP3 命令不读取配置或登录文件")
    func guestCommands() async throws {
        try await checkCommands(.tiktok, useCookies: false)
    }

    private func checkCommands(_ platform: PlatformType, useCookies: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SocialDownloadTests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cookies = root.appendingPathComponent("private-login.txt")
        try "# Netscape HTTP Cookie File\n.\(platform.rawValue).com\tTRUE\t/\tTRUE\t0\tsessionid\tfixture\n".write(to: cookies, atomically: true, encoding: .utf8)
        let bookmark = try cookies.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let options = DownloadOptions(exportMP4: true, exportMP3: true,
            socialVideoAuthSettings: useCookies ? SocialVideoAuthSettings(platform: platform, cookiesFileBookmark: bookmark) : nil)
        let executable = root.appendingPathComponent("extractor")
        let body = #"""
        #!/bin/sh
        extract=0
        while [ "$#" -gt 0 ]; do
          case "$1" in
            -o) shift; output="$1" ;;
            --paths) shift; case "$1" in home:*) folder="${1#home:}" ;; esac ;;
            -x) extract=1 ;;
          esac
          shift
        done
        if [ "$extract" = 1 ]; then ext=mp3; else ext=mp4; fi
        filename=$(printf '%s' "$output" | sed "s/%(ext)s/$ext/g")
        printf 'test fixture media bytes' > "$folder/$filename"
        """#
        try body.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let task = DownloadTaskItem(platform: platform, videoID: "\(platform.rawValue)-abc", title: "样例",
            sourceURL: URL(string: platform == .instagram ? "https://www.instagram.com/reel/abc/" : "https://www.tiktok.com/@a/video/123/")!,
            keyword: "Links", outputFolder: root.appendingPathComponent("output"), baseFileName: "sample", options: options)
        let tools = ToolStatus(ytdlp: ToolAvailability(name: "yt-dlp", path: executable.path),
                               ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo"))
        let result = try await YTDLPDownloadService().download(task: task, toolStatus: tools)
        #expect(FileManager.default.fileExists(atPath: task.outputFolder.appendingPathComponent("sample.mp4").path))
        #expect(FileManager.default.fileExists(atPath: task.outputFolder.appendingPathComponent("sample.mp3").path))
        if useCookies {
            #expect(result.commandLog.components(separatedBy: "--cookies <cookies.txt>").count
                + result.commandLog.components(separatedBy: "--cookies '<cookies.txt>'").count >= 4)
        } else {
            #expect(!result.commandLog.contains("--cookies"))
            #expect(result.commandLog.contains("mode=anonymous"))
            #expect(result.commandLog.components(separatedBy: "--ignore-config").count >= 3)
        }
        #expect(!result.commandLog.contains("private-login.txt"))
        #expect(!result.commandLog.contains("--cookies-from-browser"))
        #expect(result.commandLog.contains("--ignore-config"))
        #expect(!result.commandLog.contains("--write-subs"))
    }
}
