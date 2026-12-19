import Foundation
import Testing
@testable import TubeCatchCore

struct DouyinDownloadPipelineTests {
    @Test("符号链接目录在 worker 解析，文件保存到原有实际目标")
    func resolvesAliasedFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let actual = root.appendingPathComponent("actual", isDirectory: true)
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createDirectory(at: actual, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: actual)
        let spy = PipelineSpy()
        let pipeline = DouyinDownloadPipeline(resolve: { try await spy.resolve($0) }, transfer: { request, _ in try await spy.transfer(request) }, validate: { _ in })
        let result = try await pipeline.download(task: task(root: alias), onProgress: nil, onDiagnostic: nil)
        #expect(result.outputFolder.path == actual.resolvingSymlinksInPath().path)
        #expect(FileManager.default.fileExists(atPath: actual.appendingPathComponent("测试 [12345678].mp4").path))
    }

    private func task(root: URL) -> DownloadTaskItem {
        var options = DownloadOptions()
        options.usesDouyinChromeDownload = true
        return DownloadTaskItem(platform: .douyin, videoID: "douyin-12345678", title: "测试",
            sourceURL: URL(string: "https://www.douyin.com/video/12345678")!, keyword: "测试", outputFolder: root,
            baseFileName: "测试 [12345678]", options: options)
    }

    @Test("每次任务仅解析一次，成功地址立即传输，文件校验后保存")
    func oneResolution() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let spy = PipelineSpy()
        let events = DiagnosticRecorder()
        let pipeline = DouyinDownloadPipeline(resolve: { try await spy.resolve($0) }, transfer: { request, _ in try await spy.transfer(request) }, validate: { _ in await spy.validated() })
        let result = try await pipeline.download(task: task(root: root), onProgress: nil, onDiagnostic: { events.append($0) })
        #expect(result.outputFolder.path == root.resolvingSymlinksInPath().path)
        #expect(await spy.resolutions == 1)
        #expect(await spy.transfers == 1)
        #expect(await spy.validations == 1)
        #expect(try Data(contentsOf: root.appendingPathComponent("测试 [12345678].mp4")) == Data([1, 2, 3, 4]))
        let temporary = try #require(await spy.temporary)
        #expect(!FileManager.default.fileExists(atPath: temporary.path))
        #expect(events.values.last?.phase == "task-completed")
        #expect(events.values.last?.mediaResolutionCallCount == 1)
        #expect(events.values.allSatisfy { !$0.logLine.contains("private-signature") })
    }

    @Test("解析失败绝不传输", arguments: [DouyinChromeError.noVideo, .invalidPage, .loginRequired])
    func noTransferAfterResolutionFailure(_ error: DouyinChromeError) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let spy = PipelineSpy()
        let pipeline = DouyinDownloadPipeline(resolve: { _ in throw error }, transfer: { request, _ in try await spy.transfer(request) })
        await #expect(throws: error) { try await pipeline.download(task: task(root: root), onProgress: nil, onDiagnostic: nil) }
        #expect(await spy.transfers == 0)
    }

    @Test("HTTP、域名、MIME 和文件长度安全检查继续生效", arguments: ["http", "host", "mime", "size"])
    func rejectsBadResponses(_ failure: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let spy = PipelineSpy(failure: failure)
        let pipeline = DouyinDownloadPipeline(resolve: { try await spy.resolve($0) }, transfer: { request, _ in try await spy.transfer(request) }, validate: { _ in await spy.validated() })
        await #expect(throws: DouyinChromeError.invalidMP4) { try await pipeline.download(task: task(root: root), onProgress: nil, onDiagnostic: nil) }
        #expect(await spy.validations == 0)
        let temporary = try #require(await spy.temporary)
        #expect(!FileManager.default.fileExists(atPath: temporary.path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("测试 [12345678].mp4").path))
    }

    @Test("AVFoundation 拒绝无视频轨道的文件且清理临时文件")
    func actualValidationRejectsGarbage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let spy = PipelineSpy()
        let pipeline = DouyinDownloadPipeline(resolve: { try await spy.resolve($0) }, transfer: { request, _ in try await spy.transfer(request) })
        await #expect(throws: DouyinChromeError.invalidMP4) { try await pipeline.download(task: task(root: root), onProgress: nil, onDiagnostic: nil) }
        let temporary = try #require(await spy.temporary)
        #expect(!FileManager.default.fileExists(atPath: temporary.path))
    }

    @Test("解析或校验期间取消，不保存结果、不遗留临时文件", arguments: [false, true])
    func cancellationDuringPreparationOrValidation(_ inValidation: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let spy = PipelineSpy()
        let pipeline = DouyinDownloadPipeline(resolve: { page in
            if !inValidation { try await Task.sleep(for: .seconds(10)) }
            return try await spy.resolve(page)
        }, transfer: { request, _ in try await spy.transfer(request) }, validate: { _ in try await Task.sleep(for: .seconds(10)) })
        let item = task(root: root)
        let worker = Task { try await pipeline.download(task: item, onProgress: nil, onDiagnostic: nil) }
        try await Task.sleep(for: .milliseconds(100))
        worker.cancel()
        await #expect(throws: CancellationError.self) { try await worker.value }
        if let url = await spy.temporary { #expect(!FileManager.default.fileExists(atPath: url.path)) }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("测试 [12345678].mp4").path))
    }

    @Test("纯路径规划不访问磁盘，后台目录失败不解析媒体")
    func folderFailure() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = FolderPlanner.planDouyinFolder(rootURL: root, title: "a/b", videoID: "douyin-12345678")
        #expect(!FileManager.default.fileExists(atPath: root.path))
        #expect(plan.baseFileName == "a b [12345678]")
        try Data([1]).write(to: root)
        let spy = PipelineSpy()
        let pipeline = DouyinDownloadPipeline(resolve: { try await spy.resolve($0) })
        await #expect(throws: (any Error).self) { try await pipeline.download(task: task(root: root), onProgress: nil, onDiagnostic: nil) }
        #expect(await spy.resolutions == 0)
    }
}

private actor PipelineSpy {
    var resolutions = 0
    var transfers = 0
    var validations = 0
    var temporary: URL?
    let failure: String?
    init(failure: String? = nil) { self.failure = failure }
    func resolve(_ page: URL) throws -> DouyinMediaSource {
        resolutions += 1
        return DouyinMediaSource(url: URL(string: "https://test.douyinvod.com/video?private-signature=secret")!, referer: page, userAgent: "test")
    }
    func transfer(_ request: URLRequest) throws -> (URL, URLResponse) {
        transfers += 1
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1, 2, 3, 4]).write(to: url)
        temporary = url
        return (url, HTTPURLResponse(url: failure == "host" ? URL(string: "https://example.com/video")! : request.url!, statusCode: failure == "http" ? 403 : 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": failure == "mime" ? "text/html" : "video/mp4", "Content-Length": failure == "size" ? "10" : "4"])!)
    }
    func validated() { validations += 1 }
}

private final class DiagnosticRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [DouyinDownloadDiagnostic] = []
    var values: [DouyinDownloadDiagnostic] { lock.withLock { stored } }
    func append(_ value: DouyinDownloadDiagnostic) { lock.withLock { stored.append(value) } }
}
