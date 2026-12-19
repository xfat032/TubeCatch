import Foundation
import Testing
@testable import TubeCatchCore

@Suite("FolderPlanner")
struct FolderPlannerTests {
    @Test("清理非法字符并保留中文")
    func sanitizeName() {
        #expect(FolderPlanner.sanitizedName(" 国蛋/飞行:少女? ") == "国蛋 飞行 少女")
        #expect(FolderPlanner.sanitizedName("...") == "Untitled")
    }

    @Test("默认下载根目录集中定义")
    func defaultRootURL() {
        let planner = FolderPlanner()

        #expect(planner.rootURL == FolderPlanner.defaultRootURL())
        #expect(planner.rootURL.lastPathComponent == "TubeCatchDownloads")
    }

    @Test("生成平台、关键词和单视频目录")
    func prepareFolder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let planner = FolderPlanner(rootURL: root)

        let plan = try planner.prepareFolder(
            platform: .bilibili,
            keyword: "国蛋",
            title: "国蛋飞行少女",
            videoID: "BV1234567890"
        )

        #expect(plan.keywordFolder.lastPathComponent == "国蛋")
        #expect(plan.keywordFolder.deletingLastPathComponent().lastPathComponent == "Bilibili")
        #expect(plan.videoFolder.deletingLastPathComponent() == plan.keywordFolder)
        #expect(plan.videoFolder.lastPathComponent == "国蛋飞行少女_BV1234567890")
        #expect(plan.baseFileName == "国蛋飞行少女")
        #expect(FileManager.default.fileExists(atPath: plan.keywordFolder.path))
        #expect(FileManager.default.fileExists(atPath: plan.videoFolder.path))
    }

    @Test("同名单视频文件夹已存在时自动编号")
    func uniqueVideoFolders() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let planner = FolderPlanner(rootURL: root)

        let first = try planner.prepareFolder(platform: .youtube, keyword: "国蛋", title: "国蛋飞行少女")
        try Data([1, 2, 3]).write(to: first.videoFolder.appendingPathComponent("\(first.baseFileName).mp4"))
        let second = try planner.prepareFolder(platform: .youtube, keyword: "国蛋", title: "国蛋飞行少女")

        #expect(second.keywordFolder == first.keywordFolder)
        #expect(second.videoFolder.lastPathComponent == "国蛋飞行少女 (1)")
        #expect(second.baseFileName == "国蛋飞行少女")
    }

    @Test("文件名可追加短 video id 防同名覆盖")
    func fileNameIncludesShortVideoID() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let planner = FolderPlanner(rootURL: root)

        let plan = try planner.prepareFolder(
            platform: .youtube,
            keyword: "国蛋",
            title: "国蛋/飞行:少女?",
            videoID: "youtube-abc1234567890"
        )

        #expect(plan.videoFolder.lastPathComponent == "国蛋 飞行 少女_abc123456789")
        #expect(plan.baseFileName == "国蛋 飞行 少女")
    }

    @Test("已下载检查兼容关键词目录文件和旧二级目录")
    func containsDownloadedMediaSupportsFlatAndLegacyLayout() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let planner = FolderPlanner(rootURL: root)
        let flatPlan = try planner.prepareFolder(
            platform: .youtube,
            keyword: "国蛋",
            title: "国蛋飞行少女",
            videoID: "youtube-abc123"
        )
        try Data([1]).write(to: flatPlan.videoFolder.appendingPathComponent("\(flatPlan.baseFileName).mp4"))

        #expect(planner.containsDownloadedMedia(
            platform: .youtube,
            keyword: "国蛋",
            title: "国蛋飞行少女",
            videoID: "youtube-abc123"
        ))

        let legacyFolder = flatPlan.keywordFolder.appendingPathComponent("旧视频_legacy123", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyFolder, withIntermediateDirectories: true)
        try Data([1]).write(to: legacyFolder.appendingPathComponent("旧视频.mp4"))

        #expect(planner.containsDownloadedMedia(
            platform: .youtube,
            keyword: "国蛋",
            title: "旧视频",
            videoID: "youtube-legacy123"
        ))
    }

    @Test("Douyin 使用平铺目录和方括号文件名")
    func prepareDouyinFlatFolder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let planner = FolderPlanner(rootURL: root)

        let plan = try planner.prepareFolder(
            platform: .douyin,
            keyword: "任意关键词",
            title: "抖音/测试:视频",
            videoID: "douyin-1234567890123456789"
        )

        #expect(plan.keywordFolder.lastPathComponent == "链接下载")
        #expect(plan.keywordFolder.deletingLastPathComponent().lastPathComponent == "Douyin")
        #expect(plan.videoFolder == plan.keywordFolder)
        #expect(plan.baseFileName == "抖音 测试 视频 [1234567890123456789]")
    }
}
