import Foundation
import Testing
@testable import TubeCatchCore

/// Explicit local website acceptance; normal tests never open the user's dedicated profile.
struct DouyinAuthorLiveTests {
    @Test("作者主页真实读取", .enabled(if: ProcessInfo.processInfo.environment["TUBECATCH_AUTHOR_LIVE"] == "1"))
    func loadsPublicPosts() async throws {
        let service = DouyinChromeDownloadService()
        let raw = try #require(ProcessInfo.processInfo.environment["TUBECATCH_AUTHOR_URL"])
        let url = try #require(URL(string: raw))
        do {
            for mode in [DouyinAuthorLoadMode.preview, .all] {
                let page = try await service.loadAuthor(url, mode: mode) { update in
                    print("AUTHOR update videos=\(update.videos.count) scanned=\(update.scannedCount) complete=\(update.isComplete)")
                }
                #expect(!page.name.isEmpty)
                #expect(page.isComplete)
                #expect(!page.videos.isEmpty)
                #expect(page.videos.allSatisfy { $0.durationSeconds > 0 && $0.thumbnailURL != nil })
                print("AUTHOR result name=\(page.name) count=\(page.videos.count) complete=\(page.isComplete) ids=\(page.videos.map(\.id))")
            }
            await service.close()
        } catch { await service.close(); throw error }
    }
}
