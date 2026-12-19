import Foundation
import Testing
import TubeCatchCore
@testable import TubeCatch

struct DownloadErrorReportTests {
    @Test("保留具体错误，导出时隐藏日志中的认证参数、签名链接和文件路径")
    func exportsRedactedDiagnostics() {
        var task = makeTask()
        task.status = .failed
        task.errorMessage = "平台暂时限制了请求，请稍后重试。"
        task.commandLog = """
        yt-dlp --cookies '/Users/example/account.txt' --proxy https://example.invalid
        Cookie: raw-cookie-line
        ERROR: [youtube] public_id: HTTP Error 403: Forbidden. https://cdn.example.invalid/video?sig=private-signature
        WARNING: unable to open "/Volumes/Personal Drive/Private/video.mp4"
        WARNING: request {'Cookie': 'inline-cookie', 'Authorization': 'Bearer private-bearer'}
        ERROR: check --cookies '/somewhere/another-private-path.txt'
        [Process] exitCode=1
        """

        let report = DownloadErrorReport.text(for: [task], version: "0.4.35")
        #expect(report.contains("TubeCatch 0.4.35"))
        #expect(report.contains("平台暂时限制了请求"))
        #expect(report.contains("HTTP Error 403: Forbidden"))
        #expect(report.contains("作品 ID：public_id"))
        #expect(report.contains("[Process] exitCode=1"))
        for secret in ["raw-cookie-line", "private-signature", "inline-cookie", "private-bearer",
                       "Personal Drive", "another-private-path", "account.txt", "cdn.example.invalid"] {
            #expect(!report.contains(secret))
        }
    }

    @Test("批量导出包含字幕失败和旧失败记录")
    func exportsOlderFailuresAndSubtitles() {
        var oldFailure = makeTask()
        oldFailure.status = .failed
        var subtitleFailure = makeTask()
        subtitleFailure.status = .completedWithWarning
        subtitleFailure.subtitleStatus = .failed(reason: "字幕限流")
        subtitleFailure.subtitleFailureReason = "HTTP Error 429"
        let tasks = [oldFailure, subtitleFailure, makeTask()].filter(DownloadErrorReport.includes)

        let report = DownloadErrorReport.text(for: tasks, version: "0.4.35")
        #expect(report.contains("记录数：2"))
        #expect(report.contains("这条记录没有保留可导出的技术明细。"))
        #expect(report.contains("字幕提示：HTTP Error 429"))
    }

    private func makeTask() -> DownloadTaskItem {
        DownloadTaskItem(platform: .youtube, videoID: "public_id", title: "测试视频",
                         sourceURL: URL(string: "https://www.youtube.com/watch?v=public_id&token=unused")!,
                         keyword: "测试", outputFolder: URL(fileURLWithPath: "/tmp/TubeCatchTests"),
                         baseFileName: "测试视频", options: DownloadOptions())
    }
}
