import Foundation
import Testing
import TubeCatchCore
@testable import TubeCatch

@MainActor
struct DouyinAuthorStoreTests {
    private let url = URL(string: "https://www.douyin.com/user/MS4wAuthor123")!
    private let root = URL(fileURLWithPath: "/tmp/TubeCatch-author-tests")
    private func page(complete: Bool) -> DouyinAuthorPage {
        DouyinAuthorPage(url: url, name: "作者", videos: (1...3).map {
            VideoItem(id: "douyin-1234567\($0)", platform: .douyin, title: "作品\($0)",
                      url: URL(string: "https://www.douyin.com/video/1234567\($0)")!, channel: "作者", durationSeconds: 8, publishedText: "")
        }, scannedCount: 3, expectedCount: 3, isComplete: complete)
    }
    private func settle(_ store: DouyinAuthorStore) async throws {
        for _ in 0..<400 {
            if !store.isLoading { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Author request did not settle")
    }

    @Test("作者预览可全选反选并只下载勾选，跳过已下载")
    func selectsOnlyChosenVideos() async throws {
        let loader = FakeAuthorLoader(page: page(complete: true))
        let store = DouyinAuthorStore(loader: loader, downloadedIDs: { _ in ["douyin-12345671"] })
        store.address = url.absoluteString
        var queued: [VideoItem] = []
        store.load(mode: .preview, root: root) { videos, _ in queued += videos }
        try await settle(store)
        #expect(queued.isEmpty)
        #expect(store.videos.count == 3)
        #expect(store.selectedCount == 0)
        store.selectAll()
        #expect(store.selectedCount == 2)
        store.invertSelection()
        #expect(store.selectedCount == 0)
        store.setSelected("douyin-12345672", selected: true)
        store.downloadSelected(root: root) { videos, _ in queued += videos }
        try await settle(store)
        #expect(queued.map(\.id) == ["douyin-12345672"])
        store.markDownloaded("douyin-12345672")
        #expect(store.videos[1].isAlreadyDownloaded)
        #expect(store.selectableIDs == ["douyin-12345673"])
    }

    @Test("仅确认完整时全部入队", arguments: [false, true])
    func completeListGate(_ complete: Bool) async throws {
        let store = DouyinAuthorStore(loader: FakeAuthorLoader(page: page(complete: complete)), downloadedIDs: { _ in [] })
        store.address = url.absoluteString
        var queued: [VideoItem] = []
        store.load(mode: .all, root: root, downloadAll: true) { videos, _ in queued += videos }
        try await settle(store)
        #expect(queued.count == (complete ? 3 : 0))
        #expect(store.videos.count == 3)
        #expect(complete || store.error != nil)
    }

    @Test("读取中取消保留作品且不会触发全部下载")
    func cancelsWithoutEnqueue() async throws {
        let store = DouyinAuthorStore(loader: FakeAuthorLoader(page: page(complete: false), delay: .seconds(5)), downloadedIDs: { _ in [] })
        store.address = url.absoluteString
        var queued: [VideoItem] = []
        store.load(mode: .all, root: root, downloadAll: true) { videos, _ in queued += videos }
        for _ in 0..<100 {
            if !store.videos.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        store.cancel()
        await store.shutdown()
        #expect(!store.isLoading)
        #expect(store.videos.count == 3)
        #expect(queued.isEmpty)
        #expect(store.page?.isComplete == false)
    }

    @Test("读取失败保留部分作品，全部下载不会误提交")
    func preservesPartialOnError() async throws {
        let store = DouyinAuthorStore(loader: FakeAuthorLoader(page: page(complete: false), fails: true), downloadedIDs: { _ in [] })
        store.address = url.absoluteString
        var queued: [VideoItem] = []
        store.load(mode: .all, root: root, downloadAll: true) { videos, _ in queued += videos }
        try await settle(store)
        #expect(store.error != nil)
        #expect(store.videos.count == 3)
        #expect(queued.isEmpty)
        store.setSelected("douyin-12345671", selected: true)
        store.downloadSelected(root: root) { videos, _ in queued += videos }
        try await settle(store)
        #expect(queued.count == 1)
    }

    @Test("目录去重按作品 ID，改标题仍跳过且忽略空文件和临时文件")
    func detectsExistingFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = FolderPlanner.planDouyinFolder(rootURL: root, title: "", videoID: "").videoFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("旧标题 [12345678].mp4"))
        try Data().write(to: folder.appendingPathComponent("空文件 [12345679].mp4"))
        try Data([1]).write(to: folder.appendingPathComponent("未完成 [12345680].part"))
        let ids = await DouyinAuthorDownloadedFiles.identifiers(root: root)
        #expect(ids == ["douyin-12345678"])
    }
}

private actor FakeAuthorLoader: DouyinAuthorLoading {
    let page: DouyinAuthorPage
    let delay: Duration
    let fails: Bool
    init(page: DouyinAuthorPage, delay: Duration = .zero, fails: Bool = false) {
        self.page = page; self.delay = delay; self.fails = fails
    }
    func loadAuthor(_ url: URL, mode: DouyinAuthorLoadMode, onUpdate: @escaping @Sendable (DouyinAuthorPage) async -> Void) async throws -> DouyinAuthorPage {
        var partial = page
        partial.isComplete = false
        await onUpdate(partial)
        try await Task.sleep(for: delay)
        if fails { throw DouyinChromeError.browserUnavailable }
        return page
    }
}
