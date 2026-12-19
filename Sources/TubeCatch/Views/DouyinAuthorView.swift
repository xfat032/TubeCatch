import SwiftUI
import TubeCatchCore

/// Two author download actions share the same visible, selectable list and existing download queue.
struct DouyinAuthorView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var author: DouyinAuthorStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("作者主页").font(.headline)
            if !store.usesDouyinChromeDownload {
                HStack {
                    Text("作者主页需要使用 Chrome 登录状态。").font(.callout).foregroundStyle(.secondary)
                    Button("使用 Chrome") { store.setDouyinBrowserCookieSource(.chrome) }
                }
            }
            HStack(spacing: 10) {
                TextField("粘贴抖音作者主页链接或分享文案", text: $author.address)
                    .textFieldStyle(.roundedBorder)
                    .disabled(author.isLoading)
                    .onSubmit { load(.preview) }
                Button("进入主页") { load(.preview) }
                    .disabled(!store.usesDouyinChromeDownload || author.isLoading || author.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button { load(.all, downloadAll: true) } label: {
                    Label("一键全部下载", systemImage: "arrow.down.to.line")
                }
                .disabled(!store.usesDouyinChromeDownload || author.isLoading || author.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("浏览作者作品后勾选下载，或读取全部作品后一键下载。自动跳过已下载的视频。")
                .font(.callout).foregroundStyle(.secondary)
            if let page = author.page {
                HStack {
                    Label(page.name, systemImage: "person.crop.circle").font(.headline)
                    Spacer()
                    Text(page.isComplete ? "已读取全部" : "部分作品")
                        .font(.callout).foregroundStyle(page.isComplete ? Color.secondary : Color.orange)
                }
                Text(page.url.absoluteString).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack(spacing: 10) {
                if author.isLoading {
                    ProgressView().controlSize(.small)
                    Button("停止读取", role: .destructive) { author.cancel() }
                }
                Text(author.status).font(.callout).foregroundStyle(.secondary)
            }
            if let error = author.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange).textSelection(.enabled)
            }
            if author.page != nil {
                HStack(spacing: 10) {
                    Button("全选已加载") { author.selectAll() }.disabled(author.selectableIDs.isEmpty)
                    Button("反选") { author.invertSelection() }.disabled(author.selectableIDs.isEmpty)
                    Button("加载全部作品") { load(.all) }
                        .disabled(author.isLoading || author.page?.isComplete == true)
                    Button { author.downloadSelected(root: store.downloadRootURL, onEnqueue: enqueue) } label: {
                        Label("下载已选", systemImage: "arrow.down.to.line")
                    }.disabled(author.isLoading || author.selectedCount == 0)
                    Spacer()
                    Text("已选 \(author.selectedCount) / 已加载 \(author.videos.count) 条视频")
                        .font(.callout).foregroundStyle(.secondary)
                }
                LazyVStack(spacing: 0) {
                    ForEach(author.videos) { video in
                        VideoResultRow(video: video, selection: Binding(
                            get: { author.selectedIDs.contains(video.id) },
                            set: { author.setSelected(video.id, selected: $0) }),
                            showAuthorDetails: true, selectionEnabled: !video.isAlreadyDownloaded)
                        Divider()
                    }
                }
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func load(_ mode: DouyinAuthorLoadMode, downloadAll: Bool = false) {
        guard !author.isLoading, store.usesDouyinChromeDownload else { return }
        author.load(mode: mode, root: store.downloadRootURL, downloadAll: downloadAll,
                    onAuthenticated: { store.confirmDouyinChromeLogin() }, onEnqueue: enqueue)
    }

    private func enqueue(_ videos: [VideoItem], _ name: String) {
        store.enqueueAuthorVideos(videos, author: name)
    }
}
