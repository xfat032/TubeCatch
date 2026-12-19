import Foundation
import Testing
import TubeCatchCore
@testable import TubeCatch

/// Opt-in acceptance through the actual search, selection and download queue in a fresh guest workspace.
@MainActor
struct TikTokGuestLiveTests {
    @Test("TikTok 游客搜索或链接解析，勾选后真实下载", .enabled(if: ["search", "links"].contains(
        ProcessInfo.processInfo.environment["TUBECATCH_TIKTOK_GUEST_LIVE"] ?? "")))
    func downloadSelected() async throws {
        let env = ProcessInfo.processInfo.environment
        let suite = "TubeCatch-guest-live-\(UUID())"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppStore(downloadRoot: root, logger: AppLogger(directory: root.appendingPathComponent("logs")),
                             historyStore: DownloadTaskHistoryStore(directory: root.appendingPathComponent("history")),
                             socialVideo: SocialVideoStore(defaults: defaults, directory: root),
                             performsStartupChecks: false)
        do {
            store.toolStatus = await ToolDetector().detect()
            store.setPlatform(.tiktok)
            try #require(store.socialVideo.tikTokMode == .guest)
            let search = env["TUBECATCH_TIKTOK_GUEST_LIVE"] == "search"
            if search {
                store.searchKeyword = env["TUBECATCH_SOCIAL_SEARCH_QUERY"] ?? "latte art"
                store.runSearch()
            } else {
                store.socialVideo.links[.tiktok] = env["TUBECATCH_TIKTOK_URL"]
                    ?? "https://www.tiktok.com/@patroxofficial/video/6742501081818877190"
                store.resolveSocialVideoLinks()
            }
            try await waitUntilIdle(seconds: 110) { store.isSearching }
            if let failure = store.searchError { Issue.record(Comment(rawValue: failure)) }
            print("TikTok guest results=\(store.visibleVideos.count) workspace=\(root.path)")
            try #require(store.visibleVideos.count >= (search ? 2 : 1))
            if search { #expect(store.selectedVideoIDs.isEmpty) }
            store.selectAllVisible()
            #expect(store.selectedCount == store.selectableCount)
            store.invertVisibleSelection()
            #expect(store.selectedVideoIDs.isEmpty)
            let count = min(2, store.visibleVideos.count)
            for item in store.visibleVideos.prefix(count) { store.setVideo(item.id, selected: true) }
            store.enqueueSelectedVideos()
            try #require(store.downloadTasks.count == count)
            try await waitUntilIdle(seconds: 240) { store.downloadTasks.contains { $0.status.canCancel } }
            for task in store.downloadTasks {
                print("TikTok guest status=\(task.status.rawValue) retries=\(task.automaticRetryCount) MP4=\(task.hasMP4)")
                if let message = task.errorMessage { Issue.record(Comment(rawValue: message)) }
                #expect(task.options.socialVideoAuthSettings == nil)
                #expect(!task.commandLog.contains("--cookies"))
                #expect(task.hasMP4)
            }
            #expect(store.completedCount == count)
            await store.shutdown()
        } catch {
            await store.shutdown()
            throw error
        }
    }

    private func waitUntilIdle(seconds: Int, whileBusy: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while whileBusy() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(250)) }
        try #require(!whileBusy())
    }
}
