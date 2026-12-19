import Foundation
import Testing
import TubeCatchCore
@testable import TubeCatch

@MainActor
struct SocialVideoStoreTests {
    @Test("两个平台接入实际解析和原队列，保留失败项提示及旧平台选项隔离")
    func resolveAndEnqueue() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SocialAppTests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = UserDefaults(suiteName: "SocialAppTests-\(UUID())")!
        let social = SocialVideoStore(defaults: defaults, directory: root)
        let history = DownloadTaskHistoryStore(directory: root.appendingPathComponent("history"))
        let capture = SocialQueueCapture()
        let store = AppStore(downloadRoot: root, logger: AppLogger(directory: root.appendingPathComponent("logs")),
            historyStore: history, otherDownloader: { task in
                await capture.start(task.platform)
                try await Task.sleep(for: .milliseconds(60))
                await capture.finish(task.platform)
                return DownloadResult(commandLog: "test", outputFolder: task.outputFolder)
            }, socialVideo: social, performsStartupChecks: false, terminateDownloadProcesses: {})
        let executable = root.appendingPathComponent("extractor")
        let fixture = #"""
        #!/bin/sh
        for arg in "$@"; do
          case "$arg" in
            *bad*) echo 'ERROR: [TikTok] HTTP Error 429' >&2; exit 1 ;;
            *tiktok.com*) page='https://www.tiktok.com/@a/video/123/' ;;
            *instagram.com*) page='https://www.instagram.com/reel/abc/' ;;
          esac
        done
        printf '{"id":"abc","title":"视频","duration":8,"uploader":"作者","webpage_url":"%s","formats":[{"ext":"mp4","url":"https://cdn.test/v.mp4"}]}\n' "$page"
        """#
        try fixture.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let service = SocialVideoLinkService(ytdlpPath: executable.path)
        for platform in [PlatformType.instagram, .tiktok] {
            store.setPlatform(platform)
            social.links[platform] = platform == .instagram ? "https://instagram.com/reel/abc/"
                : "https://www.tiktok.com/@a/video/123 https://www.tiktok.com/@bad/video/456"
            // Link results must not be hidden by the duration filter left over from YouTube/Bilibili.
            store.durationFilter = .hourOrMore
            store.resolveSocialVideoLinks(service: service)
            try await settle { !store.isSearching }
            #expect(store.searchResults.count == 1)
            #expect(store.visibleVideos.count == 1)
            #expect(store.selectedVideoIDs == ["\(platform.rawValue)-abc"])
            if platform == .tiktok { #expect(store.searchError?.contains("请求过于频繁") == true) }
            store.downloadOptions.subtitleSettings.isEnabled = true
            store.enqueueSelectedVideos()
            #expect(store.downloadTasks.last?.platform == platform)
            #expect(store.downloadTasks.last?.outputFolder.path.contains("/\(platform.folderName)/Links/") == true)
            #expect(store.downloadTasks.last?.options.subtitleSettings.isEnabled == false)
            #expect(store.downloadTasks.last?.options.youtubeAuthSettings.youtubeAuthMode == YouTubeAuthMode.none)
            #expect(store.downloadTasks.last?.options.douyinAuthSettings.douyinAuthMode == .anonymous)
            store.enqueueSelectedVideos()
            #expect(store.downloadTasks.filter { $0.platform == platform }.count == 1)
        }
        try await settle { store.completedCount == 2 }
        #expect(await capture.maximum.values.allSatisfy { $0 == 1 })
        await store.shutdown()
        #expect(history.load().count == 2)
    }

    @Test("登录状态恢复独立且清除不影响另一平台")
    func authenticationPersistence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SocialAuthTests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = UserDefaults(suiteName: "SocialAuthTests-\(UUID())")!
        for platform in [PlatformType.instagram, .tiktok] {
            let file = root.appendingPathComponent("\(platform.rawValue)-cookies.txt")
            try "# Netscape HTTP Cookie File\n.\(platform.rawValue).com\tTRUE\t/\tTRUE\t0\tsessionid\tfixture\n".write(to: file, atomically: true, encoding: .utf8)
            let bookmark = try file.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            defaults.set(try JSONEncoder().encode(SocialVideoAuthSettings(platform: platform, cookiesFileBookmark: bookmark)),
                         forKey: "socialVideoAuth.\(platform.rawValue)")
        }
        let social = SocialVideoStore(defaults: defaults, directory: root)
        #expect(social.settings(for: .instagram)?.platform == .instagram)
        #expect(social.settings(for: .tiktok)?.platform == .tiktok)
        #expect(social.settings(for: .youtube) == nil)
        social.clearAuth(.instagram)
        #expect(social.settings(for: .instagram) == nil)
        #expect(social.settings(for: .tiktok) != nil)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("tiktok-cookies.txt").path))
    }

    private func settle(_ predicate: () -> Bool) async throws {
        for _ in 0..<300 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for application state")
    }

    @Test("取消浏览器导入会停止子进程，不保存认证文件")
    func cancelsBrowserImport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SocialImportTests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("started")
        let executable = root.appendingPathComponent("extractor")
        try "#!/bin/sh\ntouch '\(marker.path)'\nexec /bin/sleep 20\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let destination = root.appendingPathComponent("instagram-cookies.txt")
        let worker = Task {
            try await BrowserCookieImportService().importSocialVideoCookies(from: .chrome, platform: .instagram,
                ytdlpPath: executable.path, outputURL: destination, probeURL: URL(string: "https://instagram.com/reel/a/")!)
        }
        try await settle { FileManager.default.fileExists(atPath: marker.path) }
        let start = Date()
        worker.cancel()
        do { try await worker.value; Issue.record("Cancelled import returned success") }
        catch { #expect(error is CancellationError) }
        #expect(Date().timeIntervalSince(start) < 3)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }
}

private actor SocialQueueCapture {
    var active: [PlatformType: Int] = [:]
    var maximum: [PlatformType: Int] = [:]
    func start(_ platform: PlatformType) {
        active[platform, default: 0] += 1
        maximum[platform] = max(maximum[platform] ?? 0, active[platform] ?? 0)
    }
    func finish(_ platform: PlatformType) { active[platform, default: 0] -= 1 }
}
