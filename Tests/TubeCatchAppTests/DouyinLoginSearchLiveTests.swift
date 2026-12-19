import Foundation
import Testing
import TubeCatchCore
@testable import TubeCatch

/// Exercises the same commands as the login and search buttons, with isolated download history.
@MainActor
struct DouyinLoginSearchLiveTests {
    @Test("复用网页登录并搜索 GTA", .enabled(if: ProcessInfo.processInfo.environment["TUBECATCH_LOGIN_SEARCH_LIVE"] == "1"))
    func loginThenSearch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatchLoginSearch-\(UUID())")
        let store = AppStore(downloadRoot: root, logger: AppLogger(directory: root.appendingPathComponent("logs")),
                             historyStore: DownloadTaskHistoryStore(directory: root.appendingPathComponent("history")),
                             performsStartupChecks: false, terminateDownloadProcesses: {})
        store.douyinAuthSettings = DouyinAuthSettings()
        store.setPlatform(.douyin)
        store.handleDouyinHeaderAction()
        let loginDeadline = ContinuousClock.now + .seconds(90)
        while store.douyinChromeWaitingForLogin && ContinuousClock.now < loginDeadline {
            try await Task.sleep(for: .milliseconds(250))
        }
        #expect(store.douyinChromeVerified, "网页登录应自动更新界面状态")
        if store.douyinChromeVerified {
            store.searchKeyword = "GTA"
            store.runSearch()
            let deadline = ContinuousClock.now + .seconds(220)
            while store.isSearching && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(250))
            }
            print("GTA count=\(store.searchResults.count) verified=\(store.douyinChromeVerified) state=\(store.searchError ?? store.notice)")
            #expect(!store.isSearching && !store.searchResults.isEmpty, "\(store.searchError ?? store.notice)")
        }
        await store.shutdown()
        await DouyinChromeDownloadService.shared.close()
    }
}
