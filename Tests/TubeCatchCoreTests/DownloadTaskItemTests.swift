import Foundation
import Testing
@testable import TubeCatchCore

@Suite("DownloadTaskItem")
struct DownloadTaskItemTests {
    @Test("输出目录中存在最终媒体文件时可识别")
    func detectsFinalMediaFileInOutputFolder() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent("真实文件.webm"))
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent("下载中.mp4.part"))

        let task = DownloadTaskItem(
            platform: .youtube,
            title: "标题",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=test")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "预期文件名",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )

        #expect(task.hasMP4 == false)
        #expect(task.hasAnyFinalMediaFile == true)
        #expect(task.existingOutputSummary == "webm")
    }

    @Test("输出目录缺失时不再认为已有文件")
    func missingOutputFolderHasNoFinalMediaFile() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let task = DownloadTaskItem(
            platform: .youtube,
            title: "标题",
            sourceURL: try #require(URL(string: "https://www.youtube.com/watch?v=missing")),
            keyword: "测试",
            outputFolder: folder,
            baseFileName: "预期文件名",
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )

        #expect(task.hasAnyFinalMediaFile == false)
        #expect(task.existingOutputSummary == "无")
    }

    @Test("下载页显示按创建时间倒序")
    func currentDisplaySortsByCreatedAtDescending() throws {
        var older = Self.makeTask(title: "旧任务")
        older.createdAt = Self.date("2026-06-06T10:00:00Z")
        var newer = Self.makeTask(title: "新任务")
        newer.createdAt = Self.date("2026-06-06T10:01:00Z")

        let sorted = DownloadTaskSort.currentDisplay([older, newer])

        #expect(sorted.map { $0.title } == ["新任务", "旧任务"])
    }

    @Test("历史显示按完成时间倒序，未完成回退创建时间")
    func historyDisplaySortsByCompletedAtWithCreatedAtFallback() throws {
        var completedOld = Self.makeTask(title: "早完成")
        completedOld.createdAt = Self.date("2026-06-06T10:00:00Z")
        completedOld.completedAt = Self.date("2026-06-06T10:05:00Z")
        var completedNew = Self.makeTask(title: "晚完成")
        completedNew.createdAt = Self.date("2026-06-06T10:01:00Z")
        completedNew.completedAt = Self.date("2026-06-06T10:10:00Z")
        var unfinished = Self.makeTask(title: "未完成新建")
        unfinished.createdAt = Self.date("2026-06-06T10:08:00Z")

        let sorted = DownloadTaskSort.historyDisplay([completedOld, unfinished, completedNew])

        #expect(sorted.map { $0.title } == ["晚完成", "未完成新建", "早完成"])
    }

    @Test("旧下载历史缺少时间字段时可解码")
    func decodingOldHistoryWithoutDatesUsesFallbacks() throws {
        let json = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "platform": "youtube",
          "title": "旧历史",
          "sourceURL": "https://www.youtube.com/watch?v=old",
          "keyword": "测试",
          "outputFolder": "/tmp/TubeCatchOld",
          "baseFileName": "旧历史",
          "options": {
            "exportMP4": true,
            "exportMP3": false,
            "quality": "p720"
          },
          "status": "completed",
          "progress": 1,
          "speedText": "完成",
          "commandLog": ""
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decoded = try decoder.decode(DownloadTaskItem.self, from: Data(json.utf8))

        #expect(decoded.title == "旧历史")
        #expect(decoded.createdAt <= Date())
        #expect(decoded.statusStartedAt == decoded.createdAt)
        #expect(decoded.startedAt == nil)
        #expect(decoded.completedAt == nil)
        #expect(decoded.etaText == "等待")
        #expect(decoded.sizeText == "等待")
    }

    @Test("字幕语言预设追加 live_chat 排除项")
    func subtitleLanguagePresetsAppendLiveChatExclusion() {
        #expect(SubtitleSettings(isEnabled: true, languagePreset: .chineseAndEnglish).subLanguages(for: .youtube) == "zh-Hans,zh-Hant,zh,en,en-US,en-GB,-live_chat")
        #expect(SubtitleSettings(isEnabled: true, languagePreset: .chineseOnly).subLanguages(for: .youtube) == "zh-Hans,zh-Hant,zh,-live_chat")
        #expect(SubtitleSettings(isEnabled: true, languagePreset: .englishOnly).subLanguages(for: .youtube) == "en,en-US,en-GB,-live_chat")
        #expect(SubtitleSettings(isEnabled: true, languagePreset: .custom, customLanguages: "ja, en, -live_chat").subLanguages(for: .youtube) == "ja,en,-live_chat")
    }

    private static func makeTask(title: String) -> DownloadTaskItem {
        DownloadTaskItem(
            platform: .youtube,
            title: title,
            sourceURL: URL(string: "https://www.youtube.com/watch?v=\(UUID().uuidString)")!,
            keyword: "测试",
            outputFolder: URL(fileURLWithPath: "/tmp/TubeCatchSort"),
            baseFileName: title,
            options: DownloadOptions(exportMP4: true, exportMP3: false, quality: .p720)
        )
    }

    private static func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }
}
