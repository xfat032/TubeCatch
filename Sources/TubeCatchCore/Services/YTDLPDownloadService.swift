import Foundation

public struct DownloadResult: Equatable, Sendable {
    public var commandLog: String
    public var outputFolder: URL
    public var cleanupWarning: String?
    public var subtitleStatus: SubtitleStatus
    public var subtitleFiles: [URL]
    public var subtitleRetryAfter: Date?
    public var subtitleFailureReason: String?

    public init(
        commandLog: String,
        outputFolder: URL,
        cleanupWarning: String? = nil,
        subtitleStatus: SubtitleStatus = .notRequested,
        subtitleFiles: [URL] = [],
        subtitleRetryAfter: Date? = nil,
        subtitleFailureReason: String? = nil
    ) {
        self.commandLog = commandLog
        self.outputFolder = outputFolder
        self.cleanupWarning = cleanupWarning
        self.subtitleStatus = subtitleStatus
        self.subtitleFiles = subtitleFiles
        self.subtitleRetryAfter = subtitleRetryAfter
        self.subtitleFailureReason = subtitleFailureReason
    }
}

public struct SubtitleDownloadOutcome: Equatable, Sendable {
    public var status: SubtitleStatus
    public var files: [URL]
    public var retryAfter: Date?
    public var failureReason: String?
    public var warning: String?
    public var logLines: [String]
}

public enum SubtitleFailureKind: String, Codable, Equatable, Sendable {
    case subtitleRateLimited
    case subtitleTranslatedTrackRateLimited
    case youtubeBotCheckRequired
    case youtubeAuthStateInvalid
    case subtitleUnavailable
    case subtitleDownloadForbidden
    case subtitleConversionFailed
    case subtitleSaveFailed
    case unknown
}

public enum DownloadErrorCategory: String, Sendable {
    case douyinInvalidURL
    case douyinResolveFailed
    case douyinMetadataFailed
    case douyinVideoUnavailable
    case douyinCookieRequired
    case douyinBrowserCookiesReadFailed
    case douyinCookiesRejected
    case douyinPlatformRestricted
    case douyinDownloadFailed
    case network
    case platform
    case youtubeBotCheckRequired
    case youtubeCookieRequired
    case youtubeCaptchaRequired
    case youtubeAuthStateInvalid
    case filePermission
    case dependency
    case ffmpegPostProcess
    case cancelled
    case unknown

    public var title: String {
        switch self {
        case .douyinInvalidURL:
            return "抖音链接无效"
        case .douyinResolveFailed:
            return "抖音链接解析失败"
        case .douyinMetadataFailed:
            return "抖音元数据获取失败"
        case .douyinVideoUnavailable:
            return "抖音视频不可用"
        case .douyinCookieRequired:
            return "抖音需要登录"
        case .douyinBrowserCookiesReadFailed:
            return "抖音浏览器状态读取失败"
        case .douyinCookiesRejected:
            return "抖音浏览器状态失效"
        case .douyinPlatformRestricted:
            return "抖音平台限制"
        case .douyinDownloadFailed:
            return "抖音下载失败"
        case .network:
            return "网络错误"
        case .platform:
            return "平台限制"
        case .youtubeBotCheckRequired:
            return "YouTube 人机验证"
        case .youtubeCookieRequired:
            return "YouTube Cookie 验证"
        case .youtubeCaptchaRequired:
            return "YouTube CAPTCHA"
        case .youtubeAuthStateInvalid:
            return "YouTube Cookie 失效"
        case .filePermission:
            return "文件权限错误"
        case .dependency:
            return "依赖缺失"
        case .ffmpegPostProcess:
            return "FFmpeg 后处理失败"
        case .cancelled:
            return "用户取消"
        case .unknown:
            return "未知错误"
        }
    }
}

public enum DownloadServiceError: LocalizedError, Sendable {
    case missingYTDLP
    case missingFFmpegForMP3
    case cancelled(command: String, log: String)
    case fileSystem(message: String)
    case processFailed(command: String, message: String, log: String)

    public var errorDescription: String? {
        switch self {
        case .missingYTDLP:
            return "暂时无法开始下载，请重新打开应用后重试。"
        case .missingFFmpegForMP3:
            return "当前无法导出音频。"
        case .cancelled:
            return "用户取消了下载。"
        case .fileSystem(let message):
            return message
        case .processFailed:
            return userFacingMessage
        }
    }

    public var commandLog: String? {
        switch self {
        case .processFailed(let command, _, let log):
            return [command, log]
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: "\n\n")
        case .cancelled(let command, let log):
            return [command, log]
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: "\n\n")
        case .missingYTDLP, .missingFFmpegForMP3, .fileSystem:
            return nil
        }
    }

    public var isRetryable: Bool {
        switch self {
        case .processFailed:
            return category == .network || category == .unknown
        case .missingYTDLP, .missingFFmpegForMP3, .cancelled, .fileSystem:
            return false
        }
    }

    public var category: DownloadErrorCategory {
        switch self {
        case .missingYTDLP, .missingFFmpegForMP3:
            return .dependency
        case .cancelled:
            return .cancelled
        case .fileSystem:
            return .filePermission
        case .processFailed(_, let message, let log):
            return Self.classify(message + "\n" + log)
        }
    }

    public var userFacingMessage: String {
        switch self {
        case .missingYTDLP:
            return "暂时无法开始下载，请重新打开应用后重试。"
        case .missingFFmpegForMP3:
            return "当前无法导出音频。"
        case .cancelled:
            return "\(category.title)：下载已取消。"
        case .fileSystem(let message):
            return "\(category.title)：\(message)"
        case .processFailed(_, let message, let log):
            let text = message + "\n" + log
            if Self.hasFragmentRootCause(text) {
                return "下载未完成，请重试。"
            }
            if Self.looksLikeIncompleteOutput(text) {
                return "下载未完成，请重试。"
            }
            switch category {
            case .douyinInvalidURL:
                return "没有找到有效的抖音视频链接。"
            case .douyinResolveFailed:
                return "无法解析这个抖音链接。链接可能已失效，或抖音页面结构发生变化。"
            case .douyinMetadataFailed:
                return "无法获取这个抖音视频，请稍后重试。"
            case .douyinVideoUnavailable:
                return "这个抖音视频当前不可用，可能已删除、设为私密或受到访问限制。"
            case .douyinCookieRequired:
                return "该视频需要登录后下载。"
            case .douyinBrowserCookiesReadFailed:
                return "无法读取浏览器登录状态，请确认已登录后重试。"
            case .douyinCookiesRejected:
                return "登录状态已失效，请更新登录后重试。"
            case .douyinPlatformRestricted:
                return "抖音暂时限制了当前请求，请稍后再试。"
            case .douyinDownloadFailed:
                return "抖音视频下载失败，请稍后重试。"
            case .network:
                if Self.looksLikeProxyFailure(text), Self.looksLikeRateLimit(text) {
                    return "网络连接不稳定，请稍后重试。"
                }
                if Self.looksLikeProxyFailure(text) {
                    return "网络连接不稳定，请检查网络后重试。"
                }
                if Self.looksLikeInterruptedConnection(text) {
                    return "\(category.title)：连接中断，已尝试续传后仍失败。"
                }
                return "网络连接不稳定，请检查网络后重试。"
            case .platform:
                if let platform = SocialVideoFailure.platform(in: text),
                   let message = SocialVideoFailure.specificMessage(text, platform: platform) {
                    return message
                }
                if Self.looksLikeRateLimit(text) {
                    return "\(category.title)：平台返回 429 限流，短时间内不要连续重试，请稍后或更换网络。"
                }
                return "平台暂时限制了请求，请稍后重试。"
            case .youtubeBotCheckRequired:
                return "该视频需要登录后下载，请登录 YouTube 后重试。"
            case .youtubeCookieRequired:
                return "该视频需要登录后下载，请登录 YouTube 后重试。"
            case .youtubeCaptchaRequired:
                return "该视频需要登录后下载，请登录 YouTube 后重试。"
            case .youtubeAuthStateInvalid:
                return "YouTube 登录状态已失效，请更新登录后重试。"
            case .filePermission:
                return "保存位置不可用，请更换下载位置后重试。"
            case .dependency:
                return "暂时无法开始下载，请重新打开应用后重试。"
            case .ffmpegPostProcess:
                return "文件处理失败，请重试。"
            case .cancelled:
                return "\(category.title)：下载已取消。"
            case .unknown:
                return "下载失败，请稍后重试。"
            }
        }
    }

    private static func classify(_ text: String) -> DownloadErrorCategory {
        let lowercased = text.lowercased()
        if lowercased.contains("[douyin]")
            || lowercased.contains("douyin.com")
            || lowercased.contains("v.douyin.com")
            || lowercased.contains("[douyinauth]") {
            if lowercased.contains("unsupported url") {
                return .douyinInvalidURL
            }
            if looksLikeDouyinBrowserCookieReadFailure(lowercased) {
                return .douyinBrowserCookiesReadFailed
            }
            if lowercased.contains("http error 403") || lowercased.contains("http error 429") {
                return .douyinPlatformRestricted
            }
            if looksLikeDouyinCookieRequired(lowercased) {
                return looksLikeDouyinSavedAuthUsed(lowercased) || looksLikeDouyinBrowserImport(lowercased)
                    ? .douyinCookiesRejected
                    : .douyinCookieRequired
            }
            if lowercased.contains("private")
                || lowercased.contains("removed")
                || lowercased.contains("unavailable")
                || lowercased.contains("not available") {
                return .douyinVideoUnavailable
            }
            if lowercased.contains("too many requests")
                || lowercased.contains("captcha")
                || lowercased.contains("risk control")
                || lowercased.contains("verification") {
                return .douyinPlatformRestricted
            }
            if lowercased.contains("unable to extract") || lowercased.contains("redirect") {
                return .douyinResolveFailed
            }
            if lowercased.contains("extractor")
                || lowercased.contains("metadata")
                || lowercased.contains("json") {
                return .douyinMetadataFailed
            }
            return .douyinDownloadFailed
        }
        if lowercased.contains("cancelled") || lowercased.contains("canceled") || lowercased.contains("terminated by user") {
            return .cancelled
        }
        if SocialVideoFailure.platform(in: text) == .tiktok && SocialVideoFailure.tikTokConnectionFailed(text) {
            return .network
        }
        if let platform = SocialVideoFailure.platform(in: text),
           SocialVideoFailure.specificMessage(text, platform: platform) != nil {
            return .platform
        }
        if looksLikeYouTubeBotCheck(lowercased) {
            return looksLikeManualCookiesUsed(lowercased) ? .youtubeAuthStateInvalid : .youtubeBotCheckRequired
        }
        if lowercased.contains("captcha") {
            return .youtubeCaptchaRequired
        }
        if lowercased.contains("use --cookies-from-browser")
            || lowercased.contains("use --cookies for the authentication")
            || (lowercased.contains("cookies") && lowercased.contains("authentication")) {
            return looksLikeManualCookiesUsed(lowercased) ? .youtubeAuthStateInvalid : .youtubeCookieRequired
        }
        if hasFragmentRootCause(lowercased) {
            return .unknown
        }
        if lowercased.contains("ffmpeg")
            || lowercased.contains("[merger]")
            || lowercased.contains("[extractaudio]")
            || lowercased.contains("postprocess")
            || lowercased.contains("post-process") {
            return .ffmpegPostProcess
        }
        if lowercased.contains("permission denied")
            || lowercased.contains("operation not permitted")
            || lowercased.contains("read-only file system")
            || lowercased.contains("no space left")
            || lowercased.contains("disk full")
            || lowercased.contains("file name too long")
            || lowercased.contains("not a directory")
            || lowercased.contains("cannot create")
            || lowercased.contains("unable to create") {
            return .filePermission
        }
        if looksLikeProxyFailure(lowercased) {
            return .network
        }
        if lowercased.contains("sign in to confirm")
            || lowercased.contains("http error 403")
            || looksLikeRateLimit(lowercased)
            || lowercased.contains("login required")
            || lowercased.contains("cookies")
            || lowercased.contains("not available in your country")
            || lowercased.contains("not available from your location")
            || lowercased.contains("region")
            || lowercased.contains("geo restricted")
            || lowercased.contains("geo-restricted")
            || lowercased.contains("risk control")
            || lowercased.contains("风控")
            || lowercased.contains("登录") {
            return .platform
        }
        if looksLikeInterruptedConnection(lowercased)
            || lowercased.contains("dns")
            || lowercased.contains("tls")
            || lowercased.contains("ssl")
            || lowercased.contains("network is unreachable")
            || lowercased.contains("could not resolve")
            || lowercased.contains("name or service not known") {
            return .network
        }
        return .unknown
    }

    private static func looksLikeDouyinCookieRequired(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return lowercased.contains("fresh cookies are needed")
            || lowercased.contains("fresh cookies")
            || lowercased.contains("cookies are needed")
            || lowercased.contains("cookies required")
            || lowercased.contains("login required")
            || lowercased.contains("authentication required")
            || lowercased.contains("please login")
            || lowercased.contains("sign in")
    }

    private static func looksLikeDouyinSavedAuthUsed(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return lowercased.contains("--cookies '<douyin-cookies.txt>'")
            || lowercased.contains("--cookies <douyin-cookies.txt>")
            || lowercased.contains("[douyinauth] source=localfile")
            || lowercased.contains("[douyinauth] mode=browsercookies")
    }

    private static func looksLikeDouyinBrowserImport(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return lowercased.contains("--cookies-from-browser")
            || lowercased.contains("[douyinauth] source=browserimport")
    }

    private static func looksLikeDouyinBrowserCookieReadFailure(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return looksLikeDouyinBrowserImport(lowercased)
            && (
                lowercased.contains("failed to decrypt")
                    || lowercased.contains("cookie database")
                    || lowercased.contains("cookies from browser")
                    || lowercased.contains("browser could not be found")
                    || lowercased.contains("browser not found")
                    || lowercased.contains("permission denied")
                    || lowercased.contains("operation not permitted")
                    || lowercased.contains("sqlite")
                    || lowercased.contains("keychain")
                    || lowercased.contains("keyring")
                    || lowercased.contains("mac verification failed")
            )
    }

    public static func looksLikeYouTubeBotCheck(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return lowercased.contains("sign in to confirm you're not a bot")
            || lowercased.contains("sign in to confirm you’re not a bot")
            || lowercased.contains("confirm you're not a bot")
            || lowercased.contains("confirm you’re not a bot")
            || lowercased.contains("use --cookies-from-browser or --cookies for the authentication")
    }

    fileprivate static func looksLikeManualCookiesUsed(_ text: String) -> Bool {
        lowercasedContainsManualCookies(text.lowercased())
    }

    fileprivate static func lowercasedContainsManualCookies(_ lowercased: String) -> Bool {
        lowercased.contains("--cookies '<cookies.txt>'")
            || lowercased.contains("--cookies <cookies.txt>")
            || lowercased.contains("--cookies\n<cookies.txt>")
            || lowercased.contains("[youtubeauth] mode=manualcookiesfile")
            || lowercased.contains("retryusedcookies=true")
    }

    private static func looksLikeProxyFailure(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return lowercased.contains("unable to connect to proxy")
            || lowercased.contains("proxyerror")
            || lowercased.contains("proxy error")
            || lowercased.contains("tunnel connection failed")
            || lowercased.contains("503 service unavailable")
            || lowercased.contains("proxy connection")
            || lowercased.contains("代理")
    }

    private static func looksLikeRateLimit(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return lowercased.contains("http error 429")
            || lowercased.contains("429 too many requests")
            || lowercased.contains("too many requests")
    }

    private static func looksLikeInterruptedConnection(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        let patterns = [
            "bytes read",
            "more expected",
            "giving up after",
            "incompleteread",
            "connection reset",
            "connection aborted",
            "read timed out",
            "timed out",
            "fragment",
            "http error",
            "network"
        ]
        return patterns.contains { lowercased.contains($0) }
    }

    private static func looksLikeIncompleteOutput(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return lowercased.contains("下载未完成")
            || lowercased.contains("final file missing")
            || lowercased.contains("未生成最终")
    }

    fileprivate static func hasFragmentRootCause(_ text: String) -> Bool {
        failureRootCause(in: text).isFragmentFailure
    }

    fileprivate static func failureRootCause(in text: String) -> DownloadFailureRootCause {
        let lowercased = text.lowercased()
        if lowercased.contains("unable to rename file")
            || (lowercased.contains(".part ->") && lowercased.contains("no such file")) {
            return .renameFailed
        }
        if lowercased.contains("no such file")
            && lowercased.contains(".f")
            && lowercased.contains(".mp4") {
            return .missingVideoFragment
        }
        if lowercased.contains("no such file")
            && lowercased.contains(".f")
            && (lowercased.contains(".m4a") || lowercased.contains(".webm")) {
            return .missingAudioFragment
        }
        if lowercased.contains("[merger]") || lowercased.contains("ffmpeg") {
            return .ffmpegMergeFailed
        }
        if lowercased.contains("final file missing") || lowercased.contains("未生成最终") {
            return .finalFileMissing
        }
        return .unknown
    }
}

fileprivate enum DownloadFailureRootCause: String, Sendable {
    case renameFailed = "rename_failed"
    case missingVideoFragment = "missing_video_fragment"
    case missingAudioFragment = "missing_audio_fragment"
    case ffmpegMergeFailed = "ffmpeg_merge_failed"
    case finalFileMissing = "final_file_missing"
    case unknown = "unknown"

    var isFragmentFailure: Bool {
        switch self {
        case .renameFailed, .missingVideoFragment, .missingAudioFragment:
            return true
        case .ffmpegMergeFailed, .finalFileMissing, .unknown:
            return false
        }
    }
}

public protocol DownloadService: Sendable {
    func download(
        task: DownloadTaskItem,
        toolStatus: ToolStatus,
        onProgress: (@Sendable (DownloadProgressUpdate) async -> Void)?,
        onProcessOutput: (@Sendable () async -> Void)?
    ) async throws -> DownloadResult
}

public extension DownloadService {
    func download(task: DownloadTaskItem, toolStatus: ToolStatus) async throws -> DownloadResult {
        try await download(task: task, toolStatus: toolStatus, onProgress: nil, onProcessOutput: nil)
    }

    func download(
        task: DownloadTaskItem,
        toolStatus: ToolStatus,
        onProgress: (@Sendable (DownloadProgressUpdate) async -> Void)?
    ) async throws -> DownloadResult {
        try await download(task: task, toolStatus: toolStatus, onProgress: onProgress, onProcessOutput: nil)
    }
}

public struct YTDLPDownloadService: DownloadService, @unchecked Sendable {
    private let fileManager: FileManager
    private let processRegistry: DownloadProcessRegistry

    public init(fileManager: FileManager = .default, processRegistry: DownloadProcessRegistry = .shared) {
        self.fileManager = fileManager
        self.processRegistry = processRegistry
    }

    public func cancel(taskID: DownloadTaskItem.ID) {
        processRegistry.terminateProcess(for: taskID)
    }

    public func cancelAllRunningProcesses() {
        processRegistry.terminateAll()
    }

    public func download(
        task: DownloadTaskItem,
        toolStatus: ToolStatus,
        onProgress: (@Sendable (DownloadProgressUpdate) async -> Void)?
    ) async throws -> DownloadResult {
        try await download(
            task: task,
            toolStatus: toolStatus,
            onProgress: onProgress,
            onProcessOutput: nil
        )
    }

    public func download(
        task: DownloadTaskItem,
        toolStatus: ToolStatus,
        onProgress: (@Sendable (DownloadProgressUpdate) async -> Void)? = nil,
        onProcessOutput: (@Sendable () async -> Void)? = nil
    ) async throws -> DownloadResult {
        guard let ytdlpPath = toolStatus.ytdlp.path else {
            throw DownloadServiceError.missingYTDLP
        }

        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let tempFolder = tempFolder(for: task)
            do {
                try ensureWritableDirectory(task.outputFolder)
                try ensureWritableDirectory(tempFolder)
            } catch let error as DownloadServiceError {
                throw error
            } catch {
                throw DownloadServiceError.fileSystem(message: error.localizedDescription)
            }
            var commandLog: [String] = []
            commandLog.append("[Download] tempPath=\"\(tempFolder.path)\"")
            commandLog.append(contentsOf: pathLogLines(for: task, tempFolder: tempFolder))
            let authContext = youtubeAuthContext(for: task)
            let douyinAuthContext = douyinAuthContext(for: task)
            let socialAuthContext: SocialVideoAuthContext
            do {
                socialAuthContext = try SocialVideoAuthContext(settings: task.options.socialVideoAuthSettings, platform: task.platform)
            } catch {
                authContext.stopAccessing()
                douyinAuthContext.stopAccessing()
                throw DownloadServiceError.processFailed(command: "", message: "[\(task.platform.title)] login required", log: "")
            }
            if task.platform.isInstagramOrTikTok {
                commandLog.append("[SocialVideoAuth] platform=\(task.platform.rawValue) mode=\(socialAuthContext.cookiesURL == nil ? "anonymous" : "localFile")")
            }
            defer {
                authContext.stopAccessing()
                douyinAuthContext.stopAccessing()
                socialAuthContext.stopAccessing()
            }
            commandLog.append(contentsOf: authContext.logLines)
            commandLog.append(contentsOf: douyinAuthContext.logLines)
            if task.platform == .douyin, douyinAuthContext.cookiesFileURL == nil {
                throw DownloadServiceError.processFailed(
                    command: "", message: "[Douyin] cookies required", log: commandLog.joined(separator: "\n")
                )
            }
            if let ffmpegMessage = ffmpegUsageMessage(toolStatus.ffmpeg) {
                commandLog.append(ffmpegMessage)
            }

            if task.options.exportMP4 {
                let videoPlan = videoArguments(
                    for: task,
                    ffmpegPath: toolStatus.ffmpeg.path,
                    tempFolder: tempFolder,
                    authContext: authContext,
                    douyinAuthContext: douyinAuthContext,
                    socialAuthContext: socialAuthContext
                )
                if let warning = videoPlan.warning {
                    commandLog.append(warning)
                }
                commandLog.append(videoPlan.startLog(for: task))
                commandLog.append("[Download] expectedOutput=\"\(task.outputFolder.appendingPathComponent("\(task.baseFileName).mp4").path)\"")
                do {
                    let result = try await runProcess(
                        taskID: task.id,
                        executablePath: ytdlpPath,
                        arguments: videoPlan.arguments,
                        expectedProgressFileCount: videoPlan.expectedProgressFileCount,
                        phase: "videoDownload",
                        onProgress: onProgress,
                        onProcessOutput: onProcessOutput
                    )
                    appendProcessResult(result, to: &commandLog)
                } catch {
                    appendProcessError(error, to: &commandLog)
                    let failureText = commandLog.joined(separator: "\n\n")
                    appendFragmentDiagnostics(task: task, tempFolder: tempFolder, logText: failureText, to: &commandLog)
                    if DownloadServiceError.hasFragmentRootCause(failureText) {
                        throw DownloadServiceError.processFailed(
                            command: "检查下载分流",
                            message: "下载临时文件丢失，视频分流未完成，导致合并失败。",
                            log: commandLog.joined(separator: "\n\n")
                        )
                    }
                    guard finalFileCheck(in: task.outputFolder, baseFileName: task.baseFileName, fileExtension: "mp4").isUsable else {
                        guard hasPartFiles(task: task, tempFolder: tempFolder) else {
                            throw error
                        }
                        try validateRequiredFinalFile(task: task, fileExtension: "mp4", tempFolder: tempFolder, commandLog: &commandLog)
                        throw error
                    }
                    commandLog.append("检测到最终 MP4 已生成，忽略 yt-dlp 末尾错误并继续处理。")
                }

                try validateRequiredFinalFile(task: task, fileExtension: "mp4", tempFolder: tempFolder, commandLog: &commandLog)
            }

            if task.options.exportMP3 {
                try Task.checkCancellation()
                guard toolStatus.ffmpeg.path != nil else {
                    commandLog.append("未检测到 FFmpeg，MP3 导出无法继续。请安装 FFmpeg。")
                    throw DownloadServiceError.missingFFmpegForMP3
                }
                do {
                    commandLog.append("[Download] start/videoId=\(task.sourceURL.absoluteString) title=\"\(task.title)\" platform=\(task.platform.rawValue) format=mp3 outputPath=\"\(task.outputFolder.path)\"")
                    commandLog.append("[Download] expectedOutput=\"\(task.outputFolder.appendingPathComponent("\(task.baseFileName).mp3").path)\"")
                    let result = try await runProcess(
                        taskID: task.id,
                        executablePath: ytdlpPath,
                        arguments: audioArguments(
                            for: task,
                            ffmpegPath: toolStatus.ffmpeg.path,
                            tempFolder: tempFolder,
                            authContext: authContext,
                            douyinAuthContext: douyinAuthContext,
                            socialAuthContext: socialAuthContext
                        ),
                        expectedProgressFileCount: 1,
                        phase: "audioDownload",
                        onProgress: onProgress,
                        onProcessOutput: onProcessOutput
                    )
                    appendProcessResult(result, to: &commandLog)
                } catch {
                    appendProcessError(error, to: &commandLog)
                    guard finalFileCheck(in: task.outputFolder, baseFileName: task.baseFileName, fileExtension: "mp3").isUsable else {
                        guard hasPartFiles(task: task, tempFolder: tempFolder) else {
                            throw error
                        }
                        try validateRequiredFinalFile(task: task, fileExtension: "mp3", tempFolder: tempFolder, commandLog: &commandLog)
                        throw error
                    }
                    commandLog.append("检测到最终 MP3 已生成，忽略 yt-dlp 末尾错误并继续处理。")
                }

                try validateRequiredFinalFile(task: task, fileExtension: "mp3", tempFolder: tempFolder, commandLog: &commandLog)
            }

            let subtitleOutcome = try await downloadSubtitlesIfNeeded(
                task: task,
                ytdlpPath: ytdlpPath,
                ffmpegPath: toolStatus.ffmpeg.path,
                tempFolder: tempFolder,
                authContext: authContext,
                onProgress: onProgress,
                onProcessOutput: onProcessOutput
            )
            commandLog.append(contentsOf: subtitleOutcome.logLines)

            try Task.checkCancellation()
            await onProgress?(Self.lifecycleProgress(status: "verifyingFinalFile", progress: 0.97))
            try validateExpectedFinalFiles(task: task, tempFolder: tempFolder, commandLog: &commandLog)
            let compatibilityWarning = validateMP4CompatibilityIfNeeded(
                task: task,
                ffmpegPath: toolStatus.ffmpeg.path,
                commandLog: &commandLog
            )

            try Task.checkCancellation()
            await onProgress?(Self.lifecycleProgress(status: "cleaningTempFiles", progress: 0.99))
            let cleanupResult = cleanupTemporaryFiles(task: task, tempFolder: tempFolder)
            commandLog.append(contentsOf: cleanupResult.logLines)

            return DownloadResult(
                commandLog: commandLog.joined(separator: "\n\n"),
                outputFolder: task.outputFolder,
                cleanupWarning: combinedWarnings(compatibilityWarning, cleanupResult.warning, subtitleOutcome.warning),
                subtitleStatus: subtitleOutcome.status,
                subtitleFiles: subtitleOutcome.files,
                subtitleRetryAfter: subtitleOutcome.retryAfter,
                subtitleFailureReason: subtitleOutcome.failureReason
            )
        }.value
    }

    public func downloadSubtitles(
        task: DownloadTaskItem,
        toolStatus: ToolStatus,
        onProcessOutput: (@Sendable () async -> Void)? = nil
    ) async throws -> SubtitleDownloadOutcome {
        guard let ytdlpPath = toolStatus.ytdlp.path else {
            throw DownloadServiceError.missingYTDLP
        }

        return try await Task.detached(priority: .userInitiated) {
            let tempFolder = tempFolder(for: task)
            do {
                try ensureWritableDirectory(task.outputFolder)
                try ensureWritableDirectory(tempFolder)
            } catch let error as DownloadServiceError {
                throw error
            } catch {
                throw DownloadServiceError.fileSystem(message: error.localizedDescription)
            }
            let authContext = youtubeAuthContext(for: task)
            defer {
                authContext.stopAccessing()
            }

            return try await downloadSubtitlesIfNeeded(
                task: task,
                ytdlpPath: ytdlpPath,
                ffmpegPath: toolStatus.ffmpeg.path,
                tempFolder: tempFolder,
                authContext: authContext,
                onProgress: nil,
                onProcessOutput: onProcessOutput
            )
        }.value
    }

    private func videoArguments(
        for task: DownloadTaskItem,
        ffmpegPath: String?,
        tempFolder: URL,
        authContext: YouTubeAuthContext,
        douyinAuthContext: DouyinAuthContext,
        socialAuthContext: SocialVideoAuthContext
    ) -> CommandPlan {
        let maxHeight = task.options.quality.maxHeight
        let canMergeStreams = ffmpegPath != nil
        let format = canMergeStreams
            ? "bv*[height<=\(maxHeight)][vcodec^=avc1][ext=mp4]+ba[acodec^=mp4a][ext=m4a]/b[height<=\(maxHeight)][vcodec^=avc1][ext=mp4]/b[height<=\(maxHeight)][ext=mp4]/b"
            : "b[height<=720][vcodec^=avc1][ext=mp4]/b[height<=720][ext=mp4]/best[height<=720]"
        let warning = canMergeStreams
            ? nil
            : "未检测到 FFmpeg，1080p 合并、faststart 和 MP3 导出可能失败。请安装 FFmpeg。已 fallback 到单文件兼容格式：-f \"\(format)\"。"
        var arguments = [
            "--no-playlist",
            "--newline"
        ]
        arguments.append(contentsOf: progressArguments())
        arguments.append(contentsOf: platformRequestArguments(for: task.platform))
        arguments.append(contentsOf: youtubeJavaScriptRuntimeArguments(for: task.platform))
        arguments.append(contentsOf: youtubeAuthArguments(for: task.platform, context: authContext))
        arguments.append(contentsOf: douyinAuthArguments(for: task.platform, context: douyinAuthContext))
        arguments.append(contentsOf: socialAuthContext.arguments)
        if task.platform.isInstagramOrTikTok { arguments.append("--ignore-config") }
        arguments.append(contentsOf: stableDownloadArguments(outputFolder: task.outputFolder, tempFolder: tempFolder))
        arguments.append(contentsOf: ffmpegLocationArguments(ffmpegPath: ffmpegPath))
        arguments.append("--write-thumbnail")
        arguments.append(contentsOf: ["-f", format])
        if canMergeStreams {
            arguments.append(contentsOf: ["--merge-output-format", "mp4"])
            arguments.append(contentsOf: ["--remux-video", "mp4"])
            arguments.append(contentsOf: ["--postprocessor-args", "ffmpeg:-movflags +faststart"])
        }
        arguments.append(contentsOf: ["-o", outputTemplate(for: task)])
        arguments.append(task.sourceURL.absoluteString)
        return CommandPlan(
            arguments: arguments,
            warning: warning,
            format: format,
            expectedProgressFileCount: canMergeStreams ? 2 : 1
        )
    }

    private func audioArguments(
        for task: DownloadTaskItem,
        ffmpegPath: String?,
        tempFolder: URL,
        authContext: YouTubeAuthContext,
        douyinAuthContext: DouyinAuthContext,
        socialAuthContext: SocialVideoAuthContext
    ) -> [String] {
        var arguments = [
            "--no-playlist",
            "--newline"
        ]
        arguments.append(contentsOf: progressArguments())
        arguments.append(contentsOf: platformRequestArguments(for: task.platform))
        arguments.append(contentsOf: youtubeJavaScriptRuntimeArguments(for: task.platform))
        arguments.append(contentsOf: youtubeAuthArguments(for: task.platform, context: authContext))
        arguments.append(contentsOf: douyinAuthArguments(for: task.platform, context: douyinAuthContext))
        arguments.append(contentsOf: socialAuthContext.arguments)
        if task.platform.isInstagramOrTikTok { arguments.append("--ignore-config") }
        arguments.append(contentsOf: stableDownloadArguments(outputFolder: task.outputFolder, tempFolder: tempFolder))
        arguments.append(contentsOf: ffmpegLocationArguments(ffmpegPath: ffmpegPath))
        arguments.append(contentsOf: [
            "-x",
            "--audio-format", "mp3",
            "--audio-quality", "0",
            "-o", outputTemplate(for: task),
            task.sourceURL.absoluteString
        ])
        return arguments
    }

    private func downloadSubtitlesIfNeeded(
        task: DownloadTaskItem,
        ytdlpPath: String,
        ffmpegPath: String?,
        tempFolder: URL,
        authContext: YouTubeAuthContext,
        onProgress: (@Sendable (DownloadProgressUpdate) async -> Void)?,
        onProcessOutput: (@Sendable () async -> Void)?
    ) async throws -> SubtitleDownloadOutcome {
        guard task.options.subtitleSettings.isEnabled else {
            return SubtitleDownloadOutcome(
                status: .notRequested,
                files: [],
                retryAfter: nil,
                failureReason: nil,
                warning: nil,
                logLines: ["[Subtitle] status=notRequested"]
            )
        }

        guard task.platform == .youtube else {
            return SubtitleDownloadOutcome(
                status: .notRequested,
                files: [],
                retryAfter: nil,
                failureReason: nil,
                warning: nil,
                logLines: ["[Subtitle] status=notRequested platform=\(task.platform.rawValue) reason=non-youtube"]
            )
        }

        try Task.checkCancellation()
        await onProgress?(Self.lifecycleProgress(status: "downloadingSubtitles", progress: 0.965))

        var logLines = subtitleSettingsLogLines(task: task)
        logLines.append(contentsOf: authContext.logLines)
        logLines.append("[Subtitle] commandUsesSkipDownload=true")
        do {
            let result = try await runProcess(
                taskID: task.id,
                executablePath: ytdlpPath,
                arguments: subtitleArguments(for: task, ffmpegPath: ffmpegPath, tempFolder: tempFolder, authContext: authContext),
                expectedProgressFileCount: 1,
                phase: "subtitleDownload",
                onProgress: nil,
                onProcessOutput: onProcessOutput
            )
            appendProcessResult(result, to: &logLines)
        } catch {
            appendProcessError(error, to: &logLines)
            let logText = logLines.joined(separator: "\n\n")
            let classification = subtitleFailureClassification(in: logText)
            logLines.append("[Subtitle] classification=\(classification.rawValue)")
            logLines.append("[Subtitle] containsTlang=\(containsTranslatedSubtitleRequest(logText))")
            logLines.append("[YouTubeAuth] botCheckDetected=\(classification == .youtubeBotCheckRequired || classification == .youtubeAuthStateInvalid)")
            if classification == .youtubeBotCheckRequired || classification == .youtubeAuthStateInvalid {
                logLines.append("[YouTubeAuth] phase=subtitleDownload")
            }
            if containsTranslatedSubtitleRequest(logText), classification == .subtitleTranslatedTrackRateLimited {
                logLines.append("Detected YouTube translated subtitle request; this is likely the 429 source.")
            }

            let scannedFiles = scanSubtitleFiles(task: task, logLines: &logLines)
            if !scannedFiles.isEmpty {
                return SubtitleDownloadOutcome(
                    status: .downloaded(count: scannedFiles.count),
                    files: scannedFiles,
                    retryAfter: nil,
                    failureReason: nil,
                    warning: nil,
                    logLines: logLines
                )
            }

            let retryAfter = subtitleRetryAfter(for: classification)
            if let retryAfter {
                logLines.append("[Subtitle] subtitleRetryAfter=\(ISO8601DateFormatter().string(from: retryAfter))")
            }
            let reason = subtitleFailureReason(for: classification)
            return SubtitleDownloadOutcome(
                status: .failed(reason: reason),
                files: [],
                retryAfter: retryAfter,
                failureReason: reason,
                warning: "视频已完成，字幕未能下载。",
                logLines: logLines
            )
        }

        let scannedFiles = scanSubtitleFiles(task: task, logLines: &logLines)
        if !scannedFiles.isEmpty {
            return SubtitleDownloadOutcome(
                status: .downloaded(count: scannedFiles.count),
                files: scannedFiles,
                retryAfter: nil,
                failureReason: nil,
                warning: nil,
                logLines: logLines
            )
        }

        let logText = logLines.joined(separator: "\n\n")
        let classification = subtitleFailureClassification(in: logText)
        if classification == .subtitleUnavailable || logText.lowercased().contains("no subtitles") {
            return SubtitleDownloadOutcome(
                status: .notFound,
                files: [],
                retryAfter: nil,
                failureReason: nil,
                warning: nil,
                logLines: logLines + ["[Subtitle] classification=\(SubtitleFailureKind.subtitleUnavailable.rawValue)"]
            )
        }

        return SubtitleDownloadOutcome(
            status: .notFound,
            files: [],
            retryAfter: nil,
            failureReason: nil,
            warning: nil,
            logLines: logLines + ["[Subtitle] status=notFound"]
        )
    }

    private func subtitleArguments(for task: DownloadTaskItem, ffmpegPath: String?, tempFolder: URL, authContext: YouTubeAuthContext) -> [String] {
        let settings = task.options.subtitleSettings
        var arguments = [
            "--no-playlist",
            "--skip-download",
            "--write-subs",
            "--write-auto-subs",
            "--sub-langs", settings.subLanguages(for: task.platform),
            "--sub-format", "srt/vtt/best",
            "--convert-subs", "srt",
            "--sleep-requests", "2",
            "--sleep-subtitles", "60",
            "--paths", "home:\(task.outputFolder.path)",
            "--paths", "temp:\(tempFolder.path)",
            "--socket-timeout", "30",
            "--force-ipv4"
        ]
        arguments.append(contentsOf: youtubeJavaScriptRuntimeArguments(for: task.platform))
        arguments.append(contentsOf: youtubeAuthArguments(for: task.platform, context: authContext))
        arguments.append(contentsOf: ffmpegLocationArguments(ffmpegPath: ffmpegPath))
        if task.platform == .youtube, !settings.allowTranslatedSubtitles {
            arguments.append(contentsOf: ["--extractor-args", "youtube:skip=translated_subs"])
        }
        arguments.append(contentsOf: ["-o", outputTemplate(for: task)])
        arguments.append(task.sourceURL.absoluteString)
        return arguments
    }

    private func subtitleSettingsLogLines(task: DownloadTaskItem) -> [String] {
        let settings = task.options.subtitleSettings
        let languages = settings.subLanguages(for: task.platform)
        let skipsTranslated = task.platform == .youtube && !settings.allowTranslatedSubtitles
        return [
            "[Subtitle] subtitleSettings enabled=\(settings.isEnabled) languagePreset=\(settings.languagePreset.rawValue)",
            "[Subtitle] allowTranslatedSubtitles=\(settings.allowTranslatedSubtitles)",
            "[Subtitle] subLanguages=\"\(languages)\"",
            "[Subtitle] youtubeSkipTranslatedSubtitles=\(skipsTranslated)"
        ]
    }

    private func scanSubtitleFiles(task: DownloadTaskItem, logLines: inout [String]) -> [URL] {
        let files = DownloadTaskItem.subtitleFiles(in: task.outputFolder, baseFileName: task.baseFileName)
        logLines.append("[Subtitle] finalFilesScanned=\"\(task.outputFolder.path)\"")
        logLines.append("[Subtitle] filesCount=\(files.count)")
        logLines.append("[Subtitle] files=\(files.map(\.lastPathComponent).sorted())")
        return files
    }

    private func subtitleFailureClassification(in text: String) -> SubtitleFailureKind {
        let lowercased = text.lowercased()
        let subtitleContext = lowercased.contains("subtitle")
            || lowercased.contains("subtitles")
            || lowercased.contains(".srt")
            || lowercased.contains(".vtt")
            || lowercased.contains(".ass")
            || lowercased.contains(".ttml")
        if DownloadServiceError.looksLikeYouTubeBotCheck(text) {
            if DownloadServiceError.looksLikeManualCookiesUsed(lowercased) {
                return .youtubeAuthStateInvalid
            }
            return .youtubeBotCheckRequired
        }
        if containsTranslatedSubtitleRequest(text), looksLikeSubtitleRateLimit(text) {
            return .subtitleTranslatedTrackRateLimited
        }
        if lowercased.contains("unable to download video subtitles")
            && looksLikeSubtitleRateLimit(text) {
            return .subtitleRateLimited
        }
        if looksLikeSubtitleRateLimit(text), subtitleContext {
            return .subtitleRateLimited
        }
        if lowercased.contains("no subtitles")
            || lowercased.contains("there are no subtitles")
            || lowercased.contains("requested subtitles are not available") {
            return .subtitleUnavailable
        }
        if lowercased.contains("http error 403"), subtitleContext {
            return .subtitleDownloadForbidden
        }
        if lowercased.contains("conversion failed")
            || lowercased.contains("ffmpeg subtitle conversion failed")
            || lowercased.contains("invalid subtitle data") {
            return .subtitleConversionFailed
        }
        if (lowercased.contains("permission denied") || lowercased.contains("operation not permitted")),
           subtitleContext {
            return .subtitleSaveFailed
        }
        return .unknown
    }

    private func containsTranslatedSubtitleRequest(_ text: String) -> Bool {
        text.range(of: #"([?&]|\\u0026)tlang="#, options: .regularExpression) != nil
    }

    private func looksLikeSubtitleRateLimit(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return lowercased.contains("http error 429")
            || lowercased.contains("too many requests")
    }

    private func subtitleRetryAfter(for classification: SubtitleFailureKind) -> Date? {
        switch classification {
        case .subtitleRateLimited, .subtitleTranslatedTrackRateLimited, .youtubeBotCheckRequired, .youtubeAuthStateInvalid:
            return Date().addingTimeInterval(30 * 60)
        case .subtitleUnavailable, .subtitleDownloadForbidden, .subtitleConversionFailed, .subtitleSaveFailed, .unknown:
            return nil
        }
    }

    private func subtitleFailureReason(for classification: SubtitleFailureKind) -> String {
        switch classification {
        case .subtitleRateLimited:
            return "字幕请求被限流"
        case .subtitleTranslatedTrackRateLimited:
            return "YouTube 自动翻译字幕被限流"
        case .youtubeBotCheckRequired:
            return "YouTube 要求确认不是机器人"
        case .youtubeAuthStateInvalid:
            return "YouTube 仍然要求登录验证，cookies.txt 可能已失效"
        case .subtitleUnavailable:
            return "该视频没有可用字幕"
        case .subtitleDownloadForbidden:
            return "平台拒绝下载字幕"
        case .subtitleConversionFailed:
            return "字幕转换失败"
        case .subtitleSaveFailed:
            return "字幕文件保存失败"
        case .unknown:
            return "字幕下载失败"
        }
    }

    private func youtubeAuthContext(for task: DownloadTaskItem) -> YouTubeAuthContext {
        guard task.platform == .youtube else {
            return YouTubeAuthContext(
                mode: .none,
                cookiesFileURL: nil,
                userAgent: nil,
                didStartSecurityScope: false,
                logLines: []
            )
        }

        let settings = task.options.youtubeAuthSettings
        let userAgent = settings.sanitizedUserAgent
        guard settings.youtubeAuthMode == .manualCookiesFile,
              let cookiesFileURL = settings.resolvingCookiesFileURL() else {
            return YouTubeAuthContext(
                mode: .none,
                cookiesFileURL: nil,
                userAgent: userAgent,
                didStartSecurityScope: false,
                logLines: [
                    "[YouTubeAuth] mode=none",
                    "[YouTubeAuth] cookiesFileSelected=false",
                    "[YouTubeAuth] cookiesFileReadable=false",
                    "[YouTubeAuth] cookiesFileFormatValid=false",
                    "[YouTubeAuth] userAgentSupplied=\(userAgent != nil)"
                ]
            )
        }

        let didStartAccess = cookiesFileURL.startAccessingSecurityScopedResource()
        let validation = YouTubeCookiesFileValidator.validate(cookiesFileURL)
        guard validation.isValid else {
            return YouTubeAuthContext(
                mode: .manualCookiesFile,
                cookiesFileURL: nil,
                userAgent: userAgent,
                didStartSecurityScope: didStartAccess,
                securityScopedURL: cookiesFileURL,
                logLines: [
                    "[YouTubeAuth] mode=manualCookiesFile",
                    "[YouTubeAuth] cookiesFileSelected=true",
                    "[YouTubeAuth] cookiesFileName=\"\(settings.youtubeCookiesFileDisplayName ?? cookiesFileURL.lastPathComponent)\"",
                    "[YouTubeAuth] cookiesFileReadable=\(validation.isReadable)",
                    "[YouTubeAuth] cookiesFileFormatValid=\(validation.isValid)",
                    "[YouTubeAuth] cookiesFileContainsYouTube=\(validation.containsYouTubeCookie)",
                    "[YouTubeAuth] userAgentSupplied=\(userAgent != nil)"
                ]
            )
        }

        return YouTubeAuthContext(
            mode: .manualCookiesFile,
            cookiesFileURL: cookiesFileURL,
            userAgent: userAgent,
            didStartSecurityScope: didStartAccess,
            securityScopedURL: cookiesFileURL,
            logLines: [
                "[YouTubeAuth] mode=manualCookiesFile",
                "[YouTubeAuth] cookiesFileSelected=true",
                "[YouTubeAuth] cookiesFileName=\"\(settings.youtubeCookiesFileDisplayName ?? cookiesFileURL.lastPathComponent)\"",
                "[YouTubeAuth] cookiesFileReadable=true",
                "[YouTubeAuth] cookiesFileFormatValid=true",
                "[YouTubeAuth] userAgentSupplied=\(userAgent != nil)"
            ]
        )
    }

    private func youtubeAuthArguments(for platform: PlatformType, context: YouTubeAuthContext) -> [String] {
        guard platform == .youtube else { return [] }
        var arguments: [String] = []
        if let cookiesFileURL = context.cookiesFileURL {
            arguments.append(contentsOf: ["--cookies", cookiesFileURL.path])
        }
        if let userAgent = context.userAgent {
            arguments.append(contentsOf: ["--user-agent", userAgent])
        }
        return arguments
    }

    private func douyinAuthContext(for task: DownloadTaskItem) -> DouyinAuthContext {
        guard task.platform == .douyin else {
            return DouyinAuthContext(
                mode: .anonymous,
                cookiesFileURL: nil,
                didStartSecurityScope: false,
                securityScopedURL: nil,
                logLines: []
            )
        }

        let settings = task.options.douyinAuthSettings
        guard settings.douyinAuthMode == .browserCookies else {
            return DouyinAuthContext(
                mode: .anonymous,
                cookiesFileURL: nil,
                didStartSecurityScope: false,
                securityScopedURL: nil,
                logLines: [
                    "[DouyinAuth] mode=anonymous",
                    "[DouyinAuth] browser=\(settings.douyinBrowserCookieSource.rawValue)"
                ]
            )
        }

        guard let cookiesFileURL = settings.resolvingCookiesFileURL() else {
            return DouyinAuthContext(
                mode: .browserCookies,
                cookiesFileURL: nil,
                didStartSecurityScope: false,
                securityScopedURL: nil,
                logLines: [
                    "[DouyinAuth] mode=browserCookies",
                    "[DouyinAuth] source=localFile",
                    "[DouyinAuth] cookiesFileSelected=false",
                    "[DouyinAuth] browser=\(settings.douyinBrowserCookieSource.rawValue)"
                ]
            )
        }

        let didStartAccess = cookiesFileURL.startAccessingSecurityScopedResource()
        let validation = DouyinCookiesFileValidator.validate(cookiesFileURL)
        guard validation.isValid else {
            return DouyinAuthContext(
                mode: .browserCookies,
                cookiesFileURL: nil,
                didStartSecurityScope: didStartAccess,
                securityScopedURL: cookiesFileURL,
                logLines: [
                    "[DouyinAuth] mode=browserCookies",
                    "[DouyinAuth] source=localFile",
                    "[DouyinAuth] cookiesFileSelected=true",
                    "[DouyinAuth] cookiesFileName=\"\(settings.douyinCookiesFileDisplayName ?? cookiesFileURL.lastPathComponent)\"",
                    "[DouyinAuth] cookiesFileReadable=\(validation.isReadable)",
                    "[DouyinAuth] cookiesFileFormatValid=\(validation.isValid)",
                    "[DouyinAuth] cookiesFileContainsDouyin=\(validation.containsDouyinCookie)",
                    "[DouyinAuth] browser=\(settings.douyinBrowserCookieSource.rawValue)"
                ]
            )
        }

        return DouyinAuthContext(
            mode: .browserCookies,
            cookiesFileURL: cookiesFileURL,
            didStartSecurityScope: didStartAccess,
            securityScopedURL: cookiesFileURL,
            logLines: [
                "[DouyinAuth] mode=browserCookies",
                "[DouyinAuth] source=localFile",
                "[DouyinAuth] cookiesFileSelected=true",
                "[DouyinAuth] cookiesFileName=\"\(settings.douyinCookiesFileDisplayName ?? cookiesFileURL.lastPathComponent)\"",
                "[DouyinAuth] cookiesFileReadable=true",
                "[DouyinAuth] cookiesFileFormatValid=true",
                "[DouyinAuth] browser=\(settings.douyinBrowserCookieSource.rawValue)"
            ]
        )
    }

    private func douyinAuthArguments(for platform: PlatformType, context: DouyinAuthContext) -> [String] {
        guard platform == .douyin,
              context.mode == .browserCookies,
              let cookiesFileURL = context.cookiesFileURL else {
            return []
        }
        return ["--cookies", cookiesFileURL.path]
    }

    private func stableDownloadArguments(outputFolder: URL, tempFolder: URL) -> [String] {
        [
            "--retries", "3",
            "--fragment-retries", "3",
            "--file-access-retries", "3",
            "--retry-sleep", "fragment:1:5",
            "-N", "4",
            "--continue",
            "--paths", "home:\(outputFolder.path)",
            "--paths", "temp:\(tempFolder.path)",
            // Keep .part files so failed downloads can resume.
            "--part",
            "--socket-timeout", "30",
            "--force-ipv4"
        ]
    }

    private func progressArguments() -> [String] {
        [
            "--progress",
            "--progress-template",
            #"download:{"type":"download","status":"%(progress.status)s","percent":"%(progress._percent_str)s","downloaded":"%(progress.downloaded_bytes)s","total":"%(progress.total_bytes)s","total_estimate":"%(progress.total_bytes_estimate)s","speed":"%(progress.speed)s","eta":"%(progress.eta)s","filename":"%(progress.filename)s"}"#
        ]
    }

    private func platformRequestArguments(for platform: PlatformType) -> [String] {
        switch platform {
        case .youtube, .instagram:
            return []
        case .tiktok:
            // Match the desktop client used by the link resolver for the subsequent media request.
            return ["--user-agent", YTDLPSearchSupport.desktopUserAgent]
        case .bilibili:
            return [
                "--user-agent",
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
            ]
        case .douyin:
            return [
                "--user-agent",
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
            ]
        }
    }

    private func youtubeJavaScriptRuntimeArguments(for platform: PlatformType) -> [String] {
        guard platform == .youtube else { return [] }
        return YTDLPJavaScriptRuntime.arguments()
    }

    private func ffmpegLocationArguments(ffmpegPath: String?) -> [String] {
        guard let ffmpegPath else { return [] }
        let folder = URL(fileURLWithPath: ffmpegPath).deletingLastPathComponent().path
        return ["--ffmpeg-location", folder]
    }

    private func ffmpegUsageMessage(_ availability: ToolAvailability) -> String? {
        guard let path = availability.path else { return nil }
        switch availability.source {
        case .bundled:
            return "使用内置 FFmpeg：\(path)"
        case .system:
            return "使用系统 FFmpeg：\(path)"
        case nil:
            return "使用 FFmpeg：\(path)"
        }
    }

    private func outputTemplate(for task: DownloadTaskItem) -> String {
        "\(task.baseFileName).%(ext)s"
    }

    private func pathLogLines(for task: DownloadTaskItem, tempFolder: URL) -> [String] {
        let template = outputTemplate(for: task)
        return [
            "[Path] outputHome=\"\(task.outputFolder.path)\"",
            "[Path] outputTemplate=\"\(template)\"",
            "[Path] tempPath=\"\(tempFolder.path)\"",
            "[Path] usingAbsoluteOutputTemplate=\(template.hasPrefix("/"))"
        ]
    }

    private func ensureWritableDirectory(_ url: URL) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        let probe = url.appendingPathComponent(".tubecatch-write-check-\(UUID().uuidString)")
        do {
            try Data().write(to: probe, options: .atomic)
            try? fileManager.removeItem(at: probe)
        } catch {
            throw DownloadServiceError.fileSystem(message: "目标目录不可写：\(url.path)")
        }
    }

    private func tempFolder(for task: DownloadTaskItem) -> URL {
        let cachesFolder = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return cachesFolder
            .appendingPathComponent("TubeCatch", isDirectory: true)
            .appendingPathComponent("Temp", isDirectory: true)
            .appendingPathComponent(task.id.uuidString, isDirectory: true)
    }

    private func finalFileCheck(in folder: URL, baseFileName: String, fileExtension: String) -> FinalFileCheck {
        let url = folder.appendingPathComponent("\(baseFileName).\(fileExtension)")
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else {
            return FinalFileCheck(url: url, exists: false, size: 0, isReadable: false)
        }
        return FinalFileCheck(
            url: url,
            exists: true,
            size: size.int64Value,
            isReadable: isReadableFile(url)
        )
    }

    private func isReadableFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        try? handle.close()
        return true
    }

    private func validateRequiredFinalFile(
        task: DownloadTaskItem,
        fileExtension: String,
        tempFolder: URL,
        commandLog: inout [String]
    ) throws {
        let check = finalFileCheck(in: task.outputFolder, baseFileName: task.baseFileName, fileExtension: fileExtension)
        appendFinalFileLog(check, fileExtension: fileExtension, to: &commandLog)
        guard check.isUsable else {
            let partFiles = partFilesForLog(in: task.outputFolder, recursive: false)
                + partFilesForLog(in: tempFolder, recursive: true)
            commandLog.append("[Cleanup] partFilesFound=\(partFiles.map(\.lastPathComponent).sorted())")
            appendFragmentDiagnostics(
                task: task,
                tempFolder: tempFolder,
                logText: commandLog.joined(separator: "\n\n"),
                to: &commandLog
            )
            if partFiles.isEmpty {
                commandLog.append("[Cleanup] keepPartReason=final-\(fileExtension)-missing-no-part-found")
            } else {
                commandLog.append("[Cleanup] keepPartReason=final-\(fileExtension)-missing-or-empty")
            }
            throw DownloadServiceError.processFailed(
                command: "检查输出文件",
                message: "下载未完成：未生成最终 \(fileExtension.uppercased()) 文件。",
                log: commandLog.joined(separator: "\n\n")
            )
        }
    }

    private func validateExpectedFinalFiles(
        task: DownloadTaskItem,
        tempFolder: URL,
        commandLog: inout [String]
    ) throws {
        if task.options.exportMP4 {
            try validateRequiredFinalFile(task: task, fileExtension: "mp4", tempFolder: tempFolder, commandLog: &commandLog)
        }
        if task.options.exportMP3 {
            try validateRequiredFinalFile(task: task, fileExtension: "mp3", tempFolder: tempFolder, commandLog: &commandLog)
        }
    }

    private func validateMP4CompatibilityIfNeeded(
        task: DownloadTaskItem,
        ffmpegPath: String?,
        commandLog: inout [String]
    ) -> String? {
        guard task.options.exportMP4 else { return nil }
        let finalURL = task.outputFolder.appendingPathComponent("\(task.baseFileName).mp4")
        let report = MP4CompatibilityProbe(fileManager: fileManager)
            .inspect(file: finalURL, ffmpegPath: ffmpegPath)
        commandLog.append(contentsOf: report.logLines)
        return report.userWarning
    }

    private func combinedWarnings(_ warnings: String?...) -> String? {
        let messages = warnings.compactMap { warning -> String? in
            let trimmed = warning?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        return messages.isEmpty ? nil : messages.joined(separator: "；")
    }

    private func appendFragmentDiagnostics(
        task: DownloadTaskItem,
        tempFolder: URL,
        logText: String,
        to commandLog: inout [String]
    ) {
        let diagnostics = fragmentDiagnostics(task: task, tempFolder: tempFolder, logText: logText)
        commandLog.append("[Fragment] videoFileExpected=\(diagnostics.videoFileExpected ?? "unknown")")
        commandLog.append("[Fragment] audioFileExpected=\(diagnostics.audioFileExpected ?? "unknown")")
        commandLog.append("[Fragment] partFilesFound=\(diagnostics.partFilesFound.map(\.lastPathComponent).sorted())")
        commandLog.append("[Fragment] missingIntermediateFiles=\(diagnostics.missingIntermediateFiles.map(\.lastPathComponent).sorted())")
    }

    private func fragmentDiagnostics(
        task: DownloadTaskItem,
        tempFolder: URL,
        logText: String
    ) -> FragmentDiagnostics {
        let expectedURLs = expectedIntermediateFiles(from: logText, task: task, tempFolder: tempFolder)
        let allFiles = regularFiles(in: task.outputFolder, recursive: false)
            + regularFiles(in: tempFolder, recursive: true)
        let partFiles = allFiles.filter(isPartFile)
        let videoFile = expectedURLs.first(where: isVideoIntermediateFile)
            ?? allFiles.first(where: isVideoIntermediateFile)
        let audioFile = expectedURLs.first(where: isAudioIntermediateFile)
            ?? allFiles.first(where: isAudioIntermediateFile)
        let missingFiles = expectedURLs.filter { !fileManager.fileExists(atPath: $0.path) }
        return FragmentDiagnostics(
            videoFileExpected: videoFile?.path,
            audioFileExpected: audioFile?.path,
            partFilesFound: partFiles,
            missingIntermediateFiles: missingFiles
        )
    }

    private func expectedIntermediateFiles(from logText: String, task: DownloadTaskItem, tempFolder: URL) -> [URL] {
        let pattern = NSRegularExpression.escapedPattern(for: task.baseFileName)
            + #"\.f[0-9]+\.([A-Za-z0-9]+)(?:\.part)?"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsRange = NSRange(logText.startIndex..<logText.endIndex, in: logText)
        let matches = expression.matches(in: logText, range: nsRange)
        var urls: [URL] = []
        for match in matches {
            guard let range = Range(match.range, in: logText) else { continue }
            let filename = String(logText[range]).replacingOccurrences(of: ".part", with: "")
            let outputURL = task.outputFolder.appendingPathComponent(filename)
            let tempURL = tempFolder.appendingPathComponent(filename)
            if fileManager.fileExists(atPath: outputURL.path) {
                urls.append(outputURL)
            } else if fileManager.fileExists(atPath: tempURL.path) {
                urls.append(tempURL)
            } else if logText.contains(outputURL.path) {
                urls.append(outputURL)
            } else if logText.contains(tempURL.path) {
                urls.append(tempURL)
            } else {
                urls.append(outputURL)
            }
        }
        return Array(Set(urls))
    }

    private func isVideoIntermediateFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        guard name.contains(".f") else { return false }
        return name.hasSuffix(".mp4")
            || name.hasSuffix(".mp4.part")
            || name.hasSuffix(".mkv")
            || name.hasSuffix(".mkv.part")
    }

    private func isAudioIntermediateFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        guard name.contains(".f") else { return false }
        return name.hasSuffix(".m4a")
            || name.hasSuffix(".m4a.part")
            || name.hasSuffix(".webm")
            || name.hasSuffix(".webm.part")
    }

    private func cleanupTemporaryFiles(task: DownloadTaskItem, tempFolder: URL) -> CleanupResult {
        var logLines: [String] = []
        var warnings: [String] = []
        let mp4Check = finalFileCheck(in: task.outputFolder, baseFileName: task.baseFileName, fileExtension: "mp4")

        logLines.append("[Cleanup] scanDirectory=\"\(task.outputFolder.path)\"")
        appendFinalFileLog(mp4Check, fileExtension: "mp4", to: &logLines)

        let outputCandidates = temporaryFileCandidates(in: task.outputFolder, task: task, recursive: false)
        let outputPartFiles = outputCandidates.filter(isPartFile)
        logLines.append("[Cleanup] partFilesFound=\(outputPartFiles.map(\.lastPathComponent).sorted())")

        guard expectedFinalFilesAreUsable(task) else {
            logLines.append("[Cleanup] keepPartReason=final-file-missing-or-unreadable")
            return CleanupResult(logLines: logLines, warning: nil)
        }

        for file in outputCandidates {
            if isPartFile(file) {
                logLines.append("[Cleanup] orphanPartFile=\"\(file.path)\"")
            } else {
                logLines.append("[Cleanup] orphanTempFile=\"\(file.path)\"")
            }
            do {
                try fileManager.removeItem(at: file)
                logLines.append("[Cleanup] deletePartResult=deleted path=\"\(file.path)\"")
            } catch {
                warnings.append(file.lastPathComponent)
                logLines.append("[Cleanup] deletePartResult=failed path=\"\(file.path)\" error=\"\(error.localizedDescription)\"")
            }
        }

        logLines.append("[Cleanup] scanDirectory=\"\(tempFolder.path)\"")
        let tempPartFiles = partFilesForLog(in: tempFolder, recursive: true)
        logLines.append("[Cleanup] partFilesFound=\(tempPartFiles.map(\.lastPathComponent).sorted())")
        for file in tempPartFiles {
            logLines.append("[Cleanup] orphanPartFile=\"\(file.path)\"")
        }
        if fileManager.fileExists(atPath: tempFolder.path) {
            do {
                try fileManager.removeItem(at: tempFolder)
                logLines.append("[Cleanup] deletePartResult=deleted path=\"\(tempFolder.path)\"")
            } catch {
                warnings.append(tempFolder.lastPathComponent)
                logLines.append("[Cleanup] deletePartResult=failed path=\"\(tempFolder.path)\" error=\"\(error.localizedDescription)\"")
            }
        }

        let warning = warnings.isEmpty
            ? nil
            : "下载完成，但有临时文件未清理：\(warnings.joined(separator: ", "))"
        return CleanupResult(logLines: logLines, warning: warning)
    }

    private func expectedFinalFilesAreUsable(_ task: DownloadTaskItem) -> Bool {
        if task.options.exportMP4,
           !finalFileCheck(in: task.outputFolder, baseFileName: task.baseFileName, fileExtension: "mp4").isUsable {
            return false
        }
        if task.options.exportMP3,
           !finalFileCheck(in: task.outputFolder, baseFileName: task.baseFileName, fileExtension: "mp3").isUsable {
            return false
        }
        return task.options.exportMP4 || task.options.exportMP3
    }

    private func appendFinalFileLog(_ check: FinalFileCheck, fileExtension: String, to commandLog: inout [String]) {
        let label = fileExtension.uppercased()
        commandLog.append("[Cleanup] final\(label)Exists=\(check.exists)")
        commandLog.append("[Cleanup] final\(label)Size=\(check.size)")
    }

    private func temporaryFileCandidates(in folder: URL, task: DownloadTaskItem, recursive: Bool) -> [URL] {
        regularFiles(in: folder, recursive: recursive).filter { isTemporaryFileCandidate($0, task: task) }
    }

    private func partFilesForLog(in folder: URL, recursive: Bool) -> [URL] {
        regularFiles(in: folder, recursive: recursive).filter(isPartFile)
    }

    private func hasPartFiles(task: DownloadTaskItem, tempFolder: URL) -> Bool {
        !partFilesForLog(in: task.outputFolder, recursive: false).isEmpty
            || !partFilesForLog(in: tempFolder, recursive: true).isEmpty
    }

    private func regularFiles(in folder: URL, recursive: Bool) -> [URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey]
        let urls: [URL]
        if recursive {
            guard let enumerator = fileManager.enumerator(
                at: folder,
                includingPropertiesForKeys: Array(keys),
                options: []
            ) else { return [] }
            urls = enumerator.compactMap { $0 as? URL }
        } else {
            urls = (try? fileManager.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: Array(keys),
                options: []
            )) ?? []
        }

        return urls.filter { url in
            let values = try? url.resourceValues(forKeys: keys)
            return values?.isRegularFile == true
        }
    }

    private func isTemporaryFileCandidate(_ url: URL, task: DownloadTaskItem) -> Bool {
        let filename = url.lastPathComponent
        let lowercasedName = filename.lowercased()
        let pathExtension = url.pathExtension.lowercased()
        let expectedFinalNames = [
            "\(task.baseFileName).mp4",
            "\(task.baseFileName).mp3"
        ]
        guard !expectedFinalNames.contains(filename) else { return false }
        if isPartFile(url) { return true }
        if ["ytdl", "temp", "tmp"].contains(pathExtension) { return true }
        if filename.hasPrefix("\(task.baseFileName).f"),
           ["mp4", "m4a", "webm", "mkv"].contains(pathExtension) {
            return true
        }
        if lowercasedName.hasPrefix(task.baseFileName.lowercased() + "."),
           ["m4a", "webm", "mkv"].contains(pathExtension) {
            return true
        }
        return false
    }

    private func isPartFile(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "part" || url.lastPathComponent.lowercased().hasSuffix(".part")
    }

    private static func lifecycleProgress(status: String, progress: Double) -> DownloadProgressUpdate {
        DownloadProgressUpdate(
            progress: progress,
            status: status,
            downloadedBytes: nil,
            totalBytes: nil,
            speedBytesPerSecond: nil,
            etaSeconds: nil,
            filename: nil
        )
    }

    private func appendProcessResult(_ result: ProcessRunResult, to commandLog: inout [String]) {
        commandLog.append(result.command)
        if !result.output.isEmpty {
            commandLog.append(result.output)
        }
    }

    private func appendProcessError(_ error: Error, to commandLog: inout [String]) {
        if let downloadError = error as? DownloadServiceError,
           let failedCommandLog = downloadError.commandLog {
            commandLog.append(failedCommandLog)
        } else {
            commandLog.append(error.localizedDescription)
        }
    }

    private func runProcess(
        taskID: DownloadTaskItem.ID,
        executablePath: String,
        arguments: [String],
        expectedProgressFileCount: Int,
        phase: String,
        onProgress: (@Sendable (DownloadProgressUpdate) async -> Void)?,
        onProcessOutput: (@Sendable () async -> Void)?
    ) async throws -> ProcessRunResult {
        let process = Process()
        let pipe = Pipe()
        let command = redactedCommand(executablePath: executablePath, arguments: arguments)
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe

        let readTask = Task.detached(priority: .utility) {
            var lineData = Data()
            var logLines: [String] = []
            var progressFilenames: [String] = []
            var lastProgressBucket: Int?
            var postProcessStart: Date?
            let progressFileCount = max(expectedProgressFileCount, 1)

            func adjustedProgress(for update: DownloadProgressUpdate) -> Double? {
                guard let rawProgress = update.progress else { return nil }
                guard let filename = update.filename, !filename.isEmpty else {
                    return min(rawProgress * 0.9, 0.95)
                }

                if !progressFilenames.contains(filename) {
                    progressFilenames.append(filename)
                }
                let rawIndex = progressFilenames.firstIndex(of: filename) ?? 0
                let index = min(rawIndex, progressFileCount - 1)
                let segment = 0.9 / Double(progressFileCount)
                return min(0.95, Double(index) * segment + rawProgress * segment)
            }

            func progressLogLine(_ update: DownloadProgressUpdate) -> String {
                let percent = update.progress.map { String(format: "%.1f%%", $0 * 100) } ?? "-"
                let speed = update.speedText ?? "-"
                let eta = update.etaText ?? "-"
                let size = update.sizeText ?? "-"
                return "[Progress] percent=\(percent) speed=\(speed) eta=\(eta) downloaded/total=\(size)"
            }

            func appendPostProcessEndIfNeeded() {
                guard let startedAt = postProcessStart else { return }
                let duration = Date().timeIntervalSince(startedAt)
                logLines.append("[PostProcess] ffmpeg end/duration=\(String(format: "%.2fs", duration))")
                postProcessStart = nil
            }

            func handleLine(_ rawLine: String) async {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty else { return }
                await onProcessOutput?()

                if var update = YTDLPProgressParser.parseLine(line) {
                    update = update.withProgress(adjustedProgress(for: update))
                    await onProgress?(update)

                    let percent = Int((update.progress ?? 0) * 100)
                    let bucket = min(10, max(0, percent / 10))
                    if bucket != lastProgressBucket {
                        logLines.append(progressLogLine(update))
                        lastProgressBucket = bucket
                    }
                    return
                }

                if line.localizedCaseInsensitiveContains("[Merger] Merging formats")
                    || line.localizedCaseInsensitiveContains("[ExtractAudio] Destination") {
                    appendPostProcessEndIfNeeded()
                    postProcessStart = Date()
                    logLines.append("[PostProcess] ffmpeg start")
                    let postProcessStatus = line.localizedCaseInsensitiveContains("[ExtractAudio] Destination")
                        ? "extractAudio"
                        : "merging"
                    await onProgress?(DownloadProgressUpdate(
                        progress: 0.96,
                        status: postProcessStatus,
                        downloadedBytes: nil,
                        totalBytes: nil,
                        speedBytesPerSecond: nil,
                        etaSeconds: nil,
                        filename: nil
                    ))
                }

                logLines.append(line)
            }

            for try await byte in pipe.fileHandleForReading.bytes {
                if byte == 10 {
                    let line = String(data: lineData, encoding: .utf8) ?? ""
                    lineData.removeAll(keepingCapacity: true)
                    await handleLine(line)
                } else if byte != 13 {
                    lineData.append(byte)
                }
            }

            if !lineData.isEmpty {
                let line = String(data: lineData, encoding: .utf8) ?? ""
                await handleLine(line)
            }
            appendPostProcessEndIfNeeded()

            return logLines.joined(separator: "\n")
        }

        processRegistry.register(process, for: taskID)
        defer {
            processRegistry.unregister(taskID: taskID)
        }

        do {
            try process.run()
        } catch {
            readTask.cancel()
            throw DownloadServiceError.processFailed(
                command: command,
                message: "启动 yt-dlp 失败：\(error.localizedDescription)",
                log: error.localizedDescription
            )
        }
        process.waitUntilExit()

        var output = redactSensitiveOutput(try await readTask.value, arguments: arguments)
            + "\n[Process] exitCode=\(process.terminationStatus)"

        if processRegistry.wasTerminationRequested(for: taskID) || Task.isCancelled {
            throw DownloadServiceError.cancelled(command: command, log: output)
        }

        guard process.terminationStatus == 0 else {
            let rootCause = DownloadServiceError.failureRootCause(in: output)
            if rootCause != .unknown, !DownloadServiceError.looksLikeYouTubeBotCheck(output) {
                output += "\n[FailureRootCause] \(rootCause.rawValue)"
            }
            if DownloadServiceError.looksLikeYouTubeBotCheck(output) {
                output += "\n[YouTubeAuth] botCheckDetected=true"
                output += "\n[YouTubeAuth] phase=\(phase)"
                output += "\n[YouTubeAuth] retryAfter=\(ISO8601DateFormatter().string(from: Date().addingTimeInterval(30 * 60)))"
                output += "\n[YouTubeAuth] retryUsedCookies=\(arguments.contains("--cookies"))"
                output += "\n[YouTubeAuth] userAgentSupplied=\(arguments.contains("--user-agent"))"
            }
            let message = output
                .components(separatedBy: .newlines)
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .suffix(8)
                .joined(separator: "\n")
            throw DownloadServiceError.processFailed(
                command: command,
                message: message.isEmpty ? "yt-dlp 执行失败。" : message,
                log: output
            )
        }

        return ProcessRunResult(command: command, output: output)
    }

    private func redactedCommand(executablePath: String, arguments: [String]) -> String {
        ([executablePath] + redactedArguments(arguments)).map(Self.shellQuoted).joined(separator: " ")
    }

    private func redactedArguments(_ arguments: [String]) -> [String] {
        var redacted = arguments
        var index = 0
        while index < redacted.count {
            if redacted[index] == "--cookies", redacted.indices.contains(index + 1) {
                redacted[index + 1] = "<cookies.txt>"
                index += 2
                continue
            }
            index += 1
        }
        return redacted
    }

    private func redactSensitiveOutput(_ output: String, arguments: [String]) -> String {
        var redacted = output
        for index in arguments.indices where arguments[index] == "--cookies" {
            guard arguments.indices.contains(index + 1) else { continue }
            redacted = redacted.replacingOccurrences(of: arguments[index + 1], with: "<cookies.txt>")
            redacted = redacted.replacingOccurrences(of: Self.shellQuoted(arguments[index + 1]), with: "<cookies.txt>")
        }
        return redacted
    }

    private static func shellQuoted(_ value: String) -> String {
        if value.range(of: #"^[A-Za-z0-9_@%+=:,./-]+$"#, options: .regularExpression) != nil {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private struct ProcessRunResult: Sendable {
    var command: String
    var output: String
}

private struct FinalFileCheck: Sendable {
    var url: URL
    var exists: Bool
    var size: Int64
    var isReadable: Bool

    var isUsable: Bool {
        exists && size > 0 && isReadable
    }
}

private struct CleanupResult: Sendable {
    var logLines: [String]
    var warning: String?
}

private struct FragmentDiagnostics: Sendable {
    var videoFileExpected: String?
    var audioFileExpected: String?
    var partFilesFound: [URL]
    var missingIntermediateFiles: [URL]
}

private struct CommandPlan: Sendable {
    var arguments: [String]
    var warning: String?
    var format: String
    var expectedProgressFileCount: Int

    func startLog(for task: DownloadTaskItem) -> String {
        "[Download] start/videoId=\(task.sourceURL.absoluteString) title=\"\(task.title)\" platform=\(task.platform.rawValue) format=\"\(format)\" outputPath=\"\(task.outputFolder.path)\""
    }
}

private struct YouTubeAuthContext: Sendable {
    var mode: YouTubeAuthMode
    var cookiesFileURL: URL?
    var userAgent: String?
    var didStartSecurityScope: Bool
    var securityScopedURL: URL?
    var logLines: [String]

    init(
        mode: YouTubeAuthMode,
        cookiesFileURL: URL?,
        userAgent: String?,
        didStartSecurityScope: Bool,
        securityScopedURL: URL? = nil,
        logLines: [String]
    ) {
        self.mode = mode
        self.cookiesFileURL = cookiesFileURL
        self.userAgent = userAgent
        self.didStartSecurityScope = didStartSecurityScope
        self.securityScopedURL = securityScopedURL
        self.logLines = logLines
    }

    func stopAccessing() {
        guard didStartSecurityScope else { return }
        securityScopedURL?.stopAccessingSecurityScopedResource()
    }
}

private struct DouyinAuthContext: Sendable {
    var mode: PlatformAuthMode
    var cookiesFileURL: URL?
    var didStartSecurityScope: Bool
    var securityScopedURL: URL?
    var logLines: [String]

    func stopAccessing() {
        guard didStartSecurityScope else { return }
        securityScopedURL?.stopAccessingSecurityScopedResource()
    }
}
