import Foundation
import Testing
import TubeCatchCore
@testable import TubeCatch

/// Exercises the production AppStore scheduler with deterministic downloads and isolated history.
@MainActor
struct AppStoreDownloadTests {
    private func makeStore(_ fake: FakeChromeDownloader, root: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) -> AppStore {
        let store = AppStore(downloadRoot: root, logger: AppLogger(directory: root.appendingPathComponent("logs")), historyStore: DownloadTaskHistoryStore(directory: root.appendingPathComponent("history")),
                             chromeDownloader: fake, otherDownloader: { task in
            try await Task.sleep(for: .milliseconds(100))
            return DownloadResult(commandLog: "other platform", outputFolder: task.outputFolder)
        }, performsStartupChecks: false, terminateDownloadProcesses: {})
        store.douyinAuthSettings = DouyinAuthSettings()
        store.selectedPlatform = .douyin
        store.searchResults = (1...3).map { index in
            VideoItem(id: "douyin-\(index)", platform: .douyin, title: "作品\(index)",
                      url: URL(string: "https://www.douyin.com/video/\(index)")!, channel: "测试",
                      durationSeconds: 30, publishedText: "")
        }
        store.selectedVideoIDs = Set(store.searchResults.map(\.id))
        return store
    }

    private func waitUntil(_ predicate: @MainActor () -> Bool) async throws {
        for _ in 0..<700 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Queue did not settle before timeout")
    }

    @Test("三条立即入队、保留 Chrome 模式、去重且不使用搜索 loading")
    func immediateEnqueue() async throws {
        let fake = FakeChromeDownloader(delay: .milliseconds(100))
        let store = makeStore(fake)
        store.enqueueSelectedVideos()
        #expect(store.downloadTasks.count == 3)
        #expect(store.selectedSection == .downloads)
        #expect(!store.isSearching)
        #expect(store.downloadTasks.allSatisfy { $0.options.usesDouyinChromeDownload && [.queued, .preparing].contains($0.status) })
        store.enqueueSelectedVideos()
        #expect(store.downloadTasks.count == 3)
        try await waitUntil { store.completedCount == 3 }
        #expect(await fake.maximumActive == 1)
        #expect(await fake.calls.count == 3)
        #expect(store.downloadTasks.allSatisfy { $0.progress == 1 })
        await store.shutdown()
    }

    @Test("作者选择接入原 Chrome 队列并跳过已下载条目")
    func authorQueue() async throws {
        let fake = FakeChromeDownloader()
        let store = makeStore(fake)
        var videos = store.searchResults
        videos[0].isAlreadyDownloaded = true
        store.enqueueAuthorVideos(videos + [videos[1]], author: "测试作者")
        #expect(store.downloadTasks.count == 2)
        #expect(store.downloadTasks.allSatisfy { $0.options.usesDouyinChromeDownload && $0.keyword == "作者-测试作者" })
        try await waitUntil { store.completedCount == 2 }
        #expect(await fake.maximumActive == 1)
        await store.shutdown()
    }

    @Test("不可播放或无效页面只影响当前任务", arguments: [DouyinChromeError.noVideo, .invalidPage, .invalidMP4, .browserUnavailable, .browserBusy])
    func isolatesFailure(_ error: DouyinChromeError) async throws {
        let fake = FakeChromeDownloader(firstError: error)
        let store = makeStore(fake)
        store.enqueueSelectedVideos()
        try await waitUntil { store.downloadTasks.allSatisfy { !$0.status.canCancel } }
        #expect(store.downloadTasks[0].status == .failed)
        #expect(store.downloadTasks[0].automaticRetryCount == 0)
        #expect(store.downloadTasks.dropFirst().allSatisfy { $0.status == .completed })
        #expect(await fake.calls.count == 3)
        await store.shutdown()
    }

    @Test("临时网络超时只有限重试，不阻塞后续任务且不声称续传")
    func transientRetry() async throws {
        let fake = FakeChromeDownloader(firstError: URLError(.timedOut), failEveryTime: true)
        let store = makeStore(fake)
        store.enqueueSelectedVideos()
        try await waitUntil { store.downloadTasks.allSatisfy { !$0.status.canCancel } }
        #expect(store.downloadTasks[0].automaticRetryCount == 1)
        #expect(store.downloadTasks[0].status == .failed)
        #expect(store.downloadTasks.dropFirst().allSatisfy { $0.status == .completed })
        #expect(!store.downloadTasks[0].commandLog.contains(".part"))
        #expect(await fake.calls.count == 4)
        await store.shutdown()
    }

    @Test("登录失效挂起抖音，其他平台仍并发，确认登录后恢复", arguments: [PlatformType.youtube, .bilibili])
    func authenticationAndMixedQueue(_ otherPlatform: PlatformType) async throws {
        let fake = FakeChromeDownloader(firstError: DouyinChromeError.loginRequired)
        let store = makeStore(fake)
        store.enqueueSelectedVideos()
        store.downloadTasks.append(DownloadTaskItem(platform: otherPlatform, title: otherPlatform.title, sourceURL: URL(string: "https://www.youtube.com/watch?v=test")!, keyword: "test", outputFolder: store.downloadRootURL, baseFileName: "test", options: DownloadOptions()))
        store.resumeDownloads()
        #expect(store.activeDownloadIDs.count == 2)
        try await waitUntil { store.douyinChromeNeedsLogin && store.completedCount == 1 }
        #expect(!store.douyinChromeVerified)
        #expect(!store.douyinChromeWaitingForLogin)
        #expect(store.downloadTasks[0].automaticRetryCount == 0)
        #expect(store.downloadTasks[1].status == .queued)
        #expect(await fake.calls.count == 1)
        store.confirmDouyinChromeLogin()
        try await waitUntil { store.completedCount == 4 }
        #expect(store.douyinChromeVerified)
        #expect(await fake.maximumActive == 1)
        await store.shutdown()
    }

    @Test("取消实际 worker 后释放名额，取消不重试")
    func cancellation() async throws {
        let fake = FakeChromeDownloader(delay: .milliseconds(150))
        let store = makeStore(fake)
        store.enqueueSelectedVideos()
        try await Task.sleep(for: .milliseconds(20))
        store.cancel(store.downloadTasks[0])
        try await waitUntil { store.completedCount == 2 }
        #expect(store.downloadTasks[0].status == .cancelled)
        #expect(store.downloadTasks[0].automaticRetryCount == 0)
        #expect(await fake.cancelledCount == 1)
        #expect(await fake.maximumActive == 1)
        await store.shutdown()
    }

    @Test("删除运行中记录必须等待清理后才能启动下一条")
    func deletionKeepsSlotUntilCleanup() async throws {
        let fake = FakeChromeDownloader(delay: .milliseconds(150), cancellationCleanup: .milliseconds(80))
        let store = makeStore(fake)
        store.enqueueSelectedVideos()
        try await Task.sleep(for: .milliseconds(20))
        store.deleteDownloadRecord(store.downloadTasks[0])
        #expect(store.activeDownloadIDs.count == 1)
        try await waitUntil { store.completedCount == 2 }
        #expect(await fake.maximumActive == 1)
        await store.shutdown()
    }

    @Test("暂停只停止新任务；取消全部和退出会清理全部 worker")
    func pauseAndShutdown() async throws {
        let fake = FakeChromeDownloader(delay: .milliseconds(80))
        let store = makeStore(fake)
        store.enqueueSelectedVideos()
        store.pauseAllDownloads()
        try await waitUntil { store.completedCount == 1 }
        #expect(store.downloadTasks[1].status == .queued)
        store.resumeDownloads()
        await store.shutdown()
        #expect(store.activeDownloadIDs.isEmpty)
        #expect(store.downloadTasks.dropFirst().allSatisfy { $0.status == .cancelled })
        #expect(await fake.maximumActive == 1)
    }
}

private actor FakeChromeDownloader: DouyinChromeDownloading {
    let firstError: (any Error)?
    let failEveryTime: Bool
    let delay: Duration
    let cancellationCleanup: Duration
    var calls: [UUID] = []
    var active = 0
    var maximumActive = 0
    var cancelledCount = 0
    private var firstID: UUID?

    init(firstError: (any Error)? = nil, failEveryTime: Bool = false, delay: Duration = .milliseconds(15), cancellationCleanup: Duration = .zero) {
        self.firstError = firstError
        self.failEveryTime = failEveryTime
        self.delay = delay
        self.cancellationCleanup = cancellationCleanup
    }

    func download(task: DownloadTaskItem, onProgress: (@Sendable (DownloadProgressUpdate) async -> Void)?, onDiagnostic: (@Sendable (DouyinDownloadDiagnostic) -> Void)?) async throws -> DownloadResult {
        calls.append(task.id)
        if firstID == nil { firstID = task.id }
        active += 1
        maximumActive = max(maximumActive, active)
        defer { active -= 1 }
        do { try await Task.sleep(for: delay) } catch {
            cancelledCount += 1
            let cleanup = cancellationCleanup
            await Task.detached { try? await Task.sleep(for: cleanup) }.value
            throw CancellationError()
        }
        if let firstError, task.id == firstID, failEveryTime || calls.filter({ $0 == task.id }).count == 1 { throw firstError }
        await onProgress?(DownloadProgressUpdate(progress: 0.5, status: "downloading", downloadedBytes: 50,
            totalBytes: 100, speedBytesPerSecond: 100, etaSeconds: 1, filename: nil))
        return DownloadResult(commandLog: "fake completed", outputFolder: task.outputFolder)
    }
}
