import Foundation
import Testing
@testable import TubeCatchCore

/// Explicitly enabled only; uses the app's already imported platform cookies, never reads a browser profile.
struct SocialVideoSearchLiveTests {
    @Test("Cookie 搜索及两条真实视频下载验收", .enabled(if: ProcessInfo.processInfo.environment["TUBECATCH_SOCIAL_SEARCH_LIVE"] == "1"),
          arguments: [PlatformType.instagram, .tiktok].filter {
              let selected = ProcessInfo.processInfo.environment["TUBECATCH_SOCIAL_SEARCH_PLATFORM"]
              return selected == nil || selected == $0.rawValue
          })
    func searchAndDownload(_ platform: PlatformType) async throws {
        let env = ProcessInfo.processInfo.environment
        let override = env["TUBECATCH_\(platform.rawValue.uppercased())_COOKIES"]
        let file = override.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TubeCatch/\(platform.rawValue)-cookies.txt")
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw SocialVideoSearchError.cookiesRequired(platform)
        }
        let bookmark = try file.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let auth = SocialVideoAuthSettings(platform: platform, cookiesFileBookmark: bookmark)
        let query = env["TUBECATCH_SOCIAL_SEARCH_QUERY"] ?? "coffee"
        let response = try await SocialVideoSearchService().search(keyword: query, platform: platform, auth: auth, maxResults: 6)
        #expect(response.videos.count >= 2)
        let tools = await ToolDetector().detect()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatch-social-search-live/\(platform.folderName)")
        for (index, video) in response.videos.prefix(2).enumerated() {
            let task = DownloadTaskItem(platform: platform, videoID: video.id, title: video.title, sourceURL: video.url,
                keyword: query, outputFolder: root.appendingPathComponent("\(index + 1)"), baseFileName: "acceptance",
                options: DownloadOptions(socialVideoAuthSettings: auth))
            let result: DownloadResult
            do { result = try await YTDLPDownloadService().download(task: task, toolStatus: tools) }
            catch { throw SocialVideoLinkError.failed(error.localizedDescription) }
            #expect(FileManager.default.fileExists(atPath: result.outputFolder.appendingPathComponent("acceptance.mp4").path))
        }
        print("Cookie search acceptance: platform=\(platform.rawValue) count=\(response.videos.count) downloads=\(min(response.videos.count, 2))")
    }
}
