import Foundation
import Testing
@testable import TubeCatchCore

/// Opt-in anonymous public-video acceptance; never reads a browser profile or stored login state.
struct SocialVideoLiveTests {
    @Test("真实公开视频解析与 MP4 下载", .enabled(if: ProcessInfo.processInfo.environment["TUBECATCH_SOCIAL_LIVE"] == "1"),
          arguments: [PlatformType.instagram, .tiktok])
    func liveDownload(_ platform: PlatformType) async throws {
        let env = ProcessInfo.processInfo.environment
        let defaults = platform == .instagram ? "https://www.instagram.com/reel/Chunk8-jurw/"
            : "https://www.tiktok.com/@patroxofficial/video/6742501081818877190"
        let input = env["TUBECATCH_\(platform.rawValue.uppercased())_URL"] ?? defaults
        let response = try await SocialVideoLinkService().resolveLinks(input, platform: platform)
        guard let video = response.videos.first else {
            throw SocialVideoLinkError.failed(response.failedLinks.first?.message ?? "没有获得视频")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatch-social-live/\(platform.folderName)")
        let tools = await ToolDetector().detect()
        let task = DownloadTaskItem(platform: platform, videoID: video.id, title: video.title, sourceURL: video.url,
            keyword: "Links", outputFolder: root, baseFileName: "acceptance", options: DownloadOptions())
        let result = try await YTDLPDownloadService().download(task: task, toolStatus: tools)
        #expect(FileManager.default.fileExists(atPath: result.outputFolder.appendingPathComponent("acceptance.mp4").path))
        print("Social live completed: \(platform.title), duration=\(video.durationSeconds)s, output=\(result.outputFolder.path)")
    }
}
