import Foundation
import Testing
@testable import TubeCatchCore

@Suite("YTDLPDownloadService")
struct YTDLPDownloadServiceTests {
    @Test("视频下载命令只生成 MP4 且不包含文本轨参数")
    func videoDownloadDoesNotRequestTextTracks() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideo)

        let task = DownloadTaskItem(
            platform: .youtube,
            title: "国蛋飞行少女",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=abc123")),
            keyword: "国蛋",
            outputFolder: folder,
            baseFileName: "国蛋飞行少女",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(result.commandLog.contains("使用 FFmpeg：/bin/echo"))
        #expect(result.commandLog.contains("--ffmpeg-location /bin"))
        #expect(result.commandLog.contains("--retries 3"))
        #expect(result.commandLog.contains("--fragment-retries 3"))
        #expect(result.commandLog.contains("--file-access-retries 3"))
        #expect(result.commandLog.contains("--retry-sleep fragment:1:5"))
        #expect(result.commandLog.contains("-N 4"))
        #expect(result.commandLog.contains("--continue"))
        #expect(result.commandLog.contains("--paths home:\(folder.path)"))
        #expect(result.commandLog.contains("--paths temp:"))
        #expect(result.commandLog.contains("--part"))
        #expect(result.commandLog.contains("--socket-timeout 30"))
        #expect(result.commandLog.contains("--force-ipv4"))
        if let runtime = YTDLPJavaScriptRuntime.runtimeArgument() {
            #expect(result.commandLog.contains("--js-runtimes \(runtime)"))
        }
        #expect(result.commandLog.contains("--write-thumbnail"))
        #expect(result.commandLog.contains("--progress"))
        #expect(result.commandLog.contains("--progress-template"))
        #expect(result.commandLog.contains("-f 'bv*[height<=720][vcodec^=avc1][ext=mp4]+ba[acodec^=mp4a][ext=m4a]/b[height<=720][vcodec^=avc1][ext=mp4]/b[height<=720][ext=mp4]/b'"))
        #expect(result.commandLog.contains("--merge-output-format mp4"))
        #expect(result.commandLog.contains("--remux-video mp4"))
        #expect(result.commandLog.contains("--postprocessor-args 'ffmpeg:-movflags +faststart'"))
        #expect(result.commandLog.contains("-o '国蛋飞行少女.%(ext)s'"))
        #expect(!result.commandLog.contains("-o '\(folder.path)"))
        #expect(result.commandLog.contains("[Path] outputHome=\"\(folder.path)\""))
        #expect(result.commandLog.contains("[Path] outputTemplate=\"国蛋飞行少女.%(ext)s\""))
        #expect(result.commandLog.contains("[Path] usingAbsoluteOutputTemplate=false"))
        #expect(!result.commandLog.contains("--write-subs"))
        #expect(!result.commandLog.contains("--write-auto-subs"))
        #expect(!result.commandLog.contains("--sub-langs"))
        #expect(!result.commandLog.contains("--sub-format"))
        #expect(!result.commandLog.contains("--convert-subs"))
        #expect(!result.commandLog.contains("--keep-video"))
        #expect(!result.commandLog.contains("--no-clean-info-json"))
        #expect(result.commandLog.contains("https://www.youtube.com/watch?v=abc123"))
        #expect(result.commandLog.contains("[Cleanup] finalMP4Exists=true"))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("国蛋飞行少女.mp4").path))
    }

    @Test("启用字幕时使用独立 skip-download 命令并跳过 YouTube 翻译字幕")
    func subtitleDownloadUsesSeparateSkipDownloadCommand() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithSubtitle)

        let task = DownloadTaskItem(
            platform: .youtube,
            title: "字幕样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=sub123")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "字幕样例",
            options: DownloadOptions(
                exportMP4: true,
                exportMP3: false,
                quality: .p720,
                subtitleSettings: SubtitleSettings(isEnabled: true)
            )
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("字幕样例.mp4").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("字幕样例.en.srt").path))
        #expect(result.subtitleStatus == .downloaded(count: 1))
        #expect(result.subtitleFiles.map(\.lastPathComponent) == ["字幕样例.en.srt"])
        #expect(result.commandLog.contains("[Subtitle] commandUsesSkipDownload=true"))
        #expect(result.commandLog.contains("[Subtitle] allowTranslatedSubtitles=false"))
        #expect(result.commandLog.contains("[Subtitle] subLanguages=\"zh-Hans,zh-Hant,zh,en,en-US,en-GB,-live_chat\""))
        #expect(result.commandLog.contains("[Subtitle] youtubeSkipTranslatedSubtitles=true"))
        #expect(result.commandLog.contains("--skip-download --write-subs --write-auto-subs"))
        #expect(result.commandLog.contains("--sub-langs zh-Hans,zh-Hant,zh,en,en-US,en-GB,-live_chat"))
        #expect(result.commandLog.contains("--sub-format srt/vtt/best"))
        #expect(result.commandLog.contains("--convert-subs srt"))
        #expect(result.commandLog.contains("--sleep-requests 2"))
        #expect(result.commandLog.contains("--sleep-subtitles 60"))
        if let runtime = YTDLPJavaScriptRuntime.runtimeArgument() {
            #expect(result.commandLog.contains("--js-runtimes \(runtime)"))
        }
        #expect(result.commandLog.contains("--extractor-args youtube:skip=translated_subs"))
        #expect(result.commandLog.contains("[Subtitle] filesCount=1"))
    }

    @Test("字幕 429 时视频完成并返回可补齐警告")
    func subtitleRateLimitCompletesVideoWithWarning() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .failSubtitleRateLimit)

        let task = DownloadTaskItem(
            platform: .youtube,
            title: "字幕限流样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=sub429")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "字幕限流样例",
            options: DownloadOptions(
                exportMP4: true,
                exportMP3: false,
                quality: .p720,
                subtitleSettings: SubtitleSettings(isEnabled: true, allowTranslatedSubtitles: true)
            )
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("字幕限流样例.mp4").path))
        #expect(result.cleanupWarning == "视频已完成，字幕未能下载。")
        #expect(result.subtitleStatus == .failed(reason: "YouTube 自动翻译字幕被限流"))
        #expect(result.subtitleFailureReason == "YouTube 自动翻译字幕被限流")
        #expect(result.subtitleRetryAfter != nil)
        #expect(result.commandLog.contains("[Subtitle] classification=subtitleTranslatedTrackRateLimited"))
        #expect(result.commandLog.contains("[Subtitle] containsTlang=true"))
        #expect(result.commandLog.contains("Detected YouTube translated subtitle request; this is likely the 429 source."))
        #expect(!result.commandLog.contains("--extractor-args youtube:skip=translated_subs"))
    }

    @Test("匿名 Bot Check 归类为 YouTube 人机验证且不可自动重试")
    func anonymousBotCheckUsesDedicatedCategory() async throws {
        let error = DownloadServiceError.processFailed(
            command: "yt-dlp https://www.youtube.com/watch?v=botcheck",
            message: "ERROR: [youtube] abc: Sign in to confirm you're not a bot. Use --cookies-from-browser or --cookies for the authentication.",
            log: "ERROR: [youtube] abc: Sign in to confirm you're not a bot. Use --cookies-from-browser or --cookies for the authentication."
        )

        #expect(error.category == .youtubeBotCheckRequired)
        #expect(!error.isRetryable)
        #expect(error.userFacingMessage == "该视频需要登录后下载，请登录 YouTube 后重试。")
    }

    @Test("手动 cookies 后仍 Bot Check 归类为 Cookie 状态失效")
    func manualCookiesBotCheckUsesInvalidAuthCategory() throws {
        let error = DownloadServiceError.processFailed(
            command: "yt-dlp --cookies '<cookies.txt>' https://www.youtube.com/watch?v=botcheck",
            message: "ERROR: [youtube] abc: Sign in to confirm you're not a bot.",
            log: "[YouTubeAuth] mode=manualCookiesFile\nERROR: [youtube] abc: Sign in to confirm you're not a bot."
        )

        #expect(error.category == .youtubeAuthStateInvalid)
        #expect(!error.isRetryable)
        #expect(error.userFacingMessage == "YouTube 登录状态已失效，请更新登录后重试。")
    }

    @Test("手动 cookies.txt 只给 YouTube 命令添加并在日志中脱敏")
    func manualCookiesAreAppliedToYouTubeAndRedacted() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideo)
        let cookiesFile = try Self.makeValidCookiesFile(in: folder)
        let authSettings = YouTubeAuthSettings(
            youtubeAuthMode: .manualCookiesFile,
            youtubeCookiesFileBookmarkData: try Self.makeBookmarkData(for: cookiesFile),
            youtubeCookiesFileDisplayName: "cookies.txt",
            youtubeUserAgent: "TubeCatchTestUA"
        )

        let task = DownloadTaskItem(
            platform: .youtube,
            title: "Cookie 样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=cookie")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "Cookie 样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720, youtubeAuthSettings: authSettings)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(result.commandLog.contains("[YouTubeAuth] mode=manualCookiesFile"))
        #expect(result.commandLog.contains("[YouTubeAuth] cookiesFileSelected=true"))
        #expect(result.commandLog.contains("[YouTubeAuth] cookiesFileReadable=true"))
        #expect(result.commandLog.contains("[YouTubeAuth] cookiesFileFormatValid=true"))
        #expect(result.commandLog.contains("[YouTubeAuth] userAgentSupplied=true"))
        #expect(result.commandLog.contains("--cookies '<cookies.txt>'"))
        #expect(result.commandLog.contains("--user-agent TubeCatchTestUA"))
        #expect(!result.commandLog.contains(cookiesFile.path))
    }

    @Test("Bilibili 命令不会添加 YouTube cookies")
    func bilibiliDoesNotReceiveYouTubeCookies() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideo)
        let cookiesFile = try Self.makeValidCookiesFile(in: folder)
        let authSettings = YouTubeAuthSettings(
            youtubeAuthMode: .manualCookiesFile,
            youtubeCookiesFileBookmarkData: try Self.makeBookmarkData(for: cookiesFile),
            youtubeCookiesFileDisplayName: "cookies.txt"
        )

        let task = DownloadTaskItem(
            platform: .bilibili,
            title: "B站 Cookie 隔离样例",
            sourceURL: try #require(URL(string: "https://www.bilibili.com/video/BVCOOKIE")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "B站 Cookie 隔离样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720, youtubeAuthSettings: authSettings)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(!result.commandLog.contains("--cookies"))
        #expect(!result.commandLog.contains(cookiesFile.path))
    }

    @Test("Douyin 登录要求使用独立错误分类")
    func douyinCookieRequiredUsesDedicatedCategory() throws {
        let error = DownloadServiceError.processFailed(
            command: "yt-dlp https://v.douyin.com/abc123/",
            message: "ERROR: [douyin] cookies required",
            log: "ERROR: [douyin] cookies required"
        )

        #expect(error.category == .douyinCookieRequired)
        #expect(!error.isRetryable)
        #expect(error.userFacingMessage == "该视频需要登录后下载。")
    }

    @Test("Douyin 浏览器读取失败使用独立错误分类")
    func douyinBrowserCookieReadFailureUsesDedicatedCategory() throws {
        let error = DownloadServiceError.processFailed(
            command: "yt-dlp --cookies-from-browser chrome https://www.douyin.com/video/123",
            message: "ERROR: failed to decrypt cookies from browser chrome cookie database",
            log: "[DouyinAuth] mode=browserCookies\n[DouyinAuth] source=browserImport\nERROR: failed to decrypt cookies from browser chrome cookie database"
        )

        #expect(error.category == .douyinBrowserCookiesReadFailed)
        #expect(!error.isRetryable)
        #expect(error.userFacingMessage == "无法读取浏览器登录状态，请确认已登录后重试。")
    }

    @Test("Douyin 浏览器状态被拒绝使用独立错误分类")
    func douyinBrowserCookieRejectedUsesDedicatedCategory() throws {
        let error = DownloadServiceError.processFailed(
            command: "yt-dlp --cookies '<douyin-cookies.txt>' https://www.douyin.com/video/123",
            message: "ERROR: [douyin] Fresh cookies are needed",
            log: "[DouyinAuth] mode=browserCookies\n[DouyinAuth] source=localFile\nERROR: [douyin] Fresh cookies are needed"
        )

        #expect(error.category == .douyinCookiesRejected)
        #expect(!error.isRetryable)
        #expect(error.userFacingMessage == "登录状态已失效，请更新登录后重试。")
    }

    @Test("Douyin 429 使用平台限制分类")
    func douyinRateLimitUsesPlatformRestrictedCategory() throws {
        let error = DownloadServiceError.processFailed(
            command: "yt-dlp https://www.douyin.com/video/123",
            message: "ERROR: [douyin] HTTP Error 429: Too Many Requests",
            log: "ERROR: [douyin] HTTP Error 429: Too Many Requests"
        )

        #expect(error.category == .douyinPlatformRestricted)
        #expect(!error.isRetryable)
        #expect(error.userFacingMessage == "抖音暂时限制了当前请求，请稍后再试。")
    }

    @Test("Douyin 下载命令会注入独立本机认证文件")
    func douyinDownloadUsesLocalCookiesFile() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideo)
        let cookiesFile = try Self.makeValidDouyinCookiesFile(in: folder)

        let task = DownloadTaskItem(
            platform: .douyin,
            videoID: "douyin-cookie-download",
            title: "抖音浏览器状态样例",
            sourceURL: try #require(URL(string: "https://www.douyin.com/video/123456789")),
            keyword: "链接下载",
            outputFolder: folder,
            baseFileName: "抖音浏览器状态样例 [123456789]",
            options: DownloadOptions(
                exportMP4: true,
                exportMP3: false,
                quality: .p720,
                douyinAuthSettings: DouyinAuthSettings(
                    douyinAuthMode: .browserCookies,
                    douyinBrowserCookieSource: .chrome,
                    douyinCookiesFileBookmarkData: try Self.makeBookmarkData(for: cookiesFile),
                    douyinCookiesFileDisplayName: "douyin-cookies.txt"
                )
            )
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        var unauthenticatedTask = task
        unauthenticatedTask.options.douyinAuthSettings = DouyinAuthSettings()
        do {
            _ = try await YTDLPDownloadService().download(task: unauthenticatedTask, toolStatus: toolStatus)
            Issue.record("未提供本机 Cookie 时不应启动抖音下载进程")
        } catch let error as DownloadServiceError {
            #expect(error.category == .douyinCookieRequired)
        }

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(result.commandLog.contains("[DouyinAuth] mode=browserCookies"))
        #expect(result.commandLog.contains("[DouyinAuth] source=localFile"))
        #expect(result.commandLog.contains("[DouyinAuth] browser=chrome"))
        #expect(result.commandLog.contains("[DouyinAuth] cookiesFileSelected=true"))
        #expect(result.commandLog.contains("[DouyinAuth] cookiesFileReadable=true"))
        #expect(result.commandLog.contains("[DouyinAuth] cookiesFileFormatValid=true"))
        #expect(result.commandLog.contains("--cookies '<cookies.txt>'"))
        #expect(!result.commandLog.contains("--cookies-from-browser"))
        #expect(!result.commandLog.contains(cookiesFile.path))
    }

    @Test("Bilibili 即使历史带字幕设置也不会执行字幕下载")
    func bilibiliSubtitleSettingsAreIgnored() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithSubtitle)

        let task = DownloadTaskItem(
            platform: .bilibili,
            title: "B站旧字幕设置样例",
            sourceURL: try #require(URL(string: "https://www.bilibili.com/video/BVSUBTITLE")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "B站旧字幕设置样例",
            options: DownloadOptions(
                exportMP4: true,
                exportMP3: false,
                quality: .p720,
                subtitleSettings: SubtitleSettings(isEnabled: true)
            )
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("B站旧字幕设置样例.mp4").path))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("B站旧字幕设置样例.en.srt").path))
        #expect(result.subtitleStatus == .notRequested)
        #expect(result.commandLog.contains("[Subtitle] status=notRequested platform=bilibili reason=non-youtube"))
        #expect(!result.commandLog.contains("--skip-download --write-subs --write-auto-subs"))
        #expect(!result.commandLog.contains("--extractor-args youtube:skip=translated_subs"))
        #expect(!result.commandLog.contains("--cookies"))
    }

    @Test("字幕阶段 Bot Check 时 MP4 完成并保留字幕警告")
    func subtitleBotCheckCompletesVideoWithWarning() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .failSubtitleBotCheck)

        let task = DownloadTaskItem(
            platform: .youtube,
            title: "字幕 Bot Check 样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=subbot")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "字幕 Bot Check 样例",
            options: DownloadOptions(
                exportMP4: true,
                exportMP3: false,
                quality: .p720,
                subtitleSettings: SubtitleSettings(isEnabled: true)
            )
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("字幕 Bot Check 样例.mp4").path))
        #expect(result.cleanupWarning == "视频已完成，字幕未能下载。")
        #expect(result.subtitleStatus == .failed(reason: "YouTube 要求确认不是机器人"))
        #expect(result.subtitleRetryAfter != nil)
        #expect(result.commandLog.contains("[Subtitle] classification=youtubeBotCheckRequired"))
        #expect(result.commandLog.contains("[YouTubeAuth] phase=subtitleDownload"))
    }

    @Test("Bot Check 发生在视频阶段时下载失败且记录阶段")
    func videoBotCheckFailsBeforeFinalFile() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .failBotCheck)

        let task = DownloadTaskItem(
            platform: .youtube,
            title: "Bot Check 样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=botcheck")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "Bot Check 样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        do {
            _ = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)
            Issue.record("Bot Check 应当失败")
        } catch let error as DownloadServiceError {
            #expect(error.category == .youtubeBotCheckRequired)
            #expect(error.commandLog?.contains("[YouTubeAuth] botCheckDetected=true") == true)
            #expect(error.commandLog?.contains("[YouTubeAuth] phase=videoDownload") == true)
            #expect(error.commandLog?.contains("[YouTubeAuth] retryAfter=") == true)
            #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Bot Check 样例.mp4").path))
        }
    }

    @Test("下载命令显式使用内置 FFmpeg 目录")
    func downloadCommandUsesBundledFFmpegLocation() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideo)
        let binariesFolder = folder.appendingPathComponent("Binaries", isDirectory: true)
        try FileManager.default.createDirectory(at: binariesFolder, withIntermediateDirectories: true)
        let fakeFFmpeg = binariesFolder.appendingPathComponent("ffmpeg")
        try "#!/bin/sh\nexit 0\n".write(to: fakeFFmpeg, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeFFmpeg.path)

        let task = DownloadTaskItem(
            platform: .bilibili,
            title: "内置 FFmpeg 样例",
            sourceURL: try #require(URL(string: "https://www.bilibili.com/video/BV123")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "内置 FFmpeg 样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p1080)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: fakeFFmpeg.path, source: .bundled)
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(result.commandLog.contains("使用内置 FFmpeg：\(fakeFFmpeg.path)"))
        #expect(result.commandLog.contains("--ffmpeg-location \(binariesFolder.path)"))
        #expect(result.commandLog.contains("--paths home:\(folder.path)"))
        #expect(result.commandLog.contains("-f 'bv*[height<=1080][vcodec^=avc1][ext=mp4]+ba[acodec^=mp4a][ext=m4a]/b[height<=1080][vcodec^=avc1][ext=mp4]/b[height<=1080][ext=mp4]/b'"))
        #expect(result.commandLog.contains("--merge-output-format mp4"))
        #expect(result.commandLog.contains("--remux-video mp4"))
        #expect(result.commandLog.contains("--postprocessor-args 'ffmpeg:-movflags +faststart'"))
        #expect(result.commandLog.contains("https://www.bilibili.com/video/BV123"))
    }

    @Test("progress-template JSON 可解析速度 ETA 和大小")
    func progressTemplateJSONParser() throws {
        let line = #"{"type":"download","status":"downloading","percent":" 12.5%","downloaded":"1024","total":"2048","total_estimate":"NA","speed":"1536.0","eta":"7","filename":"video.mp4"}"#

        let update = try #require(YTDLPProgressParser.parseLine(line))

        #expect(update.progress == 0.125)
        #expect(update.status == "downloading")
        #expect(update.downloadedBytes == 1024)
        #expect(update.totalBytes == 2048)
        #expect(update.speedBytesPerSecond == 1536.0)
        #expect(update.etaSeconds == 7)
        #expect(update.speedText == "1.5 KB/s")
        #expect(update.etaText == "00:07")
        #expect(update.sizeText == "1.0 KB / 2.0 KB")
        #expect(YTDLPProgressParser.parseLine("[download] 12.5% of 1MiB") == nil)
    }

    @Test("progress-template total 缺失时使用估算大小")
    func progressTemplateUsesEstimatedTotal() throws {
        let line = #"{"type":"download","status":"downloading","percent":" 25.0%","downloaded":"1024","total":"NA","total_estimate":"4096","speed":"2048","eta":"3","filename":"video.mp4"}"#

        let update = try #require(YTDLPProgressParser.parseLine(line))

        #expect(update.progress == 0.25)
        #expect(update.totalBytes == 4096)
        #expect(update.sizeText == "1.0 KB / 4.0 KB")
    }

    @Test("FFmpeg metadata fallback 可解析 MP4 编码")
    func ffmpegMetadataFallbackParser() throws {
        let output = """
        Input #0, mov,mp4,m4a,3gp,3g2,mj2, from '/tmp/sample.mp4':
          Duration: 01:02:03.45, start: 0.000000, bitrate: 3200 kb/s
          Stream #0:0: Video: h264 (High) (avc1 / 0x31637661), yuv420p, 1920x1080
          Stream #0:1: Audio: aac (LC) (mp4a / 0x6134706D), 48000 Hz, stereo
        """

        let metadata = try #require(MP4CompatibilityProbe.parseFFmpegMetadata(output))

        #expect(metadata.containerFormat == "mov,mp4,m4a,3gp,3g2,mj2")
        #expect(metadata.videoCodec == "h264")
        #expect(metadata.audioCodec == "aac")
        #expect(metadata.duration == 3723.45)
    }

    @Test("下载进度通过流式 stdout 回调")
    func streamingProgressCallbackReceivesUpdates() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideoProgress)
        let recorder = ProgressRecorder()

        let task = DownloadTaskItem(
            platform: .youtube,
            title: "进度样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=progress")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "进度样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus) { update in
            await recorder.append(update)
        }
        let updates = await recorder.all()

        #expect(updates.count >= 2)
        #expect(updates.contains { ($0.progress ?? 0) > 0 })
        #expect(updates.contains { $0.speedText == "2.0 KB/s" })
        #expect(updates.contains { $0.etaText == "00:09" })
        #expect(updates.contains { $0.sizeText == "100 B / 1000 B" })
        #expect(result.commandLog.contains("[Progress]"))
    }

    @Test("stdout stderr 活动会单独回调给准备阶段监控")
    func processOutputCallbackReceivesNonProgressLines() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideo)
        let recorder = OutputRecorder()

        let task = DownloadTaskItem(
            platform: .youtube,
            title: "输出活动样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=activity")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "输出活动样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        _ = try await YTDLPDownloadService().download(
            task: task,
            toolStatus: toolStatus,
            onProgress: nil,
            onProcessOutput: {
                await recorder.increment()
            }
        )

        #expect(await recorder.count() > 0)
    }

    @Test("下载任务记录可编码保存并恢复 UI 状态字段")
    func downloadTaskItemCodableKeepsUIStateFields() throws {
        var task = DownloadTaskItem(
            platform: .youtube,
            title: "持久化样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=persist")),
            keyword: "测试",
            outputFolder: URL(fileURLWithPath: "/tmp/TubeCatch/Persist"),
            baseFileName: "持久化样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )
        task.status = .preparing
        task.statusMessage = "正在获取视频信息..."
        task.processWarningMessage = "仍在获取下载信息，可能受网络或平台限制影响。"
        task.lastProcessOutputAt = Date()

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(task)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(DownloadTaskItem.self, from: data)

        #expect(decoded.status == .preparing)
        #expect(decoded.statusMessage == "正在获取视频信息...")
        #expect(decoded.processWarningMessage == "仍在获取下载信息，可能受网络或平台限制影响。")
        #expect(decoded.lastProcessOutputAt != nil)
    }

    @Test("可选 MP3 导出")
    func optionalMP3Export() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideo)

        let task = DownloadTaskItem(
            platform: .youtube,
            title: "MP3 样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=mp3")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "MP3 样例",
            options: DownloadOptions(exportMP4: true, exportMP3: true, quality: .p720)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(result.commandLog.contains("-x --audio-format mp3 --audio-quality 0"))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("MP3 样例.mp4").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("MP3 样例.mp3").path))
    }

    @Test("yt-dlp 执行失败时保留命令日志")
    func failedProcessKeepsCommandLog() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let task = DownloadTaskItem(
            title: "失败样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=fail123")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "失败样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: "/usr/bin/false"),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        do {
            _ = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)
            Issue.record("下载应当失败")
        } catch let error as DownloadServiceError {
            #expect(error.commandLog?.contains("/usr/bin/false") == true)
            #expect(error.commandLog?.contains("https://www.youtube.com/watch?v=fail123") == true)
            #expect(error.category == .unknown)
            #expect(error.userFacingMessage == "下载失败，请稍后重试。")
        }
    }

    @Test("FFmpeg 缺失时视频下载 fallback 到 720p 单文件格式")
    func missingFFmpegFallsBackToSingleFileVideo() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideo)

        let task = DownloadTaskItem(
            title: "无 FFmpeg 样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=nofmpeg")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "无 FFmpeg 样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p1080)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: nil)
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(result.commandLog.contains("未检测到 FFmpeg"))
        #expect(result.commandLog.contains("-f 'b[height<=720][vcodec^=avc1][ext=mp4]/b[height<=720][ext=mp4]/best[height<=720]'"))
        #expect(!result.commandLog.contains("--merge-output-format mp4"))
        #expect(!result.commandLog.contains("--remux-video mp4"))
        #expect(!result.commandLog.contains("--postprocessor-args"))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("无 FFmpeg 样例.mp4").path))
    }

    @Test("完成后记录 Apple 兼容 MP4 编码信息")
    func compatibleMP4ProbeLogsCodecMetadata() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideo)
        let fakeTools = try Self.makeFakeFFmpegTools(
            in: folder,
            ffprobeJSON: """
            {"streams":[{"codec_type":"video","codec_name":"h264","codec_tag_string":"avc1"},{"codec_type":"audio","codec_name":"aac","codec_tag_string":"mp4a"}],"format":{"format_name":"mov,mp4,m4a,3gp,3g2,mj2","duration":"65.5"}}
            """
        )

        let task = DownloadTaskItem(
            title: "兼容样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=compatible")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "兼容样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p1080)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: fakeTools.ffmpeg.path)
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(result.cleanupWarning == nil)
        #expect(result.commandLog.contains("[Compatibility] probeTool=ffprobe"))
        #expect(result.commandLog.contains("[Compatibility] containerFormat=mov,mp4,m4a,3gp,3g2,mj2"))
        #expect(result.commandLog.contains("[Compatibility] videoCodec=h264"))
        #expect(result.commandLog.contains("[Compatibility] audioCodec=aac"))
        #expect(result.commandLog.contains("[Compatibility] appleCompatible=true"))
    }

    @Test("完成后发现 VP9/Opus MP4 会返回兼容性警告")
    func incompatibleMP4ProbeReturnsWarning() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideo)
        let fakeTools = try Self.makeFakeFFmpegTools(
            in: folder,
            ffprobeJSON: """
            {"streams":[{"codec_type":"video","codec_name":"vp9"},{"codec_type":"audio","codec_name":"opus"}],"format":{"format_name":"webm","duration":"4200.0"}}
            """
        )

        let task = DownloadTaskItem(
            title: "不兼容样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=incompatible")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "不兼容样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p1080)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: fakeTools.ffmpeg.path)
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(result.cleanupWarning == "文件已下载，但编码可能不兼容 macOS 自带播放器。建议使用兼容模式重新下载。")
        #expect(result.commandLog.contains("[Compatibility] probeTool=ffprobe"))
        #expect(result.commandLog.contains("[Compatibility] videoCodec=vp9"))
        #expect(result.commandLog.contains("[Compatibility] audioCodec=opus"))
        #expect(result.commandLog.contains("[Compatibility] appleCompatible=false"))
        #expect(result.commandLog.contains("[Compatibility] warning=container=webm,videoCodec=vp9,audioCodec=opus"))
    }

    @Test("yt-dlp 失败但最终 MP4 存在时视为完成")
    func existingFinalMP4MakesVideoComplete() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .failAfterVideo)

        let task = DownloadTaskItem(
            title: "续传样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=resume123")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "续传样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p1080)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("续传样例.mp4").path))
        #expect(result.commandLog.contains("ERROR: Got error: 100 bytes read, 200 more expected. Giving up after 10 retries"))
        #expect(result.commandLog.contains("检测到最终 MP4 已生成"))
    }

    @Test("最终 MP4 存在时自动删除孤儿 part 文件")
    func cleanupDeletesOrphanPartWhenFinalMP4Exists() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .successWithVideoAndOrphanPart)

        let task = DownloadTaskItem(
            title: "孤儿临时文件样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=orphan")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "孤儿临时文件样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let result = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)

        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("孤儿临时文件样例.mp4").path))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("孤儿临时文件样例.mp4.part").path))
        #expect(result.cleanupWarning == nil)
        #expect(result.commandLog.contains("[Cleanup] orphanPartFile="))
        #expect(result.commandLog.contains("[Cleanup] deletePartResult=deleted"))
    }

    @Test("最终 MP4 不存在时保留 part 并报告未完成")
    func incompleteDownloadKeepsPartFile() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .failWithPartOnly)

        let task = DownloadTaskItem(
            title: "未完成样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=incomplete")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "未完成样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        do {
            _ = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)
            Issue.record("下载应当标记为未完成")
        } catch let error as DownloadServiceError {
            #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("未完成样例.mp4.part").path))
            #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("未完成样例.mp4").path))
            #expect(error.userFacingMessage == "下载未完成，请重试。")
            #expect(error.commandLog?.contains("未完成样例.mp4.part") == true)
            #expect(error.commandLog?.contains("[Cleanup] keepPartReason=final-mp4-missing-or-empty") == true)
        }
    }

    @Test("视频分流临时文件丢失时不归类为 FFmpeg 后处理失败")
    func missingVideoFragmentUsesSpecificErrorMessage() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeFakeYTDLP(in: folder, mode: .failMissingVideoFragment)

        let task = DownloadTaskItem(
            title: "分流缺失样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=missing-fragment")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "分流缺失样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p1080)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        do {
            _ = try await YTDLPDownloadService().download(task: task, toolStatus: toolStatus)
            Issue.record("视频分流缺失时下载应当失败")
        } catch let error as DownloadServiceError {
            #expect(error.category == .unknown)
            #expect(error.userFacingMessage == "下载未完成，请重试。")
            #expect(error.commandLog?.contains("[FailureRootCause] rename_failed") == true)
            #expect(error.commandLog?.contains("[Fragment] videoFileExpected=") == true)
            #expect(error.commandLog?.contains("分流缺失样例.f299.mp4") == true)
            #expect(error.commandLog?.contains("[Fragment] audioFileExpected=") == true)
            #expect(error.commandLog?.contains("分流缺失样例.f140.m4a") == true)
            #expect(error.commandLog?.contains("[Fragment] missingIntermediateFiles=") == true)
        }
    }

    @Test("网络中断错误显示短文案")
    func interruptedConnectionUsesShortMessage() async throws {
        let error = DownloadServiceError.processFailed(
            command: "yt-dlp https://example.com",
            message: "ERROR: Got error: 100 bytes read, 200 more expected. Giving up after 10 retries",
            log: "ERROR: Got error: 100 bytes read, 200 more expected. Giving up after 10 retries"
        )

        #expect(error.isRetryable)
        #expect(error.category == .network)
        #expect(error.userFacingMessage == "网络错误：连接中断，已尝试续传后仍失败。")
        #expect(error.commandLog?.contains("yt-dlp https://example.com") == true)
    }

    @Test("代理失败和 429 同时出现时优先显示网络代理问题")
    func proxyFailureWithRateLimitUsesProxyMessage() throws {
        let log = """
        WARNING: [youtube] ('Unable to connect to proxy', OSError('Tunnel connection failed: 503 Service Unavailable')). Retrying (1/3)...
        WARNING: [youtube] Unable to download webpage: HTTP Error 429: Too Many Requests
        """
        let error = DownloadServiceError.processFailed(
            command: "yt-dlp https://www.youtube.com/watch?v=proxy429",
            message: "yt-dlp 执行失败",
            log: log
        )

        #expect(error.category == .network)
        #expect(error.isRetryable)
        #expect(error.userFacingMessage == "网络连接不稳定，请稍后重试。")
    }

    @Test("单纯 429 显示平台限流提示")
    func rateLimitUsesPlatformMessage() throws {
        let error = DownloadServiceError.processFailed(
            command: "yt-dlp https://www.youtube.com/watch?v=rateLimited",
            message: "ERROR: Unable to download webpage: HTTP Error 429: Too Many Requests",
            log: "ERROR: Unable to download webpage: HTTP Error 429: Too Many Requests"
        )

        #expect(error.category == .platform)
        #expect(!error.isRetryable)
        #expect(error.userFacingMessage == "平台限制：平台返回 429 限流，短时间内不要连续重试，请稍后或更换网络。")
    }

    @Test("用户取消会终止正在运行的进程并返回取消分类")
    func cancellationTerminatesRunningProcess() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeYTDLP = try Self.makeSleepingYTDLP(in: folder)
        let service = YTDLPDownloadService()
        let task = DownloadTaskItem(
            title: "取消样例",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=cancel123")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "取消样例",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )
        let toolStatus = ToolStatus(
            ytdlp: ToolAvailability(name: "yt-dlp", path: fakeYTDLP.path),
            ffmpeg: ToolAvailability(name: "ffmpeg", path: "/bin/echo")
        )

        let worker = Task {
            try await service.download(task: task, toolStatus: toolStatus)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        service.cancel(taskID: task.id)

        do {
            _ = try await worker.value
            Issue.record("下载应当被取消")
        } catch let error as DownloadServiceError {
            #expect(error.category == .cancelled)
            #expect(error.userFacingMessage == "用户取消：下载已取消。")
        }
    }

    private enum FakeYTDLPMode {
        case successWithVideo
        case successWithVideoProgress
        case successWithVideoAndOrphanPart
        case successWithSubtitle
        case failAfterVideo
        case failWithPartOnly
        case failMissingVideoFragment
        case failSubtitleRateLimit
        case failBotCheck
        case failSubtitleBotCheck
    }

    private static func makeFakeYTDLP(in folder: URL, mode: FakeYTDLPMode) throws -> URL {
        let scriptURL = folder.appendingPathComponent("fake-yt-dlp.sh")
        let shouldFail = mode == .failAfterVideo ? "1" : "0"
        let shouldWriteOrphanPart = mode == .successWithVideoAndOrphanPart ? "1" : "0"
        let shouldWritePartOnly = mode == .failWithPartOnly ? "1" : "0"
        let shouldWriteSubtitle = mode == .successWithSubtitle ? "1" : "0"
        let shouldFailSubtitleRateLimit = mode == .failSubtitleRateLimit ? "1" : "0"
        let shouldFailBotCheck = mode == .failBotCheck ? "1" : "0"
        let shouldFailSubtitleBotCheck = mode == .failSubtitleBotCheck ? "1" : "0"
        let script = """
        #!/bin/sh
        printf '%s\\n' "$@"
        out=""
        home=""
        temp=""
        extract="0"
        skipDownload="0"
        previous=""
        for arg in "$@"; do
          if [ "$previous" = "-o" ]; then
            out="$arg"
          fi
          if [ "$previous" = "--paths" ]; then
            case "$arg" in
              home:*) home="${arg#home:}" ;;
              temp:*) temp="${arg#temp:}" ;;
            esac
          fi
          if [ "$arg" = "-x" ]; then
            extract="1"
          fi
          if [ "$arg" = "--skip-download" ]; then
            skipDownload="1"
          fi
          previous="$arg"
        done
        if [ "\(shouldFailBotCheck)" = "1" ]; then
          echo "ERROR: [youtube] botcheck: Sign in to confirm you're not a bot. Use --cookies-from-browser or --cookies for the authentication." >&2
          exit 1
        fi
        if [ -n "$out" ]; then
          if [ "$skipDownload" = "1" ]; then
            if [ "\(shouldFailSubtitleRateLimit)" = "1" ]; then
              echo "ERROR: Unable to download video subtitles for https://example.com/api/timedtext?v=sub429&tlang=zh-Hans: HTTP Error 429: Too Many Requests" >&2
              exit 1
            fi
            if [ "\(shouldFailSubtitleBotCheck)" = "1" ]; then
              echo "ERROR: [youtube] subbot: Sign in to confirm you're not a bot. Use --cookies-from-browser or --cookies for the authentication." >&2
              exit 1
            fi
            if [ "\(shouldWriteSubtitle)" = "1" ]; then
              subtitle="$(printf '%s' "$out" | sed 's/%(ext)s/en.srt/g')"
              case "$subtitle" in
                /*) ;;
                *) subtitle="${home:-.}/$subtitle" ;;
              esac
              mkdir -p "$(dirname "$subtitle")"
              printf '1\\n00:00:00,000 --> 00:00:01,000\\nhello\\n' > "$subtitle"
            fi
            exit 0
          fi
          if [ "\(mode == .successWithVideoProgress ? "1" : "0")" = "1" ]; then
            echo '{"type":"download","status":"downloading","percent":" 10.0%","downloaded":"100","total":"1000","total_estimate":"NA","speed":"2048","eta":"9","filename":"video.mp4"}'
            sleep 0.1
            echo '{"type":"download","status":"downloading","percent":" 50.0%","downloaded":"500","total":"1000","total_estimate":"NA","speed":"4096","eta":"3","filename":"video.mp4"}'
          fi
          if [ "$extract" = "1" ]; then
            final="$(printf '%s' "$out" | sed 's/%(ext)s/mp3/g')"
          else
            final="$(printf '%s' "$out" | sed 's/%(ext)s/mp4/g')"
          fi
          case "$final" in
            /*) ;;
            *) final="${home:-.}/$final" ;;
          esac
          mkdir -p "$(dirname "$final")"
          if [ "\(shouldWritePartOnly)" = "1" ]; then
            part="$final.part"
            if [ -n "$temp" ]; then
              mkdir -p "$temp"
              part="$temp/$(basename "$final").part"
            fi
            printf 'partial' > "$part"
            echo "ERROR: final file missing" >&2
            exit 1
          fi
          if [ "\(mode == .failMissingVideoFragment ? "1" : "0")" = "1" ]; then
            base="$(printf '%s' "$final" | sed 's/\\.mp4$//')"
            video="$base.f299.mp4"
            audio="$base.f140.m4a"
            printf 'audio' > "$audio"
            echo "[download] Destination: $video"
            echo "[download] Destination: $audio"
            echo "ERROR: Got error: 100 bytes read, 200 more expected. Retrying..." >&2
            echo "ERROR: Unable to rename file: $video.part -> $video" >&2
            echo "[Errno 2] No such file or directory" >&2
            echo "[Merger] Merging formats into \\"$final\\"" >&2
            echo "ERROR: Postprocessing: No such file or directory: $video" >&2
            exit 1
          fi
          printf 'media' > "$final"
          if [ "\(shouldWriteOrphanPart)" = "1" ]; then
            printf 'partial' > "$final.part"
          fi
        fi
        if [ "\(shouldFail)" = "1" ]; then
          echo "ERROR: Got error: 100 bytes read, 200 more expected. Giving up after 10 retries" >&2
          exit 1
        fi
        exit 0
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        return scriptURL
    }

    private static func makeValidCookiesFile(in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("cookies.txt")
        let contents = """
        # Netscape HTTP Cookie File
        .youtube.com\tTRUE\t/\tTRUE\t1893456000\tSID\tredacted
        youtube.com\tFALSE\t/\tTRUE\t1893456000\tHSID\tredacted
        """
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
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

    private static func makeFakeFFmpegTools(in folder: URL, ffprobeJSON: String) throws -> (ffmpeg: URL, ffprobe: URL) {
        let toolsFolder = folder.appendingPathComponent("Binaries", isDirectory: true)
        try FileManager.default.createDirectory(at: toolsFolder, withIntermediateDirectories: true)
        let ffmpeg = toolsFolder.appendingPathComponent("ffmpeg")
        let ffprobe = toolsFolder.appendingPathComponent("ffprobe")
        try "#!/bin/sh\nexit 0\n".write(to: ffmpeg, atomically: true, encoding: .utf8)
        let escapedJSON = ffprobeJSON.replacingOccurrences(of: "'", with: "'\\''")
        let ffprobeScript = """
        #!/bin/sh
        cat <<'JSON'
        \(escapedJSON)
        JSON
        exit 0
        """
        try ffprobeScript.write(to: ffprobe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ffmpeg.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ffprobe.path)
        return (ffmpeg, ffprobe)
    }

    private static func makeSleepingYTDLP(in folder: URL) throws -> URL {
        let scriptURL = folder.appendingPathComponent("sleeping-yt-dlp.sh")
        let script = """
        #!/bin/sh
        trap 'kill "$child" 2>/dev/null; exit 143' TERM
        sleep 30 &
        child=$!
        wait "$child"
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        return scriptURL
    }
}

private actor ProgressRecorder {
    private var updates: [DownloadProgressUpdate] = []

    func append(_ update: DownloadProgressUpdate) {
        updates.append(update)
    }

    func all() -> [DownloadProgressUpdate] {
        updates
    }
}

private actor OutputRecorder {
    private var outputCount = 0

    func increment() {
        outputCount += 1
    }

    func count() -> Int {
        outputCount
    }
}
