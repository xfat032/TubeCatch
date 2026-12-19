import AppKit
import Foundation
import UniformTypeIdentifiers
import TubeCatchCore

@MainActor
final class AppStore: ObservableObject {
    private let maxConcurrentDownloads = 3
    private let maxAutomaticRetries = 1
    private let automaticRetryDelaySeconds: TimeInterval = 5
    private static let downloadRootDefaultsKey = "downloadRootPath"
    private static let youtubeAuthSettingsDefaultsKey = "youtubeAuthSettings"
    private static let douyinAuthSettingsDefaultsKey = "douyinAuthSettings"

    @Published var selectedSection: AppSection = .search
    @Published var selectedPlatform: PlatformType = .bilibili
    @Published var searchKeyword = PlatformType.bilibili.defaultKeyword
    @Published var youtubeLinksText = ""
    @Published var bilibiliLinksText = ""
    @Published var douyinLinksText = ""
    @Published var showsDouyinAuthor = false
    @Published var durationFilter: DurationFilter = .all
    @Published var downloadOptions = DownloadOptions()
    @Published var youtubeAuthSettings = YouTubeAuthSettings()
    @Published var douyinAuthSettings = DouyinAuthSettings()
    @Published var douyinAuthState: DouyinAuthState = .notChecked
    @Published private(set) var douyinChromeVerified = false
    @Published private(set) var douyinChromeWaitingForLogin = false
    @Published private(set) var douyinChromeNeedsLogin = false
    @Published var downloadRootURL: URL
    @Published var searchResults: [VideoItem] = []
    @Published var selectedVideoIDs: Set<VideoItem.ID> = []
    @Published var selectedDownloadTaskIDs: Set<DownloadTaskItem.ID> = []
    @Published var downloadTasks: [DownloadTaskItem] = []
    @Published var toolStatus = ToolStatus.unchecked
    @Published var notice = ""
    @Published var isDownloading = false
    @Published var isQueuePaused = false
    @Published var isSearching = false
    @Published var isCheckingTools = false
    @Published var isRefillingSubtitles = false
    @Published var isYouTubeLoginPresented = false
    @Published var isImportingBrowserCookies = false
    @Published var searchError: String?
    @Published var activeDownloadIDs: Set<DownloadTaskItem.ID> = []
    let douyinAuthor = DouyinAuthorStore()
    let socialVideo: SocialVideoStore

    private let youtubeSearchService = YouTubeSearchService()
    private let bilibiliSearchService = BilibiliSearchService()
    private let douyinSearchService = DouyinSearchService()
    private var folderPlanner: FolderPlanner
    private let toolDetector = ToolDetector()
    private let downloadService = YTDLPDownloadService()
    private let browserCookieImportService = BrowserCookieImportService()
    private let logger: AppLogger
    private let downloadHistoryStore: DownloadTaskHistoryStore
    private let chromeDownloader: any DouyinChromeDownloading
    private let otherDownloader: (@Sendable (DownloadTaskItem) async throws -> DownloadResult)?
    private let performsStartupChecks: Bool
    private let terminateDownloadProcesses: @Sendable () -> Void
    private var isShuttingDown = false
    private var activeDownloadPlatforms: [UUID: PlatformType] = [:]
    private var retryWakeupTasks: [UUID: Task<Void, Never>] = [:]
    private var chromeAuthFailedIDs: Set<UUID> = []
    private var currentResultKeyword = PlatformType.bilibili.defaultKeyword
    private var currentSearchRequestID = UUID()
    private var currentDouyinBatchID: UUID?
    private var currentSearchTask: Task<Void, Never>?
    private var douyinChromeLoginTask: Task<Void, Never>?
    private var subtitleRefillTask: Task<Void, Never>?
    private var downloadFileStateCheck: Task<Void, Never>?
    private var runningDownloadTasks: [DownloadTaskItem.ID: Task<Void, Never>] = [:]
    private var preparationMonitorTasks: [DownloadTaskItem.ID: Task<Void, Never>] = [:]
    private var douyinLinkFailures: [LinkResolutionFailure] = []
    private var douyinLastValidationURL: URL?

    init(downloadRoot: URL? = nil, logger: AppLogger = .shared, historyStore: DownloadTaskHistoryStore = DownloadTaskHistoryStore(),
         chromeDownloader: any DouyinChromeDownloading = DouyinChromeDownloadService.shared,
         otherDownloader: (@Sendable (DownloadTaskItem) async throws -> DownloadResult)? = nil,
         socialVideo: SocialVideoStore? = nil,
         performsStartupChecks: Bool = true,
         terminateDownloadProcesses: @escaping @Sendable () -> Void = { DownloadProcessRegistry.shared.terminateAll() }) {
        self.logger = logger
        self.downloadHistoryStore = historyStore
        self.chromeDownloader = chromeDownloader
        self.otherDownloader = otherDownloader
        self.socialVideo = socialVideo ?? SocialVideoStore()
        self.performsStartupChecks = performsStartupChecks
        self.terminateDownloadProcesses = terminateDownloadProcesses
        let initialDownloadRootURL = downloadRoot ?? Self.storedDownloadRootURL()
        let initialYouTubeAuthSettings = Self.storedYouTubeAuthSettings()
        let initialDouyinAuthSettings = Self.storedDouyinAuthSettings()
        self.downloadRootURL = initialDownloadRootURL
        self.youtubeAuthSettings = initialYouTubeAuthSettings
        self.douyinAuthSettings = initialDouyinAuthSettings
        self.douyinAuthState = Self.restoredDouyinAuthState(from: initialDouyinAuthSettings)
        self.folderPlanner = FolderPlanner(rootURL: initialDownloadRootURL)
        self.downloadOptions.youtubeAuthSettings = self.youtubeAuthSettings
        self.downloadOptions.douyinAuthSettings = self.douyinAuthSettings
        guard performsStartupChecks else { return }
        loadDownloadHistory()
        notice = downloadTasks.isEmpty ? "输入关键词后点击搜索。" : "已恢复 \(downloadTasks.count) 条下载记录。"
        logStartupHealthCheck()
        logYouTubeAuthSettings(youtubeAuthSettings)
        logDouyinAuthSettings(douyinAuthSettings)
        refreshDownloadFileStates()
        refreshToolStatus()
    }

    var visibleVideos: [VideoItem] {
        if selectedPlatform == .douyin || selectedPlatform.isInstagramOrTikTok { return searchResults }
        return searchResults.filter { durationFilter.includes(durationSeconds: $0.durationSeconds) }
    }

    var selectableVideos: [VideoItem] {
        visibleVideos.filter(\.isSelectableForDownload)
    }

    var displayedCount: Int {
        visibleVideos.count
    }

    var selectableCount: Int {
        selectableVideos.count
    }

    private var selectableVisibleVideoIDs: Set<VideoItem.ID> {
        Set(selectableVideos.map(\.id))
    }

    private var unselectableVisibleVideoIDs: Set<VideoItem.ID> {
        Set(visibleVideos.filter { !$0.isSelectableForDownload }.map(\.id))
    }

    private var downloadTaskIDs: Set<DownloadTaskItem.ID> {
        Set(downloadTasks.map(\.id))
    }

    var overallProgress: Double {
        guard !downloadTasks.isEmpty else { return 0 }
        let total = downloadTasks.reduce(0) { $0 + $1.progress }
        return total / Double(downloadTasks.count)
    }

    var completedCount: Int {
        downloadTasks.filter { $0.status == .completed || $0.status == .completedWithWarning }.count
    }

    var displayedDownloadTasks: [DownloadTaskItem] {
        DownloadTaskSort.currentDisplay(downloadTasks)
    }

    var subtitleStableModeActive: Bool {
        selectedPlatform == .youtube && downloadOptions.subtitleSettings.isEnabled
            || downloadTasks.contains { task in
                task.platform == .youtube
                    && task.options.subtitleSettings.isEnabled
                    && (task.status.canCancel || task.status == .queued)
            }
    }

    var canRefillFailedSubtitles: Bool {
        downloadTasks.contains(where: isSubtitleRefillCandidate)
    }

    var selectedDownloadCount: Int {
        selectedDownloadTaskIDs.intersection(downloadTaskIDs).count
    }

    var selectedCancellableDownloadCount: Int {
        downloadTasks.filter { selectedDownloadTaskIDs.contains($0.id) && $0.status.canCancel }.count
    }

    var hasCancellableDownloads: Bool {
        downloadTasks.contains { $0.status.canCancel }
    }

    var canSelectAllDownloadTasks: Bool {
        !downloadTasks.isEmpty && selectedDownloadCount < downloadTasks.count
    }

    var selectedCount: Int {
        selectedVideoIDs.intersection(selectableVisibleVideoIDs).count
    }

    var canEnqueueSelection: Bool {
        !isSearching && selectedCount > 0 && downloadOptions.hasAnyOutput
    }

    var douyinSelectionNeedsLogin: Bool {
        douyinAuthSettings.douyinAuthMode != .browserCookies
            || douyinAuthState == .cookiesRejected
            || douyinAuthState == .browserReadFailed
            || currentDouyinCookiesValidation()?.isValid != true
    }

    var ffmpegWarningText: String? {
        guard toolStatus.ffmpeg.path == nil else { return nil }
        return "当前无法完成高清下载或音频导出。"
    }

    var youtubeCookiesStatusText: String {
        guard youtubeAuthSettings.youtubeAuthMode == .manualCookiesFile else {
            return "尚未登录。"
        }
        guard let url = youtubeAuthSettings.resolvingCookiesFileURL() else {
            return "登录状态不可用，请重新登录。"
        }
        let didStart = url.startAccessingSecurityScopedResource()
        let validation = YouTubeCookiesFileValidator.validate(url)
        if didStart {
            url.stopAccessingSecurityScopedResource()
        }
        if validation.isValid {
            return "已登录，可用于 YouTube 下载。"
        }
        return "登录状态不可用，请重新登录。"
    }

    var youtubeCookiesValidation: YouTubeCookiesFileValidation? {
        currentYouTubeCookiesValidation()
    }

    var douyinProtectedFailureCount: Int {
        douyinProtectedFailures.count
    }

    var canUseChromeRetryForDouyin: Bool {
        selectedPlatform == .douyin
            && !douyinProtectedFailures.isEmpty
            && douyinAuthSettings.douyinAuthMode == .anonymous
            && !isSearching
    }

    var canRetryProtectedDouyinItems: Bool {
        selectedPlatform == .douyin
            && !douyinProtectedFailures.isEmpty
            && douyinAuthSettings.douyinAuthMode == .browserCookies
            && currentDouyinCookiesValidation()?.isValid == true
            && !isSearching
    }

    var canRevalidateDouyinBrowserState: Bool {
        selectedPlatform == .douyin
            && douyinAuthSettings.douyinAuthMode == .browserCookies
            && !isSearching
    }

    var isDouyinValidated: Bool {
        douyinAuthSettings.douyinAuthMode == .browserCookies
            && douyinAuthState == .valid
            && currentDouyinCookiesValidation()?.isValid == true
    }

    var douyinHeaderButtonTitle: String {
        if usesDouyinChromeDownload { return douyinChromeVerified ? "打开抖音" : "打开抖音登录" }
        return isDouyinValidated ? "已验证" : "登录抖音"
    }

    var usesDouyinChromeDownload: Bool {
        douyinAuthSettings.douyinBrowserCookieSource == .chrome
    }

    var douyinAuthStatusText: String {
        if douyinAuthSettings.douyinAuthMode == .anonymous {
            return "请先在所选浏览器登录抖音，再验证下载。"
        }

        let validation = currentDouyinCookiesValidation()

        switch douyinAuthState {
        case .notChecked:
            if validation?.isValid == true {
                return "登录状态已保存。"
            }
            if douyinAuthSettings.hasSelectedCookiesFile {
                return "登录状态不可用，请更新登录。"
            }
            return "请选择已登录抖音的浏览器后继续。"
        case .checking:
            return "正在验证登录状态..."
        case .valid:
            return "登录状态已保存。"
        case .browserReadFailed:
            return "无法读取 \(douyinAuthSettings.douyinBrowserCookieSource.title) 的登录状态，请确认已登录后重试。"
        case .cookiesRejected:
            if validation?.isValid == true {
                return "登录状态已失效，请更新登录。"
            }
            return "未找到可用登录状态，请在浏览器登录抖音后重试。"
        }
    }

    var douyinProtectedFailureText: String? {
        guard !douyinProtectedFailures.isEmpty else { return nil }
        return "有 \(douyinProtectedFailures.count) 条抖音链接需要登录后重试。"
    }

    private var douyinProtectedFailures: [LinkResolutionFailure] {
        douyinLinkFailures.filter { $0.reason.requiresBrowserValidation }
    }

    private var effectiveMaxConcurrentDownloads: Int {
        let hasSubtitleWork = downloadTasks.contains { task in
            task.platform == .youtube
                && task.options.subtitleSettings.isEnabled
                && (task.status.canCancel || task.status == .queued)
        }
        return hasSubtitleWork ? min(maxConcurrentDownloads, 1) : maxConcurrentDownloads
    }

    func setPlatform(_ platform: PlatformType) {
        guard selectedPlatform != platform else { return }
        douyinAuthor.cancel()
        cancelCurrentSearch(updateNotice: false)
        if selectedPlatform.isInstagramOrTikTok { socialVideo.keywords[selectedPlatform] = searchKeyword }
        let shouldReplaceKeyword = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || searchKeyword == selectedPlatform.defaultKeyword

        selectedPlatform = platform
        if platform.isInstagramOrTikTok {
            searchKeyword = socialVideo.keywords[platform] ?? ""
        } else if shouldReplaceKeyword {
            searchKeyword = platform == .douyin ? "" : platform.defaultKeyword
        }
        currentResultKeyword = platform.defaultKeyword
        currentSearchRequestID = UUID()
        searchResults = []
        selectedVideoIDs = []
        searchError = nil
        isSearching = false
        notice = "已切换到 \(platform.title)。"
        AppLogger.shared.info("[Search] invalidate reason=platform-switch platform=\(platform.rawValue)")
    }

    func refreshToolStatus() {
        isCheckingTools = true
        Task {
            let status = await toolDetector.detect()
            toolStatus = status
            isCheckingTools = false
            logToolStatus(status)
        }
    }

    func chooseDownloadRootFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择默认下载文件夹"
        panel.prompt = "使用此文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = downloadRootURL

        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
        applyDownloadRoot(selectedURL, shouldPersist: true)
    }

    func resetDownloadRootFolder() {
        applyDownloadRoot(FolderPlanner.defaultRootURL(), shouldPersist: false)
    }

    func setYouTubeAuthMode(_ mode: YouTubeAuthMode) {
        var settings = youtubeAuthSettings
        settings.youtubeAuthMode = mode
        youtubeAuthSettings = settings
        downloadOptions.youtubeAuthSettings = settings
        persistYouTubeAuthSettings()
        logYouTubeAuthSettings(settings)
        notice = mode == .none ? "YouTube 已切换为匿名下载。" : "YouTube 已切换为手动 cookies.txt 模式。"
    }

    func setDouyinAuthMode(_ mode: PlatformAuthMode) {
        var settings = douyinAuthSettings
        settings.douyinAuthMode = mode
        douyinAuthState = mode == .browserCookies ? Self.restoredDouyinAuthState(from: settings) : .notChecked
        applyDouyinAuthSettings(settings)
        notice = mode == .anonymous ? "抖音已切换为匿名模式。" : "抖音已切换为浏览器状态模式。"
    }

    func setDouyinBrowserCookieSource(_ source: BrowserCookieSource) {
        if source != .chrome {
            douyinChromeLoginTask?.cancel()
            douyinChromeLoginTask = nil
            douyinChromeWaitingForLogin = false
        }
        var settings = douyinAuthSettings
        settings.douyinBrowserCookieSource = source
        douyinAuthState = .notChecked
        applyDouyinAuthSettings(settings)
        notice = "抖音浏览器来源已切换为 \(source.title)。"
    }

    func openDouyinAuthSettings() {
        selectedPlatform = .douyin
        selectedSection = .search
        notice = "可在抖音验证设置里更换浏览器并重新验证。"
    }

    func handleDouyinHeaderAction() {
        selectedPlatform = .douyin
        selectedSection = .search
        if isSearching { return }
        if usesDouyinChromeDownload {
            openDouyinChromeLogin()
            return
        }
        if isDouyinValidated {
            notice = "当前抖音浏览器状态已验证。可更新登录、退出或更换浏览器。"
            return
        }
        loginOrValidateDouyin(shouldRetryProtectedFailures: !douyinProtectedFailures.isEmpty)
    }

    private func openDouyinChromeLogin(onSuccess: (() -> Void)? = nil) {
        douyinChromeLoginTask?.cancel()
        douyinChromeWaitingForLogin = true
        douyinChromeLoginTask = Task {
            defer {
                if !Task.isCancelled {
                    douyinChromeWaitingForLogin = false
                    douyinChromeLoginTask = nil
                }
            }
            do {
                try await DouyinChromeDownloadService.shared.openLogin()
                try Task.checkCancellation()
                notice = "请在 Chrome 窗口登录抖音，TubeCatch 会自动确认。"
                let verified = try await DouyinChromeDownloadService.shared.waitForLogin()
                try Task.checkCancellation()
                if verified {
                    confirmDouyinChromeLogin()
                    AppLogger.shared.info("[Douyin] dedicated Chrome login confirmed")
                    if selectedPlatform == .douyin {
                        notice = "抖音已登录，可以搜索和下载。"
                    }
                    onSuccess?()
                } else if selectedPlatform == .douyin && !douyinChromeVerified {
                    notice = "尚未确认抖音登录。登录后可以直接搜索。"
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled, selectedPlatform == .douyin { notice = error.localizedDescription }
            }
        }
    }

    func prepareDouyinAlternateBrowserRetry() {
        var settings = douyinAuthSettings
        settings.douyinAuthMode = .browserCookies
        douyinAuthState = .notChecked
        applyDouyinAuthSettings(settings)
        selectedPlatform = .douyin
        selectedSection = .search
        notice = "已切换到抖音浏览器状态模式，请更换浏览器后重新验证。"
    }

    func retryCurrentDouyinFailuresUsingChrome() {
        loginOrValidateDouyin(using: .chrome, shouldRetryProtectedFailures: true)
    }

    func loginOrValidateDouyin(
        using browser: BrowserCookieSource? = nil,
        shouldRetryProtectedFailures: Bool = false
    ) {
        var settings = douyinAuthSettings
        settings.douyinAuthMode = .browserCookies
        if let browser {
            settings.douyinBrowserCookieSource = browser
        }
        douyinAuthState = .notChecked
        applyDouyinAuthSettings(settings)

        guard let validationURL = bestDouyinValidationURL() else {
            notice = "请先搜索或解析一个抖音视频，再验证登录。"
            return
        }

        let successNotice = shouldRetryProtectedFailures
            ? "抖音登录状态已更新，正在恢复需要验证的项目..."
            : "抖音登录状态已更新。"

        refreshDouyinAuthFromBrowser(with: validationURL, successNotice: successNotice) {
            if shouldRetryProtectedFailures {
                self.retryProtectedDouyinItems()
            }
        }
    }

    func retryProtectedDouyinItems() {
        let urls = douyinProtectedFailures.map(\.url)
        guard !urls.isEmpty else {
            notice = "没有需要重新解析的抖音验证项目。"
            return
        }
        guard douyinAuthSettings.douyinAuthMode == .browserCookies else {
            notice = "请先切换到抖音浏览器状态模式。"
            return
        }
        guard currentDouyinCookiesValidation()?.isValid == true else {
            notice = "当前抖音本机认证文件无效，请先更新登录。"
            return
        }

        cancelCurrentSearch(updateNotice: false)
        let requestID = UUID()
        let batchID = UUID()
        let existingResults = searchResults
        currentSearchRequestID = requestID
        currentDouyinBatchID = batchID
        selectedPlatform = .douyin
        selectedSection = .search
        currentResultKeyword = PlatformType.douyin.linkBatchKeyword
        searchError = nil
        isSearching = true
        notice = "正在重新解析 \(urls.count) 条需要验证的抖音项目..."
        douyinLastValidationURL = urls.first
        let searchStartedAt = Date()
        logSearch("retry-protected-start", requestID: requestID, query: "douyin-protected-links", platform: .douyin, extra: "count=\(urls.count) browser=\(douyinAuthSettings.douyinBrowserCookieSource.rawValue)")

        let task = Task {
            defer {
                if self.isCurrentSearchRequest(requestID) {
                    self.currentSearchTask = nil
                    self.currentDouyinBatchID = nil
                }
            }

            do {
                let response = try await douyinSearchService.resolveLinks(
                    urls.map(\.absoluteString).joined(separator: "\n"),
                    authSettings: douyinAuthSettings,
                    batchID: batchID
                ) { progress in
                    await self.applyDouyinParseProgress(progress, requestID: requestID)
                }
                guard isCurrentSearchRequest(requestID) else { return }
                await applyDouyinSearchResponse(
                    response,
                    requestID: requestID,
                    mergedWith: existingResults,
                    searchStartedAt: searchStartedAt,
                    queryLabel: "douyin-protected-links",
                    completionNoticePrefix: "重新解析完成"
                )
            } catch SearchServiceError.cancelled {
                guard isCurrentSearchRequest(requestID) else { return }
                searchError = nil
                notice = "已取消抖音重新解析。"
                isSearching = false
            } catch {
                guard isCurrentSearchRequest(requestID) else { return }
                searchError = error.localizedDescription
                notice = "抖音重新解析失败"
                isSearching = false
                updateDouyinAuthState(for: error)
            }
        }
        currentSearchTask = task
    }

    func revalidateDouyinBrowserState() {
        loginOrValidateDouyin(using: douyinAuthSettings.douyinBrowserCookieSource, shouldRetryProtectedFailures: false)
    }

    func retryDouyinWithChrome(_ task: DownloadTaskItem) {
        var settings = douyinAuthSettings
        settings.douyinAuthMode = .browserCookies
        settings.douyinBrowserCookieSource = .chrome
        douyinAuthState = .notChecked
        applyDouyinAuthSettings(settings)
        revalidateDouyinAndRetry(task)
    }

    func revalidateDouyinAndRetry(_ task: DownloadTaskItem) {
        guard task.platform == .douyin else { return }
        guard douyinAuthSettings.douyinAuthMode == .browserCookies else {
            notice = "请先切换到抖音浏览器状态模式。"
            return
        }
        refreshDouyinAuthFromBrowser(with: task.sourceURL, successNotice: "抖音登录状态已更新，已重新加入下载：\(task.title)") {
            self.retry(task)
        }
    }

    func removeDouyinAuth() {
        removeDouyinCookiesFile()
        var settings = douyinAuthSettings
        settings.douyinAuthMode = .anonymous
        settings.douyinCookiesFileBookmarkData = nil
        settings.douyinCookiesFileDisplayName = nil
        douyinAuthState = .notChecked
        applyDouyinAuthSettings(settings)
        notice = "已移除抖音本机认证文件，恢复匿名模式。"
    }

    func chooseYouTubeCookiesFile() {
        let panel = NSOpenPanel()
        panel.title = "选择 YouTube cookies.txt"
        panel.prompt = "使用此文件"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText, .text]

        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
        let didStart = selectedURL.startAccessingSecurityScopedResource()
        defer {
            if didStart {
                selectedURL.stopAccessingSecurityScopedResource()
            }
        }

        let validation = YouTubeCookiesFileValidator.validate(selectedURL)
        AppLogger.shared.info("[YouTubeAuth] selected cookiesFileName=\"\(selectedURL.lastPathComponent)\" readable=\(validation.isReadable) formatValid=\(validation.isValid)")
        guard validation.isValid else {
            notice = "这个文件看起来不是有效的 cookies.txt。请确认它是 Netscape cookies.txt 格式，并包含 youtube.com 的 Cookie。"
            return
        }

        do {
            let bookmarkData = try selectedURL.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            var settings = youtubeAuthSettings
            settings.youtubeAuthMode = .manualCookiesFile
            settings.youtubeCookiesFileBookmarkData = bookmarkData
            settings.youtubeCookiesFileDisplayName = selectedURL.lastPathComponent
            youtubeAuthSettings = settings
            downloadOptions.youtubeAuthSettings = settings
            persistYouTubeAuthSettings()
            logYouTubeAuthSettings(settings)
            notice = "已选择 cookies.txt：\(selectedURL.lastPathComponent)"
        } catch {
            notice = "无法保存 cookies.txt 文件访问权限，请重新选择。"
            AppLogger.shared.info("[YouTubeAuth] bookmark-error fileName=\"\(selectedURL.lastPathComponent)\" error=\"\(error.localizedDescription)\"")
        }
    }

    func removeYouTubeCookiesFile() {
        var settings = youtubeAuthSettings
        settings.youtubeAuthMode = .none
        settings.youtubeCookiesFileBookmarkData = nil
        settings.youtubeCookiesFileDisplayName = nil
        youtubeAuthSettings = settings
        downloadOptions.youtubeAuthSettings = settings
        persistYouTubeAuthSettings()
        logYouTubeAuthSettings(settings)
        notice = "已移除 cookies.txt，YouTube 恢复匿名下载。"
    }

    func presentYouTubeLogin() {
        selectedPlatform = .youtube
        selectedSection = .search
        isYouTubeLoginPresented = true
    }

    func saveYouTubeCookiesText(_ rawText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            notice = "请粘贴 cookies.txt 内容。"
            return
        }

        do {
            let supportDirectory = try Self.tubeCatchApplicationSupportDirectory()
            let cookiesURL = supportDirectory.appendingPathComponent("youtube-cookies.txt")
            try trimmed.write(to: cookiesURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cookiesURL.path)

            let validation = YouTubeCookiesFileValidator.validate(cookiesURL)
            AppLogger.shared.info("[YouTubeAuth] pasted cookies saved fileName=\"\(cookiesURL.lastPathComponent)\" readable=\(validation.isReadable) formatValid=\(validation.isValid)")
            guard validation.isValid else {
                try? FileManager.default.removeItem(at: cookiesURL)
                notice = "登录状态内容无效。请粘贴 Netscape cookies.txt 内容，并确认包含 youtube.com Cookie。"
                return
            }

            let bookmarkData = try cookiesURL.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            var settings = youtubeAuthSettings
            settings.youtubeAuthMode = .manualCookiesFile
            settings.youtubeCookiesFileBookmarkData = bookmarkData
            settings.youtubeCookiesFileDisplayName = "youtube-cookies.txt"
            youtubeAuthSettings = settings
            downloadOptions.youtubeAuthSettings = settings
            persistYouTubeAuthSettings()
            logYouTubeAuthSettings(settings)
            isYouTubeLoginPresented = false
            notice = "YouTube 登录状态已保存到本机。"
        } catch {
            notice = "无法保存 YouTube 登录状态：\(error.localizedDescription)"
            AppLogger.shared.info("[YouTubeAuth] pasted cookies save-error error=\"\(error.localizedDescription)\"")
        }
    }

    func importYouTubeCookiesFromBrowser(_ browser: BrowserCookieSource) {
        guard !isImportingBrowserCookies else { return }
        isImportingBrowserCookies = true
        notice = "正在从 \(browser.title) 读取 YouTube 登录状态..."
        AppLogger.shared.info("[YouTubeAuth] browser-import start browser=\(browser.rawValue)")

        Task {
            do {
                let detectedToolStatus: ToolStatus
                if toolStatus.ytdlp.path == nil {
                    detectedToolStatus = await toolDetector.detect()
                    toolStatus = detectedToolStatus
                    logToolStatus(detectedToolStatus)
                } else {
                    detectedToolStatus = toolStatus
                }

                guard let ytdlpPath = detectedToolStatus.ytdlp.path else {
                    throw BrowserCookieImportError.ytdlpUnavailable
                }

                let supportDirectory = try Self.tubeCatchApplicationSupportDirectory()
                let cookiesURL = supportDirectory.appendingPathComponent("youtube-cookies.txt")
                let result = try await browserCookieImportService.importYouTubeCookies(
                    from: browser,
                    ytdlpPath: ytdlpPath,
                    outputURL: cookiesURL
                )
                let bookmarkData = try result.cookiesURL.bookmarkData(
                    options: [.withSecurityScope],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                var settings = youtubeAuthSettings
                settings.youtubeAuthMode = .manualCookiesFile
                settings.youtubeCookiesFileBookmarkData = bookmarkData
                settings.youtubeCookiesFileDisplayName = "youtube-cookies.txt"
                youtubeAuthSettings = settings
                downloadOptions.youtubeAuthSettings = settings
                persistYouTubeAuthSettings()
                logYouTubeAuthSettings(settings)
                isYouTubeLoginPresented = false
                notice = "已从 \(browser.title) 读取 YouTube 登录状态。"
                AppLogger.shared.info("[YouTubeAuth] browser-import success browser=\(browser.rawValue) exitCode=\(result.terminationStatus) readable=\(result.validation.isReadable) formatValid=\(result.validation.isValid)")
            } catch {
                notice = error.localizedDescription
                AppLogger.shared.info("[YouTubeAuth] browser-import failed browser=\(browser.rawValue) error=\"\(error.localizedDescription)\"")
            }
            isImportingBrowserCookies = false
        }
    }

    func testYouTubeCookiesFile() {
        guard youtubeAuthSettings.youtubeAuthMode == .manualCookiesFile else {
            notice = "当前为匿名下载。选择 cookies.txt 后可检测验证状态。"
            return
        }
        guard let validation = currentYouTubeCookiesValidation() else {
            notice = "无法访问 cookies.txt。请重新选择文件。"
            AppLogger.shared.info("[YouTubeAuth] test cookiesFileSelected=\(youtubeAuthSettings.hasSelectedCookiesFile) readable=false formatValid=false")
            return
        }

        AppLogger.shared.info("[YouTubeAuth] test cookiesFileSelected=\(youtubeAuthSettings.hasSelectedCookiesFile) readable=\(validation.isReadable) formatValid=\(validation.isValid)")
        if validation.isValid {
            notice = "cookies.txt 本地检测通过。下载时会用于 YouTube 验证。"
        } else if !validation.exists {
            notice = "cookies.txt 已不存在，请重新选择。"
        } else if !validation.isReadable {
            notice = "cookies.txt 不可读取，请检查文件权限或重新选择。"
        } else if !validation.hasValidHeader {
            notice = "cookies.txt 格式不正确，需要 Netscape cookies.txt 文件。"
        } else if !validation.containsYouTubeCookie {
            notice = "cookies.txt 中未检测到 youtube.com Cookie。"
        } else {
            notice = "cookies.txt 无效，请重新导出后选择。"
        }
    }

    func updateYouTubeUserAgent(_ value: String) {
        var settings = youtubeAuthSettings
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.youtubeUserAgent = trimmed.isEmpty ? nil : trimmed
        youtubeAuthSettings = settings
        downloadOptions.youtubeAuthSettings = settings
        persistYouTubeAuthSettings()
        logYouTubeAuthSettings(settings)
    }

    func chooseCookiesAndRetry(_ task: DownloadTaskItem) {
        chooseYouTubeCookiesFile()
        guard youtubeAuthSettings.youtubeAuthMode == .manualCookiesFile,
              youtubeAuthSettings.hasSelectedCookiesFile else {
            return
        }
        if task.hasMP4, task.subtitleStatus.isFailure {
            refillSubtitle(task)
        } else if task.status == .failed {
            retry(task)
        }
    }

    func setTikTokMode(_ mode: TikTokAccessMode) {
        guard selectedPlatform == .tiktok, !socialVideo.isBusy, socialVideo.tikTokMode != mode else { return }
        cancelCurrentSearch(updateNotice: false)
        socialVideo.selectTikTokMode(mode)
        searchResults = []
        selectedVideoIDs = []
        searchError = nil
        notice = mode == .guest ? "已切换到 TikTok 游客模式。" : "已切换到 TikTok Cookie 模式。"
    }

    func resolveSocialVideoLinks(service: SocialVideoLinkService = SocialVideoLinkService()) {
        let platform = selectedPlatform
        guard platform.isInstagramOrTikTok, !socialVideo.isBusy else { return }
        cancelCurrentSearch(updateNotice: false)
        let requestID = UUID()
        currentSearchRequestID = requestID
        currentResultKeyword = platform.linkBatchKeyword
        searchResults = []
        selectedVideoIDs = []
        searchError = nil
        isSearching = true
        notice = "正在解析 \(platform.title) 链接…"
        let text = socialVideo.links[platform] ?? ""
        let auth = socialVideo.requestSettings(for: platform)
        currentSearchTask = Task {
            defer {
                if isCurrentSearchRequest(requestID) { isSearching = false; currentSearchTask = nil }
            }
            do {
                let response = try await service.resolveLinks(text, platform: platform, auth: auth) { index, total in
                    await MainActor.run {
                        guard self.isCurrentSearchRequest(requestID) else { return }
                        self.notice = "正在解析 \(platform.title) \(index) / \(total)…"
                    }
                }
                guard isCurrentSearchRequest(requestID) else { return }
                await applySearchResponse(response, keyword: platform.linkBatchKeyword, requestID: requestID)
                guard isCurrentSearchRequest(requestID) else { return }
                let summary = response.batchSummary
                notice = "已解析 \(response.videos.count) 条视频 · 重复 \(summary?.duplicateCount ?? 0) · 失败 \(summary?.failedCount ?? 0)"
                if !response.failedLinks.isEmpty {
                    searchError = response.failedLinks.enumerated().map { "第 \($0.offset + 1) 个失败链接：\($0.element.message)" }.joined(separator: "\n")
                }
            } catch {
                guard isCurrentSearchRequest(requestID) else { return }
                searchError = error is CancellationError ? nil : error.localizedDescription
                notice = error is CancellationError ? "已取消解析。" : "\(platform.title) 链接解析失败。"
            }
        }
    }

    func cancelSocialVideoLinks() { cancelCurrentSearch(updateNotice: true) }

    func runSearch(socialSearchService: any SocialVideoSearching = SocialVideoSearchService()) {
        if selectedPlatform.isInstagramOrTikTok, socialVideo.isBusy {
            notice = "正在验证 Cookie，请稍后搜索。"
            return
        }
        cancelCurrentSearch(updateNotice: false)
        let platform = selectedPlatform
        let keyword = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let socialAuth = socialVideo.requestSettings(for: platform)
        let isTikTokGuest = platform == .tiktok && socialVideo.tikTokMode == .guest
        if platform.isInstagramOrTikTok { socialVideo.keywords[platform] = keyword }
        let requestID = UUID()
        currentSearchRequestID = requestID
        currentDouyinBatchID = nil

        searchResults = []
        selectedVideoIDs = []
        searchError = nil
        if platform == .douyin {
            douyinLinkFailures = []
            douyinLastValidationURL = nil
        }

        guard !keyword.isEmpty else {
            searchError = "请输入搜索关键词。"
            notice = "请输入搜索关键词。"
            return
        }

        isSearching = true
        currentResultKeyword = keyword
        notice = "正在搜索 \(platform.title)..."
        let searchStartedAt = Date()
        logSearch("start", requestID: requestID, query: keyword, platform: platform, extra: nil)

        let task = Task {
            defer {
                if self.isCurrentSearchRequest(requestID) {
                    self.currentSearchTask = nil
                }
            }
            do {
                let response: SearchResponse
                switch platform {
                case .youtube:
                    response = try await youtubeSearchService.searchWithDiagnostics(keyword: keyword, maxResults: 50)
                case .bilibili:
                    response = try await bilibiliSearchService.searchWithDiagnostics(keyword: keyword, maxResults: 50)
                case .tiktok where isTikTokGuest:
                    response = try await socialSearchService.searchTikTokAsGuest(keyword: keyword, maxResults: 20)
                case .instagram, .tiktok:
                    response = try await socialSearchService.search(keyword: keyword, platform: platform,
                        auth: socialAuth, maxResults: 20, onAuthenticated: {
                            await MainActor.run {
                                guard self.isCurrentSearchRequest(requestID) else { return }
                                self.socialVideo.confirm(platform, settings: socialAuth)
                            }
                        })
                case .douyin:
                    response = try await DouyinChromeDownloadService.shared.search(keyword: keyword, maxResults: 20) { @MainActor in
                        guard self.isCurrentSearchRequest(requestID), self.usesDouyinChromeDownload,
                              !self.douyinChromeVerified else { return }
                        self.confirmDouyinChromeLogin()
                    }
                }

                guard isCurrentSearchRequest(requestID) else {
                    logSearch("stale-discard", requestID: requestID, query: keyword, platform: platform, extra: "phase=response")
                    return
                }

                if platform == .douyin {
                    searchResults = response.videos
                    markDownloadedDouyinSearchResults(keyword: keyword, requestID: requestID)
                } else {
                    await applySearchResponse(response, keyword: keyword, requestID: requestID)
                }
                guard isCurrentSearchRequest(requestID) else {
                    logSearch("stale-discard", requestID: requestID, query: keyword, platform: platform, extra: "phase=apply")
                    return
                }
                if platform.isInstagramOrTikTok { selectedVideoIDs = [] }
                let duration = Date().timeIntervalSince(searchStartedAt)
                logSearch("end", requestID: requestID, query: keyword, platform: platform, extra: "duration=\(String(format: "%.2fs", duration)) resultCount=\(response.videos.count)")
                if let warningMessage = response.warningMessage {
                    notice = "已载入 \(searchResults.count) 条真实 \(platform.title) 视频结果。\(warningMessage)。"
                } else {
                    notice = "已载入 \(searchResults.count) 条真实 \(platform.title) 视频结果。"
                }
                isSearching = false
            } catch SearchServiceError.noResults {
                guard isCurrentSearchRequest(requestID) else {
                    logSearch("stale-discard", requestID: requestID, query: keyword, platform: platform, extra: "phase=no-results")
                    return
                }
                let duration = Date().timeIntervalSince(searchStartedAt)
                logSearch("end", requestID: requestID, query: keyword, platform: platform, extra: "duration=\(String(format: "%.2fs", duration)) resultCount=0")
                searchError = nil
                notice = "未找到可用结果。"
                isSearching = false
            } catch {
                guard isCurrentSearchRequest(requestID) else {
                    logSearch("stale-discard", requestID: requestID, query: keyword, platform: platform, extra: "phase=error error=\"\(error.localizedDescription)\"")
                    return
                }
                if platform.isInstagramOrTikTok && !isTikTokGuest {
                    socialVideo.record(error, platform: platform, settings: socialAuth)
                }
                let duration = Date().timeIntervalSince(searchStartedAt)
                logSearch("error", requestID: requestID, query: keyword, platform: platform, extra: "duration=\(String(format: "%.2fs", duration)) error=\"\(error.localizedDescription)\"")
                searchError = error.localizedDescription + "\n可粘贴 \(platform.title) 链接后解析。"
                notice = "搜索失败"
                isSearching = false
            }
        }
        currentSearchTask = task
    }

    func resolveYouTubeLinks() {
        cancelCurrentSearch(updateNotice: false)
        let rawLinks = youtubeLinksText.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestID = UUID()
        currentSearchRequestID = requestID
        currentDouyinBatchID = nil

        searchResults = []
        selectedVideoIDs = []
        searchError = nil

        guard !rawLinks.isEmpty else {
            searchError = "请输入 YouTube 视频链接。"
            notice = "请输入 YouTube 视频链接。"
            return
        }

        isSearching = true
        selectedPlatform = .youtube
        currentResultKeyword = PlatformType.youtube.linkBatchKeyword
        notice = "正在解析 YouTube 链接..."
        let searchStartedAt = Date()
        logSearch("start", requestID: requestID, query: "links", platform: .youtube, extra: nil)

        let task = Task {
            defer {
                if self.isCurrentSearchRequest(requestID) {
                    self.currentSearchTask = nil
                }
            }
            do {
                let response = try await youtubeSearchService.resolveLinks(rawLinks)
                guard isCurrentSearchRequest(requestID) else {
                    logSearch("stale-discard", requestID: requestID, query: "links", platform: .youtube, extra: "phase=response")
                    return
                }
                await applySearchResponse(response, keyword: PlatformType.youtube.linkBatchKeyword, requestID: requestID)
                guard isCurrentSearchRequest(requestID) else {
                    logSearch("stale-discard", requestID: requestID, query: "links", platform: .youtube, extra: "phase=apply")
                    return
                }
                let duration = Date().timeIntervalSince(searchStartedAt)
                logSearch("end", requestID: requestID, query: "links", platform: .youtube, extra: "duration=\(String(format: "%.2fs", duration)) resultCount=\(response.videos.count)")
                notice = "已解析 \(searchResults.count) 条 YouTube 视频链接。"
                isSearching = false
            } catch {
                guard isCurrentSearchRequest(requestID) else {
                    logSearch("stale-discard", requestID: requestID, query: "links", platform: .youtube, extra: "phase=error error=\"\(error.localizedDescription)\"")
                    return
                }
                let duration = Date().timeIntervalSince(searchStartedAt)
                logSearch("error", requestID: requestID, query: "links", platform: .youtube, extra: "duration=\(String(format: "%.2fs", duration)) error=\"\(error.localizedDescription)\"")
                searchError = error.localizedDescription
                notice = "YouTube 链接解析失败"
                isSearching = false
            }
        }
        currentSearchTask = task
    }

    func resolveBilibiliLinks() {
        cancelCurrentSearch(updateNotice: false)
        let rawLinks = bilibiliLinksText.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestID = UUID()
        currentSearchRequestID = requestID
        currentDouyinBatchID = nil

        searchResults = []
        selectedVideoIDs = []
        searchError = nil

        guard !rawLinks.isEmpty else {
            searchError = "请输入 B站视频链接。"
            notice = "请输入 B站视频链接。"
            return
        }

        isSearching = true
        selectedPlatform = .bilibili
        currentResultKeyword = PlatformType.bilibili.linkBatchKeyword
        notice = "正在解析 B站链接..."
        let searchStartedAt = Date()
        logSearch("start", requestID: requestID, query: "links", platform: .bilibili, extra: nil)

        let task = Task {
            defer {
                if self.isCurrentSearchRequest(requestID) {
                    self.currentSearchTask = nil
                }
            }
            do {
                let response = try await bilibiliSearchService.resolveLinks(rawLinks)
                guard isCurrentSearchRequest(requestID) else {
                    logSearch("stale-discard", requestID: requestID, query: "links", platform: .bilibili, extra: "phase=response")
                    return
                }
                await applySearchResponse(response, keyword: PlatformType.bilibili.linkBatchKeyword, requestID: requestID)
                guard isCurrentSearchRequest(requestID) else {
                    logSearch("stale-discard", requestID: requestID, query: "links", platform: .bilibili, extra: "phase=apply")
                    return
                }
                let duration = Date().timeIntervalSince(searchStartedAt)
                logSearch("end", requestID: requestID, query: "links", platform: .bilibili, extra: "duration=\(String(format: "%.2fs", duration)) resultCount=\(response.videos.count)")
                notice = "已解析 \(searchResults.count) 条 B站视频链接。"
                isSearching = false
            } catch {
                guard isCurrentSearchRequest(requestID) else {
                    logSearch("stale-discard", requestID: requestID, query: "links", platform: .bilibili, extra: "phase=error error=\"\(error.localizedDescription)\"")
                    return
                }
                let duration = Date().timeIntervalSince(searchStartedAt)
                logSearch("error", requestID: requestID, query: "links", platform: .bilibili, extra: "duration=\(String(format: "%.2fs", duration)) error=\"\(error.localizedDescription)\"")
                searchError = error.localizedDescription
                notice = "B站链接解析失败"
                isSearching = false
            }
        }
        currentSearchTask = task
    }

    func resolveDouyinLinks() {
        cancelCurrentSearch(updateNotice: false)
        let rawText = douyinLinksText.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestID = UUID()
        let batchID = UUID()
        currentSearchRequestID = requestID
        currentDouyinBatchID = batchID

        searchResults = []
        selectedVideoIDs = []
        searchError = nil
        douyinLinkFailures = []
        douyinLastValidationURL = nil

        guard !rawText.isEmpty else {
            searchError = "请粘贴抖音链接或分享文案。"
            notice = "请粘贴抖音链接或分享文案。"
            return
        }

        let urls = DouyinSearchService.extractDouyinURLs(from: rawText)
        guard !urls.isEmpty else {
            searchError = SearchServiceError.douyinInvalidURL.localizedDescription
            notice = SearchServiceError.douyinInvalidURL.localizedDescription
            return
        }

        isSearching = true
        selectedPlatform = .douyin
        currentResultKeyword = PlatformType.douyin.linkBatchKeyword
        notice = "已识别 \(urls.count) 个链接，正在解析 1 / \(urls.count)"
        douyinLastValidationURL = urls.first
        let searchStartedAt = Date()
        logSearch("start", requestID: requestID, query: "douyin-links", platform: .douyin, extra: "detectedURLCount=\(urls.count)")
        AppLogger.shared.info("[Douyin] batch-parse start requestId=\(requestID.uuidString) detectedURLs=\(urls.count)")

        let task = Task {
            defer {
                if self.isCurrentSearchRequest(requestID) {
                    self.currentSearchTask = nil
                    self.currentDouyinBatchID = nil
                }
            }
            do {
                let response = try await douyinSearchService.resolveLinks(
                    rawText,
                    authSettings: douyinAuthSettings,
                    batchID: batchID
                ) { progress in
                    await self.applyDouyinParseProgress(progress, requestID: requestID)
                }
                guard isCurrentSearchRequest(requestID) else { return }
                await applyDouyinSearchResponse(
                    response,
                    requestID: requestID,
                    mergedWith: [],
                    searchStartedAt: searchStartedAt,
                    queryLabel: "douyin-links",
                    completionNoticePrefix: nil
                )
            } catch SearchServiceError.cancelled {
                guard isCurrentSearchRequest(requestID) else { return }
                searchError = nil
                notice = "已取消抖音解析。"
                isSearching = false
            } catch {
                guard isCurrentSearchRequest(requestID) else { return }
                let duration = Date().timeIntervalSince(searchStartedAt)
                logSearch("error", requestID: requestID, query: "douyin-links", platform: .douyin, extra: "duration=\(String(format: "%.2fs", duration)) error=\"\(error.localizedDescription)\"")
                searchError = error.localizedDescription
                notice = "抖音链接解析失败"
                isSearching = false
                updateDouyinAuthState(for: error)
            }
        }
        currentSearchTask = task
    }

    func cancelDouyinParse() {
        cancelCurrentSearch(noticeText: "已取消当前抖音操作。", updateNotice: true)
    }

    private func markDownloadedDouyinSearchResults(keyword: String, requestID: UUID) {
        let videos = searchResults
        let planner = folderPlanner
        Task {
            let downloadedIDs = await Task.detached(priority: .utility) {
                Set(videos.filter { video in
                    planner.containsDownloadedMedia(platform: .douyin, keyword: keyword, title: video.title, videoID: video.id)
                }.map(\.id))
            }.value
            guard isCurrentSearchRequest(requestID), planner.rootURL == folderPlanner.rootURL else { return }
            for index in searchResults.indices where downloadedIDs.contains(searchResults[index].id) {
                searchResults[index].isAlreadyDownloaded = true
            }
        }
    }

    private func applySearchResponse(_ response: SearchResponse, keyword: String, requestID: UUID) async {
        guard isCurrentSearchRequest(requestID) else { return }
        let checkStartedAt = Date()
        let planner = folderPlanner
        let videos = response.videos
        let mappedResults = await Task.detached(priority: .userInitiated) {
            videos.map { video in
                var copy = video
                copy.isAlreadyDownloaded = planner.containsDownloadedMedia(
                    platform: copy.platform,
                    keyword: keyword,
                    title: copy.title,
                    videoID: copy.id
                )
                return copy
            }
        }.value
        guard isCurrentSearchRequest(requestID) else { return }
        let checkDuration = Date().timeIntervalSince(checkStartedAt)
        if checkDuration > 0.2 {
            AppLogger.shared.info("[Search] downloaded-check requestId=\(requestID.uuidString) duration=\(String(format: "%.2fs", checkDuration)) resultCount=\(mappedResults.count)")
        }

        let uiStartedAt = Date()
        searchResults = mappedResults
        selectedVideoIDs = Set(mappedResults.filter { !$0.isAlreadyDownloaded && $0.isSelectableForDownload }.map(\.id))
        let uiDuration = Date().timeIntervalSince(uiStartedAt)
        if uiDuration > 0.2 {
            AppLogger.shared.info("[UI] main-thread-warning location=applySearchResponse duration=\(String(format: "%.2fs", uiDuration)) resultCount=\(mappedResults.count)")
        }
    }

    private func loadDownloadHistory() {
        let persistedDeletedIDs = downloadHistoryStore.loadDeletedRecordIDs()
        let deletedRecordIDs = persistedDeletedIDs.union(deletedDownloadRecordIDsFromLog())
        if deletedRecordIDs != persistedDeletedIDs {
            downloadHistoryStore.saveDeletedRecordIDs(deletedRecordIDs)
        }
        let loadedTasks = downloadHistoryStore.load()
        var restored = loadedTasks
            .filter { !deletedRecordIDs.contains($0.id) }
            .map(normalizedRestoredTask)
        let knownFolders = Set(restored.map { $0.outputFolder.standardizedFileURL.path })
        let logRecords = recoverDownloadRecordsFromLog(
            excludingFolders: knownFolders,
            excludingIDs: deletedRecordIDs
        )
        if !logRecords.isEmpty {
            restored.append(contentsOf: logRecords)
        }
        restored = DownloadTaskSort.historyDisplay(restored)
        downloadTasks = restored
        let restoredRunningTasks = restored.contains(where: { $0.errorMessage == "上次运行已结束，任务已停止，可重新下载。" })
        let removedDeletedRecords = restored.count != loadedTasks.count
        if !logRecords.isEmpty || restoredRunningTasks || removedDeletedRecords {
            persistDownloadHistory()
        }
    }

    private func normalizedRestoredTask(_ task: DownloadTaskItem) -> DownloadTaskItem {
        var copy = task
        copy.retryAfter = nil
        copy.processWarningMessage = nil
        copy.statusMessage = nil
        copy.lastProcessOutputAt = nil

        if copy.status.canCancel {
            copy.status = .cancelled
            copy.speedText = "已停止"
            copy.etaText = "已停止"
            copy.errorMessage = "上次运行已结束，任务已停止，可重新下载。"
            copy.statusStartedAt = Date()
            copy.startedAt = nil
        }
        return copy
    }

    func shutdown() async {
        isShuttingDown = true
        isQueuePaused = true
        let search = currentSearchTask
        let login = douyinChromeLoginTask
        let fileCheck = downloadFileStateCheck
        let subtitles = subtitleRefillTask
        subtitles?.cancel()
        cancelCurrentSearch(updateNotice: false)
        login?.cancel()
        fileCheck?.cancel()
        for timer in retryWakeupTasks.values { timer.cancel() }
        retryWakeupTasks.removeAll()
        cancelAllDownloads()
        let workers = Array(runningDownloadTasks.values)
        for worker in workers { worker.cancel() }
        terminateDownloadProcesses()
        for worker in workers { await worker.value }
        await douyinAuthor.shutdown()
        await socialVideo.shutdown()
        await search?.value
        await login?.value
        // Read-only checks may be waiting on an unavailable disk; they own no download resources.
        await subtitles?.value
        await downloadHistoryStore.flush()
    }

    private func persistDownloadHistory() {
        downloadHistoryStore.save(downloadTasks)
    }

    func refreshDownloadFileStates() {
        guard downloadFileStateCheck == nil else { return }
        let completedTasks = downloadTasks.filter { $0.status == .completed || $0.status == .completedWithWarning }
        guard !completedTasks.isEmpty else { return }

        downloadFileStateCheck = Task {
            defer { downloadFileStateCheck = nil }
            let missingTasks = await Task.detached(priority: .utility) {
                completedTasks.filter { !$0.hasAnyFinalMediaFile }
            }.value
            guard !Task.isCancelled else { return }
            var didChange = false
            for task in missingTasks {
                // A task may have been retried or removed while the disk was unavailable.
                guard let index = downloadTasks.firstIndex(of: task) else { continue }
                markCompletedTaskOutputMissing(at: index)
                didChange = true
            }
            if didChange {
                persistDownloadHistory()
            }
        }
    }

    @discardableResult
    private func applyDownloadRoot(_ url: URL, shouldPersist: Bool) -> Bool {
        let standardizedURL = url.standardizedFileURL
        let planner = FolderPlanner(rootURL: standardizedURL)
        guard planner.isRootWritable() else {
            notice = "下载目录不可写：\(standardizedURL.path)"
            AppLogger.shared.info("[Settings] downloadRoot rejected path=\"\(standardizedURL.path)\" writable=false")
            return false
        }

        folderPlanner = planner
        downloadRootURL = standardizedURL
        if shouldPersist {
            UserDefaults.standard.set(standardizedURL.path, forKey: Self.downloadRootDefaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.downloadRootDefaultsKey)
        }
        notice = "默认下载目录已更新：\(standardizedURL.path)"
        AppLogger.shared.info("[Settings] downloadRoot changed path=\"\(standardizedURL.path)\" writable=true")
        return true
    }

    private static func storedDownloadRootURL() -> URL {
        guard let path = UserDefaults.standard.string(forKey: downloadRootDefaultsKey),
              !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return FolderPlanner.defaultRootURL()
        }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    private static func tubeCatchApplicationSupportDirectory() throws -> URL {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let directory = baseURL.appendingPathComponent("TubeCatch", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func storedYouTubeAuthSettings() -> YouTubeAuthSettings {
        guard let data = UserDefaults.standard.data(forKey: youtubeAuthSettingsDefaultsKey),
              let settings = try? JSONDecoder().decode(YouTubeAuthSettings.self, from: data) else {
            return YouTubeAuthSettings()
        }
        return settings
    }

    private static func storedDouyinAuthSettings() -> DouyinAuthSettings {
        guard let data = UserDefaults.standard.data(forKey: douyinAuthSettingsDefaultsKey),
              let settings = try? JSONDecoder().decode(DouyinAuthSettings.self, from: data) else {
            return DouyinAuthSettings()
        }
        return settings
    }

    private static func restoredDouyinAuthState(from settings: DouyinAuthSettings) -> DouyinAuthState {
        guard settings.douyinAuthMode == .browserCookies,
              let url = settings.resolvingCookiesFileURL() else {
            return .notChecked
        }
        let didStart = url.startAccessingSecurityScopedResource()
        let validation = DouyinCookiesFileValidator.validate(url)
        if didStart {
            url.stopAccessingSecurityScopedResource()
        }
        return validation.isValid ? .notChecked : .cookiesRejected
    }

    private func currentYouTubeCookiesValidation() -> YouTubeCookiesFileValidation? {
        guard let url = youtubeAuthSettings.resolvingCookiesFileURL() else { return nil }
        let didStart = url.startAccessingSecurityScopedResource()
        let validation = YouTubeCookiesFileValidator.validate(url)
        if didStart {
            url.stopAccessingSecurityScopedResource()
        }
        return validation
    }

    private func currentDouyinCookiesValidation() -> DouyinCookiesFileValidation? {
        guard let url = douyinAuthSettings.resolvingCookiesFileURL() else { return nil }
        let didStart = url.startAccessingSecurityScopedResource()
        let validation = DouyinCookiesFileValidator.validate(url)
        if didStart {
            url.stopAccessingSecurityScopedResource()
        }
        return validation
    }

    private func persistYouTubeAuthSettings() {
        guard let data = try? JSONEncoder().encode(youtubeAuthSettings) else { return }
        UserDefaults.standard.set(data, forKey: Self.youtubeAuthSettingsDefaultsKey)
    }

    private func persistDouyinAuthSettings() {
        guard let data = try? JSONEncoder().encode(douyinAuthSettings) else { return }
        UserDefaults.standard.set(data, forKey: Self.douyinAuthSettingsDefaultsKey)
    }

    private func applyDouyinAuthSettings(_ settings: DouyinAuthSettings) {
        douyinAuthSettings = settings
        downloadOptions.douyinAuthSettings = settings
        persistDouyinAuthSettings()
        logDouyinAuthSettings(settings)
    }

    private func logYouTubeAuthSettings(_ settings: YouTubeAuthSettings) {
        let validation: YouTubeCookiesFileValidation?
        if let url = settings.resolvingCookiesFileURL() {
            let didStart = url.startAccessingSecurityScopedResource()
            validation = YouTubeCookiesFileValidator.validate(url)
            if didStart {
                url.stopAccessingSecurityScopedResource()
            }
        } else {
            validation = nil
        }

        AppLogger.shared.info("[YouTubeAuth] mode=\(settings.youtubeAuthMode.rawValue)")
        AppLogger.shared.info("[YouTubeAuth] cookiesFileSelected=\(settings.hasSelectedCookiesFile)")
        AppLogger.shared.info("[YouTubeAuth] cookiesFileReadable=\(validation?.isReadable ?? false)")
        AppLogger.shared.info("[YouTubeAuth] cookiesFileFormatValid=\(validation?.isValid ?? false)")
        AppLogger.shared.info("[YouTubeAuth] userAgentSupplied=\(settings.sanitizedUserAgent != nil)")
    }

    private func logDouyinAuthSettings(_ settings: DouyinAuthSettings) {
        let validation: DouyinCookiesFileValidation?
        if let url = settings.resolvingCookiesFileURL() {
            let didStart = url.startAccessingSecurityScopedResource()
            validation = DouyinCookiesFileValidator.validate(url)
            if didStart {
                url.stopAccessingSecurityScopedResource()
            }
        } else {
            validation = nil
        }

        AppLogger.shared.info("[DouyinAuth] mode=\(settings.douyinAuthMode.rawValue)")
        AppLogger.shared.info("[DouyinAuth] browser=\(settings.douyinBrowserCookieSource.rawValue)")
        AppLogger.shared.info("[DouyinAuth] source=\(settings.douyinAuthMode == .browserCookies ? "localFile" : "none")")
        AppLogger.shared.info("[DouyinAuth] cookiesFileSelected=\(settings.hasSelectedCookiesFile)")
        AppLogger.shared.info("[DouyinAuth] cookiesFileReadable=\(validation?.isReadable ?? false)")
        AppLogger.shared.info("[DouyinAuth] cookiesFileFormatValid=\(validation?.isValid ?? false)")
        AppLogger.shared.info("[DouyinAuth] state=\(douyinAuthState.rawValue)")
    }

    private func makeImportedDouyinAuthSettings(cookiesURL: URL, browser: BrowserCookieSource) throws -> DouyinAuthSettings {
        let bookmarkData = try cookiesURL.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        var settings = douyinAuthSettings
        settings.douyinAuthMode = .browserCookies
        settings.douyinBrowserCookieSource = browser
        settings.douyinCookiesFileBookmarkData = bookmarkData
        settings.douyinCookiesFileDisplayName = cookiesURL.lastPathComponent
        return settings
    }

    private func removeDouyinCookiesFile() {
        let fileManager = FileManager.default
        let candidateURL = douyinAuthSettings.resolvingCookiesFileURL()
            ?? (try? Self.tubeCatchApplicationSupportDirectory().appendingPathComponent("douyin-cookies.txt"))
        guard let candidateURL else { return }

        let didStart = candidateURL.startAccessingSecurityScopedResource()
        defer {
            if didStart {
                candidateURL.stopAccessingSecurityScopedResource()
            }
        }

        guard fileManager.fileExists(atPath: candidateURL.path) else { return }
        do {
            try fileManager.removeItem(at: candidateURL)
            AppLogger.shared.info("[DouyinAuth] local-file removed fileName=\"\(candidateURL.lastPathComponent)\"")
        } catch {
            AppLogger.shared.info("[DouyinAuth] local-file remove-error fileName=\"\(candidateURL.lastPathComponent)\" error=\"\(error.localizedDescription)\"")
        }
    }

    private func markCompletedTaskOutputMissing(at index: Int) {
        let task = downloadTasks[index]
        downloadTasks[index].status = .failed
        downloadTasks[index].progress = 0
        downloadTasks[index].speedText = "文件缺失"
        downloadTasks[index].etaText = "文件缺失"
        downloadTasks[index].downloadedBytes = nil
        downloadTasks[index].totalBytes = nil
        downloadTasks[index].sizeText = "文件缺失"
        downloadTasks[index].errorMessage = "文件已删除或不可访问。"
        downloadTasks[index].statusMessage = nil
        downloadTasks[index].processWarningMessage = nil
        downloadTasks[index].statusStartedAt = Date()
        downloadTasks[index].retryAfter = nil
        appendLog("本地输出文件已删除或不可访问，记录状态已更新。", to: index)
        AppLogger.shared.info("[Download] missing-output id=\(task.id.uuidString) title=\"\(task.title)\" output=\"\(task.outputFolder.path)\"")
    }

    private func recoverDownloadRecordsFromLog(excludingFolders: Set<String>, excludingIDs: Set<UUID>) -> [DownloadTaskItem] {
        let logURL = Self.tubeCatchLogURL()
        guard let rawLog = try? String(contentsOf: logURL, encoding: .utf8) else { return [] }

        var starts: [UUID: (title: String, outputFolder: URL, date: Date)] = [:]
        var records: [(id: UUID, title: String, outputFolder: URL, status: DownloadStatus, date: Date)] = []
        let formatter = ISO8601DateFormatter()

        for line in rawLog.components(separatedBy: .newlines) {
            guard line.contains("[Download]") else { continue }
            let dateText = line.split(separator: " ").first.map(String.init) ?? ""
            let date = formatter.date(from: dateText) ?? Date()

            if line.contains("[Download] start"),
               let id = UUID(uuidString: tokenValue(in: line, key: "id")),
               let title = quotedValue(in: line, key: "title"),
               let output = quotedValue(in: line, key: "output") {
                let outputFolder = URL(fileURLWithPath: output).standardizedFileURL
                starts[id] = (title: title, outputFolder: outputFolder, date: date)
                continue
            }

            if line.contains("[Download] end"),
               let id = UUID(uuidString: tokenValue(in: line, key: "id")),
               let status = statusFromLogResult(tokenValue(in: line, key: "result")) {
                let start = starts[id]
                let title = quotedValue(in: line, key: "title") ?? start?.title ?? "下载记录"
                guard let outputFolder = start?.outputFolder else { continue }
                records.append((id: id, title: title, outputFolder: outputFolder, status: status, date: date))
            }
        }

        var seenFolders = excludingFolders
        return records.reversed().compactMap { record in
            guard !excludingIDs.contains(record.id) else { return nil }
            let folderPath = record.outputFolder.path
            guard !seenFolders.contains(folderPath) else { return nil }
            seenFolders.insert(folderPath)
            return makeRecoveredTask(record)
        }
        .prefix(200)
        .map { $0 }
    }

    private func deletedDownloadRecordIDsFromLog() -> Set<UUID> {
        let logURL = Self.tubeCatchLogURL()
        guard let rawLog = try? String(contentsOf: logURL, encoding: .utf8) else { return [] }
        var ids: Set<UUID> = []
        for line in rawLog.components(separatedBy: .newlines) where line.contains("[Download] delete-record") {
            if let id = UUID(uuidString: tokenValue(in: line, key: "id")) {
                ids.insert(id)
            }
        }
        return ids
    }

    private static func tubeCatchLogURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("TubeCatch", isDirectory: true)
            .appendingPathComponent("TubeCatch.log")
    }

    private func makeRecoveredTask(_ record: (id: UUID, title: String, outputFolder: URL, status: DownloadStatus, date: Date)) -> DownloadTaskItem {
        let platform = platformFromOutputPath(record.outputFolder.path)
        let keyword = keywordFromOutputPath(record.outputFolder.path) ?? platform.defaultKeyword
        let baseFileName = FolderPlanner.sanitizedName(record.title)
        var task = DownloadTaskItem(
            id: record.id,
            platform: platform,
            title: record.title,
            sourceURL: record.outputFolder,
            keyword: keyword,
            outputFolder: record.outputFolder,
            baseFileName: baseFileName,
            options: DownloadOptions()
        )
        task.status = record.status
        let isCompleted = record.status == .completed || record.status == .completedWithWarning
        task.progress = isCompleted ? 1 : 0
        task.speedText = isCompleted ? "完成" : "已取消"
        task.etaText = isCompleted ? "00:00" : "已取消"
        task.sizeText = isCompleted ? "已完成" : "已取消"
        task.errorMessage = record.status == .cancelled ? "用户取消" : nil
        task.statusMessage = isCompleted ? "下载完成" : "已取消"
        task.commandLog = "从 TubeCatch 日志恢复下载记录。"
        task.createdAt = record.date
        task.statusStartedAt = record.date
        task.completedAt = record.date
        return task
    }

    private func tokenValue(in line: String, key: String) -> String {
        guard let range = line.range(of: "\(key)=") else { return "" }
        let suffix = line[range.upperBound...]
        return suffix.split(separator: " ").first.map(String.init) ?? ""
    }

    private func quotedValue(in line: String, key: String) -> String? {
        guard let keyRange = line.range(of: "\(key)=\"") else { return nil }
        let valueStart = keyRange.upperBound
        guard let valueEnd = line[valueStart...].firstIndex(of: "\"") else { return nil }
        return String(line[valueStart..<valueEnd])
    }

    private func statusFromLogResult(_ result: String) -> DownloadStatus? {
        switch result {
        case "completed":
            return .completed
        case "completedWithWarning":
            return .completedWithWarning
        case "cancelled":
            return .cancelled
        default:
            return nil
        }
    }

    private func platformFromOutputPath(_ path: String) -> PlatformType {
        if path.contains("/Bilibili/") { return .bilibili }
        if path.contains("/Douyin/") { return .douyin }
        if path.contains("/Instagram/") { return .instagram }
        if path.contains("/TikTok/") { return .tiktok }
        return .youtube
    }

    private func keywordFromOutputPath(_ path: String) -> String? {
        let components = path.split(separator: "/").map(String.init)
        guard let platformIndex = components.firstIndex(where: { PlatformType.allCases.map(\.folderName).contains($0) }),
              components.indices.contains(platformIndex + 1) else {
            return nil
        }
        return components[platformIndex + 1]
    }

    func setVideo(_ id: VideoItem.ID, selected: Bool) {
        guard let video = searchResults.first(where: { $0.id == id }),
              video.isSelectableForDownload else {
            selectedVideoIDs.remove(id)
            return
        }

        if selected {
            selectedVideoIDs.insert(id)
        } else {
            selectedVideoIDs.remove(id)
        }
    }

    func isVideoSelected(_ video: VideoItem) -> Bool {
        video.isSelectableForDownload && selectedVideoIDs.contains(video.id)
    }

    func selectAllVisible() {
        selectedVideoIDs.subtract(unselectableVisibleVideoIDs)
        selectedVideoIDs.formUnion(selectableVisibleVideoIDs)
    }

    func invertVisibleSelection() {
        selectedVideoIDs.subtract(unselectableVisibleVideoIDs)

        for id in selectableVisibleVideoIDs {
            if selectedVideoIDs.contains(id) {
                selectedVideoIDs.remove(id)
            } else {
                selectedVideoIDs.insert(id)
            }
        }
    }

    func isDownloadTaskSelected(_ task: DownloadTaskItem) -> Bool {
        selectedDownloadTaskIDs.contains(task.id)
    }

    func toggleDownloadTaskSelection(_ task: DownloadTaskItem) {
        if selectedDownloadTaskIDs.contains(task.id) {
            selectedDownloadTaskIDs.remove(task.id)
        } else {
            selectedDownloadTaskIDs.insert(task.id)
        }
    }

    func setDownloadTaskSelection(_ task: DownloadTaskItem, isSelected: Bool) {
        if isSelected {
            selectedDownloadTaskIDs.insert(task.id)
        } else {
            selectedDownloadTaskIDs.remove(task.id)
        }
    }

    func selectAllDownloadTasks() {
        selectedDownloadTaskIDs = downloadTaskIDs
    }

    func clearDownloadTaskSelection() {
        selectedDownloadTaskIDs = []
    }

    func enqueueSelectedVideos() {
        guard canEnqueueSelection else { return }
        let keyword = currentResultKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? selectedPlatform.defaultKeyword
            : currentResultKeyword
        let selectedVideos = visibleVideos.filter { selectedVideoIDs.contains($0.id) && $0.isSelectableForDownload }
        if selectedPlatform == .douyin {
            let pending = selectedVideos.filter { !hasActiveDownload(for: $0) }
            if usesDouyinChromeDownload {
                logger.info("[Douyin] enqueue-click phase=enqueue-click selectedCount=\(selectedVideos.count)")
                enqueueVideos(selectedVideos, keyword: keyword, viaDouyinChrome: true)
                return
            }
            if !pending.isEmpty {
                validateDouyinAuth(
                    with: pending.map(\.url),
                    importFromBrowser: douyinSelectionNeedsLogin,
                    successNotice: "抖音验证通过。"
                ) {
                    self.enqueueVideos(selectedVideos, keyword: keyword)
                }
                return
            }
        }
        enqueueVideos(selectedVideos, keyword: keyword)
    }

    func enqueueAuthorVideos(_ videos: [VideoItem], author: String) {
        enqueueVideos(videos.filter { $0.platform == .douyin && !$0.isAlreadyDownloaded },
                      keyword: "作者-\(author)", viaDouyinChrome: true)
    }

    // Authentication blocks only Chrome tasks; ordinary per-video failures never block the batch.
    func confirmDouyinChromeLogin() {
        douyinChromeVerified = true
        douyinChromeNeedsLogin = false
        for index in downloadTasks.indices where downloadTasks[index].options.usesDouyinChromeDownload {
            if chromeAuthFailedIDs.contains(downloadTasks[index].id), downloadTasks[index].status == .failed {
                downloadTasks[index].status = .queued
                downloadTasks[index].errorMessage = nil
            }
            if downloadTasks[index].status == .queued { downloadTasks[index].statusMessage = nil }
        }
        chromeAuthFailedIDs.removeAll()
        persistDownloadHistory()
        scheduleDownloads()
    }

    private func requireDouyinChromeLogin(taskID: UUID) {
        douyinChromeVerified = false
        douyinChromeNeedsLogin = true
        chromeAuthFailedIDs.insert(taskID)
        for index in downloadTasks.indices where downloadTasks[index].options.usesDouyinChromeDownload
            && downloadTasks[index].status == .queued {
            downloadTasks[index].statusMessage = "等待抖音登录，登录成功后继续。"
        }
    }

    private func hasActiveDownload(for video: VideoItem) -> Bool {
        downloadTasks.contains {
            $0.status.canCancel
                && $0.platform == video.platform
                && ($0.videoID == video.id || $0.sourceURL == video.url)
        }
    }

    private func enqueueVideos(_ selectedVideos: [VideoItem], keyword: String, viaDouyinChrome: Bool = false) {
        let enqueueStarted = ProcessInfo.processInfo.systemUptime
        if viaDouyinChrome { logger.info("[Douyin] enqueue-start phase=enqueue-start") }
        var addedCount = 0
        var skippedDuplicateCount = 0
        let active = downloadTasks.filter { $0.status.canCancel }
        var activeVideoIDs = Set(active.compactMap { task in task.videoID.map { "\(task.platform.rawValue):\($0)" } })
        var activeURLs = Set(active.map { "\($0.platform.rawValue):\($0.sourceURL.absoluteString)" })
        var additions: [DownloadTaskItem] = []

        for video in selectedVideos {
            let videoKey = "\(video.platform.rawValue):\(video.id)"
            let urlKey = "\(video.platform.rawValue):\(video.url.absoluteString)"
            if activeVideoIDs.contains(videoKey) || activeURLs.contains(urlKey) {
                skippedDuplicateCount += 1
                continue
            }

            do {
                let plan: FolderPlan
                if video.platform == .douyin, viaDouyinChrome {
                    plan = FolderPlanner.planDouyinFolder(rootURL: downloadRootURL, title: video.title, videoID: video.id)
                } else {
                    plan = try folderPlanner.prepareFolder(platform: video.platform, keyword: keyword, title: video.title, videoID: video.id)
                }
                var options = downloadOptions
                options.exportMP4 = true
                options.youtubeAuthSettings = youtubeAuthSettings
                options.douyinAuthSettings = douyinAuthSettings
                options.socialVideoAuthSettings = socialVideo.requestSettings(for: video.platform)
                options.usesDouyinChromeDownload = video.platform == .douyin && viaDouyinChrome
                if video.platform != .youtube {
                    if video.platform == .douyin {
                        options.exportMP3 = false
                    }
                    options.subtitleSettings.isEnabled = false
                    options.youtubeAuthSettings = YouTubeAuthSettings()
                    if video.platform != .douyin {
                        options.douyinAuthSettings = DouyinAuthSettings()
                    }
                }
                let task = DownloadTaskItem(
                    platform: video.platform,
                    videoID: video.id,
                    title: video.title,
                    sourceURL: video.url,
                    keyword: keyword,
                    outputFolder: plan.videoFolder,
                    baseFileName: plan.baseFileName,
                    options: options
                )
                additions.append(task)
                activeVideoIDs.insert(videoKey)
                activeURLs.insert(urlKey)
                if viaDouyinChrome {
                    logger.info(DouyinDownloadDiagnostic(task: task, phase: "task-created",
                        elapsed: ProcessInfo.processInfo.systemUptime - enqueueStarted).logLine)
                }
                if video.platform == .douyin {
                    logger.info("[Douyin] download queued id=\(task.id.uuidString) videoID=\(video.id) title=\"\(video.title)\"")
                }
                addedCount += 1
            } catch {
                logger.info("[Download] enqueue-error title=\"\(video.title)\" error=\"\(error.localizedDescription)\"")
                notice = "创建文件夹失败：\(error.localizedDescription)"
            }
        }

        if addedCount > 0 {
            // Author batches may contain thousands of posts: publish one array mutation, not one per item.
            downloadTasks.append(contentsOf: additions)
            selectedSection = .downloads
            let duplicateMessage = skippedDuplicateCount > 0 ? " 已跳过 \(skippedDuplicateCount) 个重复任务。" : ""
            let subtitleMessage = selectedPlatform == .youtube && downloadOptions.subtitleSettings.isEnabled
                ? " 字幕稳定模式已开启，带字幕任务将逐个下载。"
                : ""
            notice = (viaDouyinChrome ? nil : ffmpegWarningText) ?? "已加入 \(addedCount) 个下载任务。\(duplicateMessage)\(subtitleMessage)"
            isQueuePaused = false
            persistDownloadHistory()
            if viaDouyinChrome {
                logger.info("[Douyin] enqueue-completed phase=enqueue-completed elapsedMs=\(Int((ProcessInfo.processInfo.systemUptime - enqueueStarted) * 1000)) taskCount=\(addedCount)")
            }
            scheduleDownloads()
        } else if skippedDuplicateCount > 0 {
            notice = "已跳过 \(skippedDuplicateCount) 个正在队列中的重复任务。"
        }
    }

    func startNextDownload() {
        resumeDownloads()
    }

    func pauseAllDownloads() {
        isQueuePaused = true
        notice = "已暂停启动新任务，正在下载的任务会继续完成。"
    }

    func resumeDownloads() {
        isQueuePaused = false
        notice = "继续下载队列。"
        scheduleDownloads()
    }

    func retryFailedDownloads() {
        var retried = 0
        for index in downloadTasks.indices where downloadTasks[index].status == .failed {
            retryWakeupTasks.removeValue(forKey: downloadTasks[index].id)?.cancel()
            downloadTasks[index].status = .queued
            downloadTasks[index].progress = 0
            downloadTasks[index].speedText = "等待"
            downloadTasks[index].etaText = "等待"
            downloadTasks[index].downloadedBytes = nil
            downloadTasks[index].totalBytes = nil
            downloadTasks[index].sizeText = "等待"
            downloadTasks[index].errorMessage = nil
            downloadTasks[index].statusMessage = nil
            downloadTasks[index].processWarningMessage = nil
            downloadTasks[index].statusStartedAt = Date()
            downloadTasks[index].lastProcessOutputAt = nil
            downloadTasks[index].automaticRetryCount = 0
            downloadTasks[index].retryAfter = nil
            downloadTasks[index].retryCount += 1
            downloadTasks[index].options.youtubeAuthSettings = downloadTasks[index].platform == .youtube ? youtubeAuthSettings : YouTubeAuthSettings()
            downloadTasks[index].options.douyinAuthSettings = downloadTasks[index].platform == .douyin ? douyinAuthSettings : DouyinAuthSettings()
            downloadTasks[index].options.socialVideoAuthSettings = socialVideo.requestSettings(for: downloadTasks[index].platform)
            resetSubtitleStateForNewDownload(at: index)
            retried += 1
        }
        if retried > 0 {
            isQueuePaused = false
            notice = "已重试 \(retried) 个失败任务。"
            persistDownloadHistory()
            scheduleDownloads()
        }
    }

    private func scheduleDownloads() {
        guard !isQueuePaused, !isShuttingDown else {
            updateDownloadActivity()
            return
        }

        while activeDownloadIDs.count < effectiveMaxConcurrentDownloads,
              let task = downloadTasks.first(where: { isReadyToStart($0) }) {
            startDownload(taskID: task.id)
        }

        updateDownloadActivity()
    }

    private func startDownload(taskID: DownloadTaskItem.ID) {
        guard let index = downloadTasks.firstIndex(where: { $0.id == taskID }),
              isReadyToStart(downloadTasks[index]) else { return }

        activeDownloadIDs.insert(taskID)
        activeDownloadPlatforms[taskID] = downloadTasks[index].platform
        updateDownloadActivity()

        downloadTasks[index].status = .preparing
        downloadTasks[index].retryAfter = nil
        downloadTasks[index].progress = 0
        downloadTasks[index].speedText = "准备中"
        downloadTasks[index].etaText = "估算中"
        downloadTasks[index].downloadedBytes = nil
        downloadTasks[index].totalBytes = nil
        downloadTasks[index].sizeText = "等待"
        downloadTasks[index].errorMessage = nil
        downloadTasks[index].statusMessage = downloadTasks[index].options.usesDouyinChromeDownload ? "正在获取视频播放地址..." : "正在获取视频信息..."
        downloadTasks[index].processWarningMessage = nil
        downloadTasks[index].options.youtubeAuthSettings = downloadTasks[index].platform == .youtube ? youtubeAuthSettings : YouTubeAuthSettings()
        downloadTasks[index].options.douyinAuthSettings = downloadTasks[index].platform == .douyin ? douyinAuthSettings : DouyinAuthSettings()
        // Never promote an already queued guest download to an authenticated request.
        if downloadTasks[index].platform != .tiktok || downloadTasks[index].options.socialVideoAuthSettings != nil {
            downloadTasks[index].options.socialVideoAuthSettings = socialVideo.requestSettings(for: downloadTasks[index].platform)
        }
        resetSubtitleStateForNewDownload(at: index)
        let startedAt = Date()
        downloadTasks[index].startedAt = startedAt
        downloadTasks[index].statusStartedAt = startedAt
        downloadTasks[index].lastProcessOutputAt = nil
        let task = downloadTasks[index]
        if task.options.usesDouyinChromeDownload {
            logger.info(DouyinDownloadDiagnostic(task: task, phase: "task-preparing", elapsed: Date().timeIntervalSince(task.createdAt)).logLine)
        }
        persistDownloadHistory()
        startPreparationMonitor(for: task.id)

        logger.info("[Download] start id=\(task.id.uuidString) title=\"\(task.title)\" output=\"\(task.outputFolder.path)\"")
        let logger = logger
        let worker = Task {
            defer {
                stopPreparationMonitor(for: task.id)
                runningDownloadTasks[task.id] = nil
                activeDownloadIDs.remove(task.id)
                activeDownloadPlatforms[task.id] = nil
                updateDownloadActivity()
                if performsStartupChecks && !isShuttingDown { refreshToolStatus() }
                scheduleDownloads()
            }

            do {
                let result: DownloadResult
                if task.platform == .douyin, task.options.usesDouyinChromeDownload {
                    result = try await chromeDownloader.download(task: task, onProgress: { progress in
                        await self.applyDownloadProgress(progress, taskID: task.id)
                    }, onDiagnostic: { event in logger.info(event.logLine) })
                } else if let otherDownloader {
                    result = try await otherDownloader(task)
                } else {
                    result = try await downloadService.download(
                        task: task,
                        toolStatus: toolStatus,
                        onProgress: { progress in
                            await self.applyDownloadProgress(progress, taskID: task.id)
                        },
                        onProcessOutput: {
                            await self.noteDownloadProcessOutput(taskID: task.id)
                        }
                    )
                }
                try Task.checkCancellation()
                if let finishedIndex = downloadTasks.firstIndex(where: { $0.id == task.id }) {
                    guard downloadTasks[finishedIndex].status != .cancelled else {
                        logger.info("[Download] cancelled-after-process id=\(task.id.uuidString) title=\"\(task.title)\"")
                        return
                    }
                    let hasSubtitleWarning = result.subtitleStatus.isFailure
                    if task.options.usesDouyinChromeDownload {
                        downloadTasks[finishedIndex].outputFolder = result.outputFolder
                        douyinAuthor.markDownloaded(task.videoID)
                    }
                    downloadTasks[finishedIndex].status = (result.cleanupWarning == nil && !hasSubtitleWarning) ? .completed : .completedWithWarning
                    downloadTasks[finishedIndex].progress = 1
                    downloadTasks[finishedIndex].speedText = "完成"
                    downloadTasks[finishedIndex].etaText = "00:00"
                    downloadTasks[finishedIndex].commandLog = mergedLog(downloadTasks[finishedIndex].commandLog, result.commandLog)
                    downloadTasks[finishedIndex].completedAt = Date()
                    downloadTasks[finishedIndex].statusStartedAt = Date()
                    downloadTasks[finishedIndex].statusMessage = completionStatusMessage(for: result)
                    downloadTasks[finishedIndex].processWarningMessage = nil
                    downloadTasks[finishedIndex].retryAfter = nil
                    downloadTasks[finishedIndex].subtitleStatus = result.subtitleStatus
                    downloadTasks[finishedIndex].subtitleFiles = result.subtitleFiles
                    downloadTasks[finishedIndex].subtitleRetryAfter = result.subtitleRetryAfter
                    downloadTasks[finishedIndex].subtitleFailureReason = result.subtitleFailureReason
                    persistDownloadHistory()
                }
                let resultLabel = (result.cleanupWarning == nil && !result.subtitleStatus.isFailure) ? "completed" : "completedWithWarning"
                logger.info("[Download] end id=\(task.id.uuidString) title=\"\(task.title)\" result=\(resultLabel)")
                notice = result.cleanupWarning ?? (result.subtitleStatus.isFailure ? "视频已完成，字幕未能下载：\(task.title)" : "已完成：\(task.title)")
            } catch {
                if let failedIndex = downloadTasks.firstIndex(where: { $0.id == task.id }) {
                    if Task.isCancelled || isCancellationError(error) || downloadTasks[failedIndex].status == .cancelled {
                        markCancelled(at: failedIndex, task: task, error: error)
                        return
                    }

                    appendErrorLog(error, to: failedIndex)
                    if task.options.usesDouyinChromeDownload, error as? DouyinChromeError == .loginRequired {
                        requireDouyinChromeLogin(taskID: task.id)
                    }

                    if shouldAutoRetry(downloadTasks[failedIndex], after: error) {
                        let retryAt = Date().addingTimeInterval(automaticRetryDelaySeconds)
                        downloadTasks[failedIndex].status = .queued
                        downloadTasks[failedIndex].speedText = task.options.usesDouyinChromeDownload ? "连接中断，稍后重试" : "连接中断，5 秒后续传"
                        downloadTasks[failedIndex].etaText = "等待重试"
                        downloadTasks[failedIndex].errorMessage = nil
                        downloadTasks[failedIndex].statusMessage = task.options.usesDouyinChromeDownload ? "连接中断，稍后重新尝试下载。" : "等待自动续传..."
                        downloadTasks[failedIndex].processWarningMessage = nil
                        downloadTasks[failedIndex].statusStartedAt = Date()
                        downloadTasks[failedIndex].lastProcessOutputAt = nil
                        downloadTasks[failedIndex].automaticRetryCount += 1
                        downloadTasks[failedIndex].retryAfter = retryAt
                        appendLog("自动重试 \(downloadTasks[failedIndex].automaticRetryCount)/\(maxAutomaticRetries)：" + DownloadRetryPolicy.retryMessage(chrome: task.options.usesDouyinChromeDownload, automatic: true), to: failedIndex)
                        scheduleRetryWakeup(for: task.id)
                        notice = task.options.usesDouyinChromeDownload ? "连接中断，稍后重新尝试下载：\(task.title)" : "连接中断，5 秒后自动续传：\(task.title)"
                        persistDownloadHistory()
                    } else {
                        let message = displayErrorMessage(for: error)
                        let authRetryAfter = youtubeAuthRetryAfter(for: error)
                        downloadTasks[failedIndex].status = .failed
                        downloadTasks[failedIndex].progress = 0
                        downloadTasks[failedIndex].speedText = "失败"
                        downloadTasks[failedIndex].etaText = "失败"
                        downloadTasks[failedIndex].errorMessage = message
                        downloadTasks[failedIndex].statusMessage = authRetryAfter == nil ? nil : "YouTube 要求确认不是机器人"
                        downloadTasks[failedIndex].processWarningMessage = nil
                        downloadTasks[failedIndex].statusStartedAt = Date()
                        downloadTasks[failedIndex].retryAfter = authRetryAfter
                        if downloadTasks[failedIndex].options.subtitleSettings.isEnabled {
                            downloadTasks[failedIndex].subtitleStatus = .failed(reason: "视频下载失败，未下载字幕")
                            downloadTasks[failedIndex].subtitleFailureReason = "视频下载失败，未下载字幕"
                            downloadTasks[failedIndex].subtitleRetryAfter = nil
                        }
                        if let authRetryAfter {
                            appendLog("[YouTubeAuth] retryAfter=\(ISO8601DateFormatter().string(from: authRetryAfter))", to: failedIndex)
                        }
                        logger.info("[Download] error id=\(task.id.uuidString) title=\"\(task.title)\" message=\"\(message)\"")
                        notice = "下载失败：\(message)"
                        persistDownloadHistory()
                    }
                }
            }
        }
        runningDownloadTasks[taskID] = worker
    }

    func retry(_ task: DownloadTaskItem) {
        retryWakeupTasks.removeValue(forKey: task.id)?.cancel()
        guard let index = downloadTasks.firstIndex(where: { $0.id == task.id }) else { return }
        downloadTasks[index].status = .queued
        downloadTasks[index].progress = 0
        downloadTasks[index].speedText = "等待"
        downloadTasks[index].etaText = "等待"
        downloadTasks[index].downloadedBytes = nil
        downloadTasks[index].totalBytes = nil
        downloadTasks[index].sizeText = "等待"
        downloadTasks[index].retryCount += 1
        downloadTasks[index].automaticRetryCount = 0
        downloadTasks[index].retryAfter = nil
        downloadTasks[index].errorMessage = nil
        downloadTasks[index].statusMessage = nil
        downloadTasks[index].processWarningMessage = nil
        downloadTasks[index].statusStartedAt = Date()
        downloadTasks[index].lastProcessOutputAt = nil
        downloadTasks[index].options.youtubeAuthSettings = downloadTasks[index].platform == .youtube ? youtubeAuthSettings : YouTubeAuthSettings()
        downloadTasks[index].options.douyinAuthSettings = downloadTasks[index].platform == .douyin ? douyinAuthSettings : DouyinAuthSettings()
        downloadTasks[index].options.socialVideoAuthSettings = socialVideo.requestSettings(for: downloadTasks[index].platform)
        resetSubtitleStateForNewDownload(at: index)
        appendLog(DownloadRetryPolicy.retryMessage(chrome: task.options.usesDouyinChromeDownload, automatic: false), to: index)
        isQueuePaused = false
        persistDownloadHistory()
        scheduleDownloads()
    }

    func retryLater(_ task: DownloadTaskItem) {
        if let retryAfter = task.retryAfter, retryAfter > Date() {
            notice = "该任务刚被 YouTube 验证限制，请稍后再试。"
            return
        }
        if let retryAfter = task.subtitleRetryAfter, retryAfter > Date() {
            notice = "该字幕刚被平台限制，请稍后再试。"
            return
        }

        if task.hasMP4, task.subtitleStatus.isFailure {
            refillSubtitle(task)
        } else {
            retry(task)
        }
    }

    func refillFailedSubtitles() {
        guard !isRefillingSubtitles else {
            notice = "正在补齐失败字幕。"
            return
        }

        let candidates = downloadTasks.filter(isSubtitleRefillCandidate)
        guard !candidates.isEmpty else {
            notice = "没有需要补齐的失败字幕。"
            return
        }

        let now = Date()
        let eligibleTasks = candidates.filter { task in
            guard let retryAfter = task.subtitleRetryAfter else { return true }
            return retryAfter <= now
        }

        guard !eligibleTasks.isEmpty else {
            notice = "该字幕刚被平台限流，请稍后再试。"
            return
        }

        isRefillingSubtitles = true
        notice = "正在补齐 \(eligibleTasks.count) 个失败字幕。"
        runSubtitleRefill(eligibleTasks)
    }

    func refillSubtitle(_ task: DownloadTaskItem) {
        guard !isRefillingSubtitles else {
            notice = "正在补齐失败字幕。"
            return
        }
        guard isSubtitleRefillCandidate(task) else {
            notice = "当前任务没有可补齐的失败字幕。"
            return
        }
        if let retryAfter = task.subtitleRetryAfter, retryAfter > Date() {
            notice = "该字幕刚被平台限流，请稍后再试。"
            return
        }
        isRefillingSubtitles = true
        notice = "正在补齐字幕：\(task.title)"
        runSubtitleRefill([task])
    }

    private func runSubtitleRefill(_ eligibleTasks: [DownloadTaskItem]) {
        subtitleRefillTask = Task {
            defer { subtitleRefillTask = nil; isRefillingSubtitles = false }
            var successCount = 0
            var failedCount = 0

            for task in eligibleTasks {
                guard !Task.isCancelled, !isShuttingDown else { break }
                guard let index = downloadTasks.firstIndex(where: { $0.id == task.id }),
                      isSubtitleRefillCandidate(downloadTasks[index]) else {
                    continue
                }

                downloadTasks[index].subtitleStatus = .downloading
                downloadTasks[index].subtitleRetryAfter = nil
                downloadTasks[index].subtitleFailureReason = nil
                downloadTasks[index].statusMessage = "正在补齐字幕..."
                appendLog("用户手动补齐失败字幕。", to: index)
                persistDownloadHistory()

                do {
                    downloadTasks[index].options.youtubeAuthSettings = downloadTasks[index].platform == .youtube ? youtubeAuthSettings : YouTubeAuthSettings()
                    let currentTask = downloadTasks[index]
                    let outcome = try await downloadService.downloadSubtitles(
                        task: currentTask,
                        toolStatus: toolStatus,
                        onProcessOutput: {
                            await self.noteDownloadProcessOutput(taskID: currentTask.id)
                        }
                    )

                    guard let updatedIndex = downloadTasks.firstIndex(where: { $0.id == currentTask.id }) else { continue }
                    downloadTasks[updatedIndex].subtitleStatus = outcome.status
                    downloadTasks[updatedIndex].subtitleFiles = outcome.files
                    downloadTasks[updatedIndex].subtitleRetryAfter = outcome.retryAfter
                    downloadTasks[updatedIndex].subtitleFailureReason = outcome.failureReason
                    appendLog(outcome.logLines.joined(separator: "\n\n"), to: updatedIndex)

                    if outcome.status.isFailure {
                        failedCount += 1
                        downloadTasks[updatedIndex].status = .completedWithWarning
                        downloadTasks[updatedIndex].statusMessage = "视频已完成，字幕未能下载。"
                    } else {
                        successCount += 1
                        downloadTasks[updatedIndex].status = .completed
                        downloadTasks[updatedIndex].statusMessage = subtitleRefillSuccessMessage(for: outcome.status)
                    }
                    downloadTasks[updatedIndex].statusStartedAt = Date()
                    persistDownloadHistory()
                } catch {
                    if Task.isCancelled || isCancellationError(error) { break }
                    guard let failedIndex = downloadTasks.firstIndex(where: { $0.id == task.id }) else { continue }
                    failedCount += 1
                    let message = displayErrorMessage(for: error)
                    downloadTasks[failedIndex].subtitleStatus = .failed(reason: message)
                    downloadTasks[failedIndex].subtitleFailureReason = message
                    downloadTasks[failedIndex].subtitleRetryAfter = youtubeAuthRetryAfter(for: error)
                    downloadTasks[failedIndex].status = .completedWithWarning
                    downloadTasks[failedIndex].statusMessage = "视频已完成，字幕未能下载。"
                    appendErrorLog(error, to: failedIndex)
                    persistDownloadHistory()
                }
            }

            isRefillingSubtitles = false
            notice = "字幕补齐完成：成功 \(successCount)，失败 \(failedCount)。"
        }
    }

    func cancel(_ task: DownloadTaskItem) {
        cancelDownloadTasks(withIDs: [task.id], noticeText: "已取消：\(task.title)")
    }

    func cancelSelectedDownloads() {
        let count = selectedCancellableDownloadCount
        cancelDownloadTasks(
            withIDs: selectedDownloadTaskIDs,
            noticeText: "已取消选中的 \(count) 个任务。"
        )
    }

    func cancelAllDownloads() {
        let cancellableIDs = Set(downloadTasks.filter { $0.status.canCancel }.map(\.id))
        cancelDownloadTasks(
            withIDs: cancellableIDs,
            noticeText: "已取消全部 \(cancellableIDs.count) 个可取消任务。"
        )
    }

    func deleteDownloadRecord(_ task: DownloadTaskItem) {
        deleteDownloadRecords(withIDs: [task.id], noticeText: "已删除记录：\(task.title)")
    }

    func deleteSelectedDownloadRecords() {
        let count = selectedDownloadCount
        deleteDownloadRecords(
            withIDs: selectedDownloadTaskIDs,
            noticeText: "已删除选中的 \(count) 条记录。"
        )
    }

    func deleteAllDownloadRecords() {
        let ids = downloadTaskIDs
        deleteDownloadRecords(
            withIDs: ids,
            noticeText: "已删除全部 \(ids.count) 条记录。"
        )
    }

    func openFolder(_ task: DownloadTaskItem) {
        refreshDownloadFileStates()
        guard FileManager.default.fileExists(atPath: task.outputFolder.path) else {
            notice = "文件夹已删除或不可访问：\(task.title)"
            return
        }
        NSWorkspace.shared.open(task.outputFolder)
    }

    private func cancelDownloadTasks(withIDs ids: Set<DownloadTaskItem.ID>, noticeText: String) {
        let cancellableIDs = ids.intersection(Set(downloadTasks.filter { $0.status.canCancel }.map(\.id)))
        guard !cancellableIDs.isEmpty else {
            notice = "没有可取消的任务。"
            return
        }

        for taskID in cancellableIDs {
            guard let index = downloadTasks.firstIndex(where: { $0.id == taskID }),
                  downloadTasks[index].status.canCancel else { continue }
            let task = downloadTasks[index]
            retryWakeupTasks.removeValue(forKey: task.id)?.cancel()
            chromeAuthFailedIDs.remove(task.id)
            downloadTasks[index].status = .cancelled
            downloadTasks[index].speedText = "已取消"
            downloadTasks[index].etaText = "已取消"
            downloadTasks[index].errorMessage = "用户取消"
            downloadTasks[index].statusMessage = "已取消"
            downloadTasks[index].processWarningMessage = nil
            downloadTasks[index].statusStartedAt = Date()
            downloadTasks[index].retryAfter = nil
            appendLog("用户取消下载。", to: index)
            logger.info("[Download] cancel id=\(task.id.uuidString) title=\"\(task.title)\"")

            if activeDownloadIDs.contains(task.id) {
                runningDownloadTasks[task.id]?.cancel()
                downloadService.cancel(taskID: task.id)
            }
        }

        notice = noticeText
        persistDownloadHistory()
        scheduleDownloads()
    }

    private func deleteDownloadRecords(withIDs ids: Set<DownloadTaskItem.ID>, noticeText: String) {
        let existingIDs = ids.intersection(downloadTaskIDs)
        guard !existingIDs.isEmpty else {
            notice = "没有可删除的记录。"
            return
        }

        let removedTasks = downloadTasks.filter { existingIDs.contains($0.id) }
        downloadHistoryStore.markDeletedRecordIDs(existingIDs)
        for task in removedTasks where task.status.canCancel {
            runningDownloadTasks[task.id]?.cancel()
            // Keep the slot until the cancelled worker has released its page/transfer.
            downloadService.cancel(taskID: task.id)
            stopPreparationMonitor(for: task.id)
        }

        for id in existingIDs { retryWakeupTasks.removeValue(forKey: id)?.cancel() }
        chromeAuthFailedIDs.subtract(existingIDs)
        downloadTasks.removeAll { existingIDs.contains($0.id) }
        selectedDownloadTaskIDs.subtract(existingIDs)
        updateDownloadActivity()
        persistDownloadHistory()
        scheduleDownloads()
        notice = noticeText

        for task in removedTasks {
            logger.info("[Download] delete-record id=\(task.id.uuidString) title=\"\(task.title)\" status=\(task.status.rawValue)")
        }
    }

    private func updateDownloadActivity() {
        isDownloading = !activeDownloadIDs.isEmpty
    }

    private func applyDownloadProgress(_ progress: DownloadProgressUpdate, taskID: DownloadTaskItem.ID) {
        guard let index = downloadTasks.firstIndex(where: { $0.id == taskID }),
              downloadTasks[index].status.canCancel else { return }
        let previousStatus = downloadTasks[index].status
        downloadTasks[index].lastProcessOutputAt = Date()
        if downloadTasks[index].options.usesDouyinChromeDownload {
            douyinChromeVerified = true
            downloadTasks[index].totalBytes = progress.totalBytes
            downloadTasks[index].etaText = progress.etaText ?? "估算中"
            downloadTasks[index].speedText = progress.speedText ?? "估算中"
        }

        if progress.status == "verifyingFinalFile" {
            downloadTasks[index].status = .verifyingFinalFile
            downloadTasks[index].statusMessage = "正在验证最终文件..."
            downloadTasks[index].processWarningMessage = nil
            stopPreparationMonitor(for: taskID)
        } else if progress.status == "cleaningTempFiles" {
            downloadTasks[index].status = .cleaningTempFiles
            downloadTasks[index].statusMessage = "正在清理临时文件..."
            downloadTasks[index].processWarningMessage = nil
            stopPreparationMonitor(for: taskID)
        } else if progress.status == "downloadingSubtitles" {
            downloadTasks[index].status = .postProcessing
            downloadTasks[index].subtitleStatus = .downloading
            downloadTasks[index].statusMessage = "正在下载字幕..."
            downloadTasks[index].processWarningMessage = nil
            stopPreparationMonitor(for: taskID)
        } else if ["postProcessing", "merging", "extractAudio"].contains(progress.status ?? "") {
            downloadTasks[index].status = .postProcessing
            downloadTasks[index].statusMessage = progress.status == "extractAudio" ? "正在导出 MP3..." : "正在合并视频..."
            downloadTasks[index].processWarningMessage = nil
            stopPreparationMonitor(for: taskID)
        } else if ![.postProcessing, .verifyingFinalFile, .cleaningTempFiles].contains(downloadTasks[index].status) {
            downloadTasks[index].status = .downloading
            downloadTasks[index].statusMessage = nil
            downloadTasks[index].processWarningMessage = nil
            stopPreparationMonitor(for: taskID)
        }

        if previousStatus != downloadTasks[index].status {
            downloadTasks[index].statusStartedAt = Date()
            persistDownloadHistory()
        }

        if let fraction = progress.progress {
            let clamped = min(max(fraction, 0), downloadTasks[index].options.usesDouyinChromeDownload ? 1 : 0.99)
            downloadTasks[index].progress = max(downloadTasks[index].progress, clamped)
        }
        if let speedText = progress.speedText {
            downloadTasks[index].speedText = speedText
        }
        if let etaText = progress.etaText {
            downloadTasks[index].etaText = etaText
        }
        if let downloadedBytes = progress.downloadedBytes {
            downloadTasks[index].downloadedBytes = downloadedBytes
        }
        if let totalBytes = progress.totalBytes {
            downloadTasks[index].totalBytes = totalBytes
        }
        if let sizeText = progress.sizeText {
            downloadTasks[index].sizeText = sizeText
        }
    }

    private func noteDownloadProcessOutput(taskID: DownloadTaskItem.ID) {
        guard let index = downloadTasks.firstIndex(where: { $0.id == taskID }),
              downloadTasks[index].status.canCancel else { return }
        downloadTasks[index].lastProcessOutputAt = Date()
    }

    private func startPreparationMonitor(for taskID: DownloadTaskItem.ID) {
        stopPreparationMonitor(for: taskID)
        preparationMonitorTasks[taskID] = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                guard let self else { return }
                guard let index = self.downloadTasks.firstIndex(where: { $0.id == taskID }),
                      self.downloadTasks[index].status == .preparing else {
                    return
                }

                let task = self.downloadTasks[index]
                let elapsed = Date().timeIntervalSince(task.statusStartedAt)
                let lastOutputAt = task.lastProcessOutputAt ?? task.statusStartedAt
                let silentDuration = Date().timeIntervalSince(lastOutputAt)

                if elapsed >= 15, task.processWarningMessage == nil {
                    self.downloadTasks[index].processWarningMessage = "正在准备下载，响应时间较长。"
                    self.persistDownloadHistory()
                }

                if silentDuration >= 60 {
                    let message = "正在准备下载，响应时间较长。请检查网络后重试。"
                    self.downloadTasks[index].processWarningMessage = message
                    self.appendLog("[Process] no-output-warning duration=\(Int(silentDuration))s", to: index)
                    logger.info("[Download] no-output-warning id=\(taskID.uuidString) duration=\(Int(silentDuration))s")
                    self.persistDownloadHistory()
                    return
                }
            }
        }
    }

    private func stopPreparationMonitor(for taskID: DownloadTaskItem.ID) {
        preparationMonitorTasks[taskID]?.cancel()
        preparationMonitorTasks[taskID] = nil
    }

    private func isReadyToStart(_ task: DownloadTaskItem) -> Bool {
        guard task.status == .queued, !activeDownloadIDs.contains(task.id) else { return false }
        if task.platform == .douyin, task.options.usesDouyinChromeDownload, douyinChromeNeedsLogin { return false }
        guard activeDownloadCount(for: task.platform) < platformDownloadLimit(for: task.platform) else {
            return false
        }
        guard let retryAfter = task.retryAfter else { return true }
        return retryAfter <= Date()
    }

    private func activeDownloadCount(for platform: PlatformType) -> Int {
        activeDownloadPlatforms.values.filter { $0 == platform }.count
    }

    private func platformDownloadLimit(for platform: PlatformType) -> Int {
        switch platform {
        case .douyin, .instagram, .tiktok:
            return 1
        case .youtube, .bilibili:
            return maxConcurrentDownloads
        }
    }

    private func isSubtitleRefillCandidate(_ task: DownloadTaskItem) -> Bool {
        task.platform == .youtube
            && task.options.subtitleSettings.isEnabled
            && task.hasMP4
            && !task.hasExistingSubtitleFiles
            && task.subtitleStatus.isFailure
    }

    private func resetSubtitleStateForNewDownload(at index: Int) {
        let task = downloadTasks[index]
        if task.platform == .youtube, task.options.subtitleSettings.isEnabled {
            downloadTasks[index].subtitleStatus = .pending
        } else {
            downloadTasks[index].subtitleStatus = .notRequested
        }
        downloadTasks[index].subtitleRetryAfter = nil
        downloadTasks[index].subtitleFailureReason = nil
        downloadTasks[index].subtitleFiles = []
    }

    private func completionStatusMessage(for result: DownloadResult) -> String {
        if result.subtitleStatus.isFailure {
            return "视频已完成，字幕未能下载。"
        }
        return result.cleanupWarning ?? "下载完成"
    }

    private func subtitleRefillSuccessMessage(for status: SubtitleStatus) -> String {
        switch status {
        case .downloaded:
            return "字幕已补齐"
        case .notFound:
            return "视频已完成，该视频没有可用字幕。"
        case .notRequested:
            return "没有请求字幕。"
        case .pending, .downloading, .failed:
            return "视频已完成，字幕状态已更新。"
        }
    }

    private func shouldAutoRetry(_ task: DownloadTaskItem, after error: Error) -> Bool {
        DownloadRetryPolicy.shouldRetry(error, attempt: task.automaticRetryCount, limit: maxAutomaticRetries)
    }

    private func youtubeAuthRetryAfter(for error: Error) -> Date? {
        guard let downloadError = error as? DownloadServiceError else { return nil }
        switch downloadError.category {
        case .youtubeBotCheckRequired, .youtubeCookieRequired, .youtubeCaptchaRequired, .youtubeAuthStateInvalid:
            return Date().addingTimeInterval(30 * 60)
        case .douyinInvalidURL, .douyinResolveFailed, .douyinMetadataFailed, .douyinVideoUnavailable, .douyinCookieRequired, .douyinBrowserCookiesReadFailed, .douyinCookiesRejected, .douyinPlatformRestricted, .douyinDownloadFailed, .network, .platform, .filePermission, .dependency, .ffmpegPostProcess, .cancelled, .unknown:
            return nil
        }
    }

    private func cancelCurrentSearch(noticeText: String = "已取消当前解析。", updateNotice: Bool) {
        currentSearchRequestID = UUID()
        currentSearchTask?.cancel()
        currentSearchTask = nil
        if let batchID = currentDouyinBatchID {
            douyinSearchService.cancel(batchID: batchID)
            currentDouyinBatchID = nil
        }
        isSearching = false
        if douyinAuthState == .checking {
            douyinAuthState = .notChecked
        }
        if updateNotice {
            notice = noticeText
        }
    }

    private func applyDouyinParseProgress(_ progress: DouyinBatchProgress, requestID: UUID) {
        guard isCurrentSearchRequest(requestID) else { return }
        notice = "已识别 \(progress.detectedURLCount) 个链接，正在解析 \(min(progress.currentIndex, max(progress.normalizedURLCount, 1))) / \(progress.normalizedURLCount) · 成功 \(progress.successCount) · 重复 \(progress.duplicateCount) · 失败 \(progress.failedCount)"
    }

    private func applyDouyinSearchResponse(
        _ response: SearchResponse,
        requestID: UUID,
        mergedWith existingResults: [VideoItem],
        searchStartedAt: Date,
        queryLabel: String,
        completionNoticePrefix: String?
    ) async {
        guard isCurrentSearchRequest(requestID) else { return }

        let mergedVideos = mergeDouyinVideos(existingResults, response.videos)
        let appliedResponse = SearchResponse(videos: mergedVideos)
        await applySearchResponse(appliedResponse, keyword: PlatformType.douyin.linkBatchKeyword, requestID: requestID)
        guard isCurrentSearchRequest(requestID) else { return }

        douyinLinkFailures = response.failedLinks
        if let latestURL = response.failedLinks.first?.url ?? mergedVideos.first?.originalURL ?? mergedVideos.first?.url {
            douyinLastValidationURL = latestURL
        }
        updateDouyinAuthState(for: response)

        let duration = Date().timeIntervalSince(searchStartedAt)
        let summary = response.batchSummary
        logSearch(
            "end",
            requestID: requestID,
            query: queryLabel,
            platform: .douyin,
            extra: "duration=\(String(format: "%.2fs", duration)) resultCount=\(mergedVideos.count) duplicates=\(summary?.duplicateCount ?? 0) failures=\(summary?.failedCount ?? 0) protectedFailures=\(douyinProtectedFailures.count)"
        )

        if mergedVideos.isEmpty {
            searchError = response.failedLinks.first?.message ?? SearchServiceError.douyinMetadataFailed.localizedDescription
            notice = completionNoticePrefix.map { "\($0)失败" } ?? "抖音链接解析失败"
        } else {
            searchError = nil
            if let summary {
                let protectedText = douyinProtectedFailures.isEmpty ? "" : " 其中 \(douyinProtectedFailures.count) 条需要浏览器验证。"
                if let completionNoticePrefix {
                    let recoveredCount = max(mergedVideos.count - existingResults.count, 0)
                    notice = "\(completionNoticePrefix)：新增 \(recoveredCount) 条，仍失败 \(summary.failedCount) 条。\((douyinProtectedFailures.isEmpty ? "" : "仍有 \(douyinProtectedFailures.count) 条需要验证。"))"
                } else {
                    notice = "共 \(summary.normalizedURLCount) 条，成功 \(summary.successCount)，重复 \(summary.duplicateCount)，失败 \(summary.failedCount)。\(protectedText)"
                }
            } else {
                notice = completionNoticePrefix == nil ? "已解析 \(searchResults.count) 条抖音视频链接。" : completionNoticePrefix!
            }
        }

        isSearching = false
    }

    private func mergeDouyinVideos(_ existing: [VideoItem], _ incoming: [VideoItem]) -> [VideoItem] {
        var merged: [VideoItem] = []
        var seenIDs: Set<String> = []
        for video in existing + incoming where seenIDs.insert(video.id).inserted {
            merged.append(video)
        }
        return merged
    }

    private func bestDouyinValidationURL() -> URL? {
        if let url = douyinProtectedFailures.first?.url {
            return url
        }
        if let url = DouyinSearchService.extractDouyinURLs(from: douyinLinksText).first {
            return url
        }
        if let url = douyinLastValidationURL {
            return url
        }
        if let url = searchResults.first(where: { $0.platform == .douyin })?.originalURL ?? searchResults.first(where: { $0.platform == .douyin })?.url {
            return url
        }
        if let url = downloadTasks.first(where: { $0.platform == .douyin })?.sourceURL {
            return url
        }
        return nil
    }

    private func refreshDouyinAuthFromBrowser(
        with url: URL,
        successNotice: String,
        onSuccess: (() -> Void)? = nil
    ) {
        validateDouyinAuth(with: [url], importFromBrowser: true, successNotice: successNotice, onSuccess: onSuccess)
    }

    private func validateDouyinAuth(
        with urls: [URL],
        importFromBrowser: Bool,
        successNotice: String,
        onSuccess: (() -> Void)? = nil
    ) {
        guard let url = urls.first else { return }
        cancelCurrentSearch(updateNotice: false)
        let requestID = UUID()
        let batchID = UUID()
        currentSearchRequestID = requestID
        currentDouyinBatchID = batchID
        selectedPlatform = .douyin
        douyinAuthState = .checking
        isSearching = true
        searchError = nil
        douyinLastValidationURL = url
        notice = importFromBrowser
            ? "正在用 \(douyinAuthSettings.douyinBrowserCookieSource.title) 更新抖音登录状态..."
            : "正在验证抖音登录，验证通过后加入下载队列..."
        let source = importFromBrowser ? "browserImport" : "localFile"
        logSearch("auth-validate-start", requestID: requestID, query: url.absoluteString, platform: .douyin, extra: "source=\(source)")
        let task = Task {
            defer {
                if self.isCurrentSearchRequest(requestID) {
                    self.currentSearchTask = nil
                    self.currentDouyinBatchID = nil
                }
            }

            do {
                if importFromBrowser {
                    try await importDouyinAuth(with: url)
                }
                guard isCurrentSearchRequest(requestID) else { return }
                let settings = douyinAuthSettings
                logSearch("auth-refresh-validate", requestID: requestID, query: url.absoluteString, platform: .douyin, extra: "source=localFile browser=\(settings.douyinBrowserCookieSource.rawValue)")
                try await verifyDouyinVideos(urls, authSettings: settings, operationID: batchID)
                guard isCurrentSearchRequest(requestID) else { return }
                douyinAuthState = .valid
                isSearching = false
                searchError = nil
                notice = successNotice
                logDouyinAuthSettings(douyinAuthSettings)
                onSuccess?()
            } catch SearchServiceError.cancelled {
                guard isCurrentSearchRequest(requestID) else { return }
                douyinAuthState = Self.restoredDouyinAuthState(from: douyinAuthSettings)
                isSearching = false
                notice = "已取消抖音验证。"
            } catch let error as BrowserCookieImportError {
                guard isCurrentSearchRequest(requestID) else { return }
                let userMessage: String
                switch error {
                case .invalidCookieFile:
                    douyinAuthState = .cookiesRejected
                    userMessage = "未找到可用登录状态，请在浏览器登录抖音后重试。"
                case .ytdlpUnavailable, .processLaunchFailed, .noCookieFile:
                    douyinAuthState = .browserReadFailed
                    userMessage = "无法读取浏览器登录状态，请确认已登录后重试。"
                }
                if searchResults.isEmpty { searchError = userMessage }
                isSearching = false
                notice = userMessage
                logger.info("[DouyinAuth] browser-import failed browser=\(douyinAuthSettings.douyinBrowserCookieSource.rawValue) error=\"\(error.localizedDescription)\"")
            } catch {
                guard isCurrentSearchRequest(requestID) else { return }
                if searchResults.isEmpty { searchError = error.localizedDescription }
                isSearching = false
                updateDouyinAuthState(for: error)
                notice = error.localizedDescription
                logSearch("auth-refresh-error", requestID: requestID, query: url.absoluteString, platform: .douyin, extra: "source=localFile error=\"\(error.localizedDescription)\"")
            }
        }
        currentSearchTask = task
    }

    private func importDouyinAuth(with url: URL) async throws {
        if toolStatus.ytdlp.path == nil {
            toolStatus = await toolDetector.detect()
            logToolStatus(toolStatus)
        }
        try Task.checkCancellation()
        guard let ytdlpPath = toolStatus.ytdlp.path else {
            throw BrowserCookieImportError.ytdlpUnavailable
        }
        let browser = douyinAuthSettings.douyinBrowserCookieSource
        let cookiesURL = try Self.tubeCatchApplicationSupportDirectory().appendingPathComponent("douyin-cookies.txt")
        logger.info("[DouyinAuth] browser-import start browser=\(browser.rawValue)")
        let result = try await browserCookieImportService.importDouyinCookies(
            from: browser, ytdlpPath: ytdlpPath, outputURL: cookiesURL, probeURL: url
        )
        try Task.checkCancellation()
        applyDouyinAuthSettings(try makeImportedDouyinAuthSettings(cookiesURL: result.cookiesURL, browser: browser))
        logger.info("[DouyinAuth] browser-import success browser=\(browser.rawValue) exitCode=\(result.terminationStatus) readable=\(result.validation.isReadable) formatValid=\(result.validation.isValid)")
    }

    private func verifyDouyinVideos(_ urls: [URL], authSettings: DouyinAuthSettings, operationID: UUID) async throws {
        var firstUnavailable: SearchServiceError?
        for url in urls {
            try Task.checkCancellation()
            do {
                _ = try await douyinSearchService.resolveLink(
                    url, authSettings: authSettings, operationID: operationID, requireSavedAuth: true
                )
                return
            } catch let error as SearchServiceError where error == .douyinVideoUnavailable || error == .douyinResolveFailed {
                if firstUnavailable == nil { firstUnavailable = error }
            }
        }
        throw firstUnavailable ?? SearchServiceError.douyinMetadataFailed
    }

    private func updateDouyinAuthState(for response: SearchResponse) {
        guard douyinAuthSettings.douyinAuthMode == .browserCookies else {
            douyinAuthState = .notChecked
            return
        }
        if !response.videos.isEmpty {
            douyinAuthState = .valid
            return
        }
        if response.failedLinks.contains(where: { $0.reason == .browserCookiesReadFailed }) {
            douyinAuthState = .browserReadFailed
            return
        }
        if response.failedLinks.contains(where: { $0.reason == .cookiesRejected || $0.reason == .cookieRequired }) {
            douyinAuthState = .cookiesRejected
            return
        }
        douyinAuthState = Self.restoredDouyinAuthState(from: douyinAuthSettings)
    }

    private func updateDouyinAuthState(for error: Error) {
        guard douyinAuthSettings.douyinAuthMode == .browserCookies else {
            douyinAuthState = .notChecked
            return
        }
        guard let searchError = error as? SearchServiceError else {
            douyinAuthState = .notChecked
            return
        }
        switch searchError {
        case .douyinBrowserCookiesReadFailed:
            douyinAuthState = .browserReadFailed
        case .douyinCookiesRejected, .douyinCookieRequired:
            douyinAuthState = .cookiesRejected
        default:
            douyinAuthState = .notChecked
        }
    }

    private func scheduleRetryWakeup(for taskID: DownloadTaskItem.ID) {
        let delay = UInt64(automaticRetryDelaySeconds * 1_000_000_000)
        retryWakeupTasks[taskID]?.cancel()
        retryWakeupTasks[taskID] = Task {
            defer { retryWakeupTasks[taskID] = nil }
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard !Task.isCancelled, !isShuttingDown,
                  let index = downloadTasks.firstIndex(where: { $0.id == taskID }),
                  downloadTasks[index].status == .queued else { return }
            downloadTasks[index].retryAfter = nil
            scheduleDownloads()
        }
    }

    private func appendErrorLog(_ error: Error, to index: Int) {
        if let downloadError = error as? DownloadServiceError,
           let commandLog = downloadError.commandLog {
            appendLog(commandLog, to: index)
        } else {
            appendLog(error.localizedDescription, to: index)
        }
    }

    private func appendLog(_ newLog: String, to index: Int) {
        downloadTasks[index].commandLog = mergedLog(downloadTasks[index].commandLog, newLog)
    }

    private func mergedLog(_ existing: String, _ newLog: String) -> String {
        let trimmedExisting = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNewLog = newLog.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmedExisting.isEmpty { return trimmedNewLog }
        if trimmedNewLog.isEmpty { return trimmedExisting }
        return trimmedExisting + "\n\n" + trimmedNewLog
    }

    private func displayErrorMessage(for error: Error) -> String {
        if let downloadError = error as? DownloadServiceError {
            return downloadError.userFacingMessage
        }
        return error.localizedDescription
    }

    private func isCancellationError(_ error: Error) -> Bool {
        DownloadRetryPolicy.isCancellation(error)
    }

    private func markCancelled(at index: Int, task: DownloadTaskItem, error: Error) {
        appendErrorLog(error, to: index)
        downloadTasks[index].status = .cancelled
        downloadTasks[index].speedText = "已取消"
        downloadTasks[index].etaText = "已取消"
        downloadTasks[index].errorMessage = "用户取消"
        downloadTasks[index].statusMessage = "已取消"
        downloadTasks[index].processWarningMessage = nil
        downloadTasks[index].statusStartedAt = Date()
        downloadTasks[index].retryAfter = nil
        logger.info("[Download] end id=\(task.id.uuidString) title=\"\(task.title)\" result=cancelled")
        notice = "已取消：\(task.title)"
        persistDownloadHistory()
    }

    private func isCurrentSearchRequest(_ requestID: UUID) -> Bool {
        currentSearchRequestID == requestID
    }

    private func logSearch(
        _ event: String,
        requestID: UUID,
        query: String,
        platform: PlatformType,
        extra: String?
    ) {
        let suffix = extra.map { " \($0)" } ?? ""
        AppLogger.shared.info("[Search] \(event) requestId=\(requestID.uuidString) query=\"\(query)\" platform=\(platform.rawValue)\(suffix)")
    }

    private func logStartupHealthCheck() {
        let processInfo = ProcessInfo.processInfo
        AppLogger.shared.info("[App] start")
        AppLogger.shared.info("[App] version=\(Self.appVersion) build=\(Self.appBuild)")
        AppLogger.shared.info("[App] macOS=\(processInfo.operatingSystemVersionString)")
        AppLogger.shared.info("[App] architecture=\(Self.cpuArchitecture)")
        let planner = folderPlanner
        Task.detached(priority: .utility) {
            AppLogger.shared.info("[App] downloadRoot=\"\(planner.rootURL.path)\" writable=\(planner.isRootWritable())")
        }
    }

    private func logToolStatus(_ status: ToolStatus) {
        AppLogger.shared.info("[Health] yt-dlp path=\"\(status.ytdlp.path ?? "not-found")\" version=\"\(status.ytdlp.displayVersion)\" source=\(status.ytdlp.source?.rawValue ?? "none")")
        AppLogger.shared.info("[Health] ffmpeg path=\"\(status.ffmpeg.path ?? "not-found")\" version=\"\(status.ffmpeg.displayVersion)\" source=\(status.ffmpeg.source?.rawValue ?? "none")")
    }

    private static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development"
    }

    private static var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "development"
    }

    private static var cpuArchitecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }
}

enum AppSection: String, CaseIterable, Identifiable {
    case search
    case downloads

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search:
            return "搜索"
        case .downloads:
            return "下载"
        }
    }

    var systemImage: String {
        switch self {
        case .search:
            return "magnifyingglass"
        case .downloads:
            return "arrow.down.circle"
        }
    }
}
