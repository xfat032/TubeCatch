import Foundation
import TubeCatchCore

/// Owns author browsing and selection; only a confirmed complete list may auto-enqueue all videos.
@MainActor
final class DouyinAuthorStore: ObservableObject {
    @Published var address = ""
    @Published private(set) var page: DouyinAuthorPage?
    @Published private(set) var selectedIDs: Set<String> = []
    @Published private(set) var isLoading = false
    @Published private(set) var status = "粘贴作者主页链接，浏览勾选或下载全部公开视频。"
    @Published private(set) var error: String?
    private let loader: any DouyinAuthorLoading
    private let downloadedIDs: @Sendable (URL) async -> Set<String>
    private var worker: Task<Void, Never>?
    private var requestID = UUID()
    private var requestedURL: URL?

    init(loader: any DouyinAuthorLoading = DouyinChromeDownloadService.shared,
         downloadedIDs: @escaping @Sendable (URL) async -> Set<String> = DouyinAuthorDownloadedFiles.identifiers) {
        self.loader = loader
        self.downloadedIDs = downloadedIDs
    }

    var videos: [VideoItem] { page?.videos ?? [] }
    var selectableIDs: Set<String> { Set(videos.filter { !$0.isAlreadyDownloaded && $0.isSelectableForDownload }.map(\.id)) }
    var selectedCount: Int { selectedIDs.intersection(selectableIDs).count }

    func setSelected(_ id: String, selected: Bool) {
        guard selectableIDs.contains(id) else { selectedIDs.remove(id); return }
        if selected { selectedIDs.insert(id) } else { selectedIDs.remove(id) }
    }
    func selectAll() { selectedIDs = selectableIDs }
    func invertSelection() { selectedIDs = selectableIDs.subtracting(selectedIDs) }

    func markDownloaded(_ id: String?) {
        guard let id, let index = page?.videos.firstIndex(where: { $0.id == id }) else { return }
        page?.videos[index].isAlreadyDownloaded = true
        selectedIDs.remove(id)
    }

    func load(mode: DouyinAuthorLoadMode, root: URL, downloadAll: Bool = false,
              onAuthenticated: @escaping @MainActor () -> Void = {},
              onEnqueue: @escaping @MainActor ([VideoItem], String) -> Void) {
        let url: URL
        do { url = try DouyinAuthorAddress.parse(address) }
        catch { self.error = error.localizedDescription; return }
        let previous = worker
        previous?.cancel()
        let id = UUID()
        requestID = id
        if requestedURL != url { page = nil; selectedIDs = [] }
        requestedURL = url
        page?.isComplete = false
        isLoading = true
        error = nil
        status = downloadAll ? "正在读取全部作品，读完后加入下载队列…" : "正在读取作者主页…"
        worker = Task {
            defer { if requestID == id { isLoading = false; worker = nil } }
            await previous?.value
            do {
                try Task.checkCancellation()
                let completed = await downloadedIDs(root)
                try Task.checkCancellation()
                let result = try await loader.loadAuthor(url, mode: mode, onUpdate: { snapshot in
                    await self.receive(snapshot, completed: completed, request: id)
                })
                try Task.checkCancellation()
                guard requestID == id else { return }
                onAuthenticated()
                receive(result, completed: completed, request: id)
                if downloadAll {
                    guard result.isComplete else {
                        error = "尚未确认读取全部作品，未启动全部下载。可重试读取，或勾选已加载的视频下载。"
                        return
                    }
                    await enqueue(result.videos, root: root, request: id, onEnqueue: onEnqueue)
                }
            } catch {
                guard requestID == id else { return }
                if Task.isCancelled || DownloadRetryPolicy.isCancellation(error) {
                    status = "已停止读取，保留 \(videos.count) 条视频，可继续勾选下载。"
                } else {
                    self.error = error.localizedDescription
                    status = "读取未完成，已保留 \(videos.count) 条视频。"
                }
            }
        }
    }

    func downloadSelected(root: URL, onEnqueue: @escaping @MainActor ([VideoItem], String) -> Void) {
        guard !isLoading, selectedCount > 0 else { return }
        let chosen = videos.filter { selectedIDs.contains($0.id) }
        let id = UUID()
        requestID = id
        isLoading = true
        error = nil
        status = "正在检查已下载作品…"
        worker = Task {
            defer { if requestID == id { isLoading = false; worker = nil } }
            await enqueue(chosen, root: root, request: id, onEnqueue: onEnqueue)
        }
    }

    func cancel() {
        guard let worker else { return }
        status = "正在停止读取…"
        worker.cancel()
    }

    func shutdown() async {
        let worker = worker
        worker?.cancel()
        await worker?.value
    }

    private func receive(_ snapshot: DouyinAuthorPage, completed: Set<String>, request: UUID) {
        guard requestID == request, !Task.isCancelled else { return }
        var snapshot = snapshot
        snapshot.videos = snapshot.videos.map { video in
            var video = video
            video.isAlreadyDownloaded = completed.contains(video.id)
            return video
        }
        page = snapshot
        selectedIDs.formIntersection(selectableIDs)
        let skipped = max(0, snapshot.scannedCount - snapshot.videos.count)
        let suffix = skipped > 0 ? "，跳过 \(skipped) 条图文或非视频作品" : ""
        status = snapshot.isComplete
            ? "已读取全部可访问作品：\(snapshot.videos.count) 条视频\(suffix)。"
            : "已加载 \(snapshot.videos.count) 条视频\(suffix)，尚未确认全部。"
        if let warning = snapshot.warning { error = warning }
    }

    private func enqueue(_ candidates: [VideoItem], root: URL, request: UUID,
                         onEnqueue: @MainActor ([VideoItem], String) -> Void) async {
        guard !candidates.isEmpty else { status = "该主页没有可下载的视频作品。"; return }
        let completed = await downloadedIDs(root)
        guard requestID == request, !Task.isCancelled else { return }
        if let page { receive(page, completed: completed, request: request) }
        var seen = Set<String>()
        let pending = candidates.filter { $0.isSelectableForDownload && !completed.contains($0.id) && seen.insert($0.id).inserted }
        guard !pending.isEmpty else {
            status = "所选作品已下载，无需重复下载。"
            return
        }
        onEnqueue(pending, page?.name ?? "作者主页")
        selectedIDs.subtract(pending.map(\.id))
        status = "已提交 \(pending.count) 条视频，跳过 \(candidates.count - pending.count) 条已下载或重复作品。"
    }
}

/// Reads the flat Douyin output directory once, including files whose titles have since changed.
enum DouyinAuthorDownloadedFiles {
    static func identifiers(root: URL) async -> Set<String> {
        await Task.detached(priority: .utility) {
            let folder = FolderPlanner.planDouyinFolder(rootURL: root, title: "", videoID: "").videoFolder
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])) ?? []
            let pattern = try? NSRegularExpression(pattern: #"\[(\d{8,25})\]\.mp4$"#)
            return Set(files.compactMap { file -> String? in
                guard let match = pattern?.firstMatch(in: file.lastPathComponent, range: NSRange(file.lastPathComponent.startIndex..., in: file.lastPathComponent)),
                      let range = Range(match.range(at: 1), in: file.lastPathComponent),
                      let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                      values.isRegularFile == true, (values.fileSize ?? 0) > 0 else { return nil }
                return "douyin-" + file.lastPathComponent[range]
            })
        }.value
    }
}
