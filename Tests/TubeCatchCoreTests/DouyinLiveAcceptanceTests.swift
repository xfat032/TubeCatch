import Foundation
import Testing
@testable import TubeCatchCore

/// Explicit local acceptance only; normal tests never contact Douyin or open the user's profile.
struct DouyinLiveAcceptanceTests {
    @Test("真实 Chrome MP4 验收（需显式启用并退出 TubeCatch）", .enabled(if: ProcessInfo.processInfo.environment["TUBECATCH_LIVE_ACCEPTANCE"] == "1"))
    func liveDownload() async throws {
        let service = DouyinChromeDownloadService()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatch-live-\(UUID())")
        var options = DownloadOptions()
        options.usesDouyinChromeDownload = true
        let task = DownloadTaskItem(platform: .douyin, videoID: "douyin-7708371848757871973", title: "麻将验收", sourceURL: URL(string: "https://www.douyin.com/video/7708371848757871973")!,
                                    keyword: "麻将", outputFolder: root, baseFileName: "麻将验收 [7708371848757871973]", options: options)
        do {
            let result = try await service.download(task: task, onProgress: { progress in
                print("Live bytes=\(progress.downloadedBytes ?? 0) total=\(progress.totalBytes ?? -1)")
            }, onDiagnostic: { print($0.logLine) })
            let file = result.outputFolder.appendingPathComponent(task.baseFileName).appendingPathExtension("mp4")
            #expect(FileManager.default.fileExists(atPath: file.path))
            print("Live MP4: \(file.path)")
            await service.close()
        } catch {
            await service.close()
            throw error
        }
    }
}
