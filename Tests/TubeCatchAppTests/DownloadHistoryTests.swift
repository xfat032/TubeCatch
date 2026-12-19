import Foundation
import Testing
import TubeCatchCore
@testable import TubeCatch

struct DownloadHistoryTests {
    @Test("快速连续保存保持顺序、重启可恢复且旧 JSON 可解码")
    func orderedSnapshots() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DownloadTaskHistoryStore(directory: root)
        var tasks: [DownloadTaskItem] = []
        for index in 0..<80 {
            var options = DownloadOptions()
            options.usesDouyinChromeDownload = true
            tasks.append(DownloadTaskItem(platform: .douyin, title: "\(index)", sourceURL: URL(string: "https://www.douyin.com/video/\(index)")!, keyword: "test", outputFolder: root, baseFileName: "\(index)", options: options))
            store.save(tasks)
        }
        await store.flush()
        let restored = DownloadTaskHistoryStore(directory: root).load()
        #expect(restored.map(\.id) == tasks.map(\.id))
        #expect(restored.allSatisfy { $0.options.usesDouyinChromeDownload && $0.status == .queued })
        let deleted = Set(restored.prefix(3).map(\.id))
        store.markDeletedRecordIDs(deleted)
        store.save(Array(tasks.dropFirst(3)))
        await store.flush()
        #expect(store.loadDeletedRecordIDs() == deleted)
        #expect(store.load().count == 77)
        let old = try JSONDecoder().decode(DownloadTaskItem.self, from: Data(#"{"title":"old","options":{}}"#.utf8))
        #expect(!old.options.usesDouyinChromeDownload)
        #expect(old.title == "old")
    }
}
