import AppKit
import SwiftUI
import TubeCatchCore

struct DownloadsView: View {
    @ObservedObject var store: AppStore
    @State private var errorLogDocument: DownloadErrorLogDocument?
    @State private var showsErrorLogExporter = false
    @State private var isPreparingErrorLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()

            taskList
        }
        .navigationTitle("下载")
        .onAppear {
            store.refreshDownloadFileStates()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshDownloadFileStates()
        }
        .fileExporter(isPresented: $showsErrorLogExporter, document: errorLogDocument,
                      contentType: .plainText, defaultFilename: "TubeCatch-error-log.txt") { result in
            switch result {
            case .success(let url):
                store.notice = "错误日志已保存：\(url.lastPathComponent)"
            case .failure(let error):
                store.notice = "无法保存错误日志：\(error.localizedDescription)"
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    store.pauseAllDownloads()
                } label: {
                    Label("全部暂停", systemImage: "pause.fill")
                }
                .disabled(store.downloadTasks.isEmpty || store.isQueuePaused)

                Button {
                    store.resumeDownloads()
                } label: {
                    Label("继续下载", systemImage: "play.fill")
                }
                .disabled(store.downloadTasks.isEmpty || !store.isQueuePaused)

                Button {
                    store.retryFailedDownloads()
                } label: {
                    Label("重试失败", systemImage: "arrow.clockwise")
                }
                .disabled(!store.downloadTasks.contains { $0.status == .failed })

                Button {
                    store.refillFailedSubtitles()
                } label: {
                    Label("补齐失败字幕", systemImage: "text.bubble")
                }
                .disabled(!store.canRefillFailedSubtitles || store.isRefillingSubtitles)

                Button(role: .destructive) {
                    store.cancelAllDownloads()
                } label: {
                    Label("取消全部", systemImage: "xmark.circle")
                }
                .disabled(!store.hasCancellableDownloads)

                Button(role: .destructive) {
                    store.deleteAllDownloadRecords()
                } label: {
                    Label("删除全部", systemImage: "trash")
                }
                .disabled(store.downloadTasks.isEmpty)

                ProgressView(value: store.overallProgress)
                    .frame(width: 240)

                Text("已完成 \(store.completedCount) / \(store.downloadTasks.count)")
                    .foregroundStyle(.secondary)

                if store.isDownloading {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer()
            }

            HStack(spacing: 12) {
                Button {
                    store.selectAllDownloadTasks()
                } label: {
                    Label("全选", systemImage: "checklist")
                }
                .disabled(!store.canSelectAllDownloadTasks)

                Button {
                    store.clearDownloadTaskSelection()
                } label: {
                    Label("清空选择", systemImage: "xmark.square")
                }
                .disabled(store.selectedDownloadCount == 0)

                Button(role: .destructive) {
                    store.cancelSelectedDownloads()
                } label: {
                    Label("取消选中", systemImage: "xmark.circle")
                }
                .disabled(store.selectedCancellableDownloadCount == 0)

                Button(role: .destructive) {
                    store.deleteSelectedDownloadRecords()
                } label: {
                    Label("删除选中", systemImage: "trash")
                }
                .disabled(store.selectedDownloadCount == 0)

                Text("已选 \(store.selectedDownloadCount) / \(store.downloadTasks.count)")
                    .foregroundStyle(.secondary)

                Button {
                    store.chooseDownloadRootFolder()
                } label: {
                    Label("下载位置", systemImage: "folder")
                }

                Spacer()

                Button {
                    exportErrorLog(store.downloadTasks.filter(DownloadErrorReport.includes))
                } label: {
                    Label("导出错误日志", systemImage: "square.and.arrow.up")
                }
                .disabled(isPreparingErrorLog || !store.downloadTasks.contains(where: DownloadErrorReport.includes))
                .help("保存下载页中所有失败及有警告的记录")
            }

            if store.subtitleStableModeActive {
                Label("带字幕下载会依次完成，所需时间可能更长。", systemImage: "text.badge.checkmark")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Text(store.notice)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(20)
    }

    private var taskList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if store.displayedDownloadTasks.isEmpty {
                    ContentUnavailableView(
                        "暂无下载任务",
                        systemImage: "tray",
                        description: Text("从搜索页选择视频后加入队列。")
                    )
                    .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    ForEach(store.displayedDownloadTasks) { task in
                        DownloadTaskRow(
                            task: task,
                            isSelected: store.isDownloadTaskSelected(task),
                            onSelectionChanged: { isSelected in
                                store.setDownloadTaskSelection(task, isSelected: isSelected)
                            },
                            onRetry: { store.retry(task) },
                            onRetryLater: { store.retryLater(task) },
                            onChooseCookiesAndRetry: { store.presentYouTubeLogin() },
                            onRetryDouyinWithChrome: { store.retryDouyinWithChrome(task) },
                            onRevalidateDouyinAndRetry: { store.revalidateDouyinAndRetry(task) },
                            onOpenDouyinAuthSettings: { store.openDouyinAuthSettings() },
                            onOpenDouyinChromeLogin: { store.handleDouyinHeaderAction() },
                            onCancel: { store.cancel(task) },
                            onOpenFolder: { store.openFolder(task) },
                            onExportError: { exportErrorLog([task]) },
                            onDeleteRecord: { store.deleteDownloadRecord(task) }
                        )
                    }
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity)
    }

    private func exportErrorLog(_ tasks: [DownloadTaskItem]) {
        guard !tasks.isEmpty, !isPreparingErrorLog, !showsErrorLogExporter else { return }
        isPreparingErrorLog = true
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
        Task {
            let report = await Task.detached(priority: .userInitiated) {
                DownloadErrorReport.text(for: tasks, version: version)
            }.value
            errorLogDocument = DownloadErrorLogDocument(text: report)
            isPreparingErrorLog = false
            showsErrorLogExporter = true
        }
    }
}

private struct DownloadTaskRow: View {
    let task: DownloadTaskItem
    let isSelected: Bool
    let onSelectionChanged: (Bool) -> Void
    let onRetry: () -> Void
    let onRetryLater: () -> Void
    let onChooseCookiesAndRetry: () -> Void
    let onRetryDouyinWithChrome: () -> Void
    let onRevalidateDouyinAndRetry: () -> Void
    let onOpenDouyinAuthSettings: () -> Void
    let onOpenDouyinChromeLogin: () -> Void
    let onCancel: () -> Void
    let onOpenFolder: () -> Void
    let onExportError: () -> Void
    let onDeleteRecord: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Toggle(
                    isOn: Binding(
                        get: { isSelected },
                        set: { onSelectionChanged($0) }
                    )
                ) {
                    EmptyView()
                }
                .labelsHidden()
                .toggleStyle(.checkbox)
                .help("选择记录")

                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title)
                        .font(.headline)
                        .lineLimit(2)

                    Text(task.platform.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text(task.status.title)
                    .font(.callout)
                    .foregroundStyle(task.status.tint)
                    .fixedSize(horizontal: true, vertical: false)
            }

            phaseContent

            subtitleContent

            if let errorMessage = task.errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            HStack {
                Button {
                    onOpenFolder()
                } label: {
                    Label("打开文件夹", systemImage: "folder")
                }

                if task.status == .failed {
                    Button {
                        onRetry()
                    } label: {
                        Label("失败重试", systemImage: "arrow.clockwise")
                    }
                }

                if isYouTubeAuthBlocked {
                    Button {
                        onRetryLater()
                    } label: {
                        Label("稍后重试", systemImage: "clock.arrow.circlepath")
                    }

                    Button {
                        onChooseCookiesAndRetry()
                    } label: {
                        Label("去登录 YouTube", systemImage: "person.crop.circle.badge.checkmark")
                    }
                }

                if isDouyinAnonymousAuthBlocked {
                    Button {
                        onRetryDouyinWithChrome()
                    } label: {
                        Label("登录并重试", systemImage: "checkmark.shield")
                    }

                    Button {
                        onOpenDouyinAuthSettings()
                    } label: {
                        Label("更换浏览器", systemImage: "globe")
                    }
                }

                if task.options.usesDouyinChromeDownload,
                   task.errorMessage == DouyinChromeError.loginRequired.localizedDescription || task.statusMessage?.contains("等待抖音登录") == true {
                    Button("打开抖音登录", action: onOpenDouyinChromeLogin)
                }

                if isDouyinBrowserAuthBlocked {
                    Button {
                        onRevalidateDouyinAndRetry()
                    } label: {
                        Label("更新登录并重试", systemImage: "arrow.triangle.2.circlepath")
                    }

                    Button {
                        onOpenDouyinAuthSettings()
                    } label: {
                        Label("更换浏览器", systemImage: "globe")
                    }
                }

                if task.status.canCancel {
                    Button {
                        onCancel()
                    } label: {
                        Label("取消", systemImage: "xmark.circle")
                    }
                }

                if DownloadErrorReport.includes(task) {
                    Button("导出日志", systemImage: "square.and.arrow.up", action: onExportError)
                        .help("保存这条记录的错误日志")
                }

                Button(role: .destructive) {
                    onDeleteRecord()
                } label: {
                    Label("删除记录", systemImage: "trash")
                }
                .help("只删除列表记录，不删除本地文件")

                Spacer()

                if let completedAt = task.completedAt {
                    Text(completedAt, style: .time)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch task.status {
        case .queued:
            statusLine(task.statusMessage ?? "等待下载...", systemImage: "clock")
        case .preparing:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(task.processWarningMessage ?? task.statusMessage ?? "正在准备下载...")
                        .lineLimit(2)
                        .layoutPriority(1)
                }
                .font(.callout)
                .foregroundStyle(task.processWarningMessage == nil ? Color.secondary : Color.orange)
            }
        case .downloading:
            VStack(alignment: .leading, spacing: 8) {
                if isProgressIndeterminate {
                    ProgressView().controlSize(.small)
                } else {
                    ProgressView(value: task.progress)
                }
                metricsGrid
            }
        case .postProcessing:
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: task.progress)
                statusLine("正在完成下载...", systemImage: "arrow.triangle.2.circlepath")
            }
        case .verifyingFinalFile:
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: task.progress)
                statusLine("正在完成下载...", systemImage: "checkmark.seal")
            }
        case .cleaningTempFiles:
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: task.progress)
                statusLine("正在完成下载...", systemImage: "sparkles")
            }
        case .completed:
            statusLine("下载完成，文件已保存。", systemImage: "checkmark.circle")
        case .completedWithWarning:
            statusLine(task.subtitleStatus.isFailure ? "视频已完成，字幕未能下载。" : "下载完成。", systemImage: "exclamationmark.triangle")
        case .failed:
            statusLine("下载失败。", systemImage: "xmark.octagon")
        case .cancelled:
            statusLine("已取消。", systemImage: "xmark.circle")
        }
    }

    @ViewBuilder
    private var subtitleContent: some View {
        if task.options.subtitleSettings.isEnabled || task.subtitleStatus != .notRequested {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: subtitleIcon)
                    .foregroundStyle(subtitleTint)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.subtitleStatus.title)
                        .lineLimit(2)
                        .layoutPriority(1)
                    if let failureReason = task.subtitleFailureReason,
                       task.subtitleStatus.isFailure {
                        Text(failureReason)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                    if let retryAfter = task.subtitleRetryAfter,
                       task.subtitleStatus.isFailure {
                        Text("可重试时间：\(retryAfter.formatted(date: .omitted, time: .shortened))")
                            .foregroundStyle(.secondary)
                    }
                    if !task.subtitleFiles.isEmpty {
                        Text(task.subtitleFiles.map(\.lastPathComponent).joined(separator: " / "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
            }
            .font(.callout)
        }
    }

    private var subtitleIcon: String {
        switch task.subtitleStatus {
        case .downloaded:
            return "text.badge.checkmark"
        case .failed:
            return "exclamationmark.triangle"
        case .downloading:
            return "text.bubble"
        case .notFound:
            return "text.badge.xmark"
        case .notRequested, .pending:
            return "text.bubble"
        }
    }

    private var subtitleTint: Color {
        switch task.subtitleStatus {
        case .downloaded:
            return .green
        case .failed:
            return .orange
        case .downloading:
            return .blue
        case .notFound:
            return .secondary
        case .notRequested, .pending:
            return .secondary
        }
    }

    private var metricsGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.adaptive(minimum: 190), alignment: .leading)
            ],
            alignment: .leading,
            spacing: 8
        ) {
            DownloadMetric(title: "进度", value: isProgressIndeterminate ? "总大小未知" : "\(Int(task.progress * 100))%", systemImage: "speedometer")
            DownloadMetric(title: "速度", value: task.speedText, systemImage: "gauge.with.dots.needle.67percent")
            DownloadMetric(title: "ETA", value: task.etaText, systemImage: "timer")
            DownloadMetric(title: "大小", value: task.sizeText, systemImage: "internaldrive")
        }
    }

    private var isProgressIndeterminate: Bool {
        task.options.usesDouyinChromeDownload && task.status == .downloading && task.totalBytes == nil
    }

    private var isYouTubeAuthBlocked: Bool {
        guard task.platform == .youtube else { return false }
        let combined = combinedAuthText
        return combined.contains("需要登录后下载")
            || combined.contains("YouTube 登录状态已失效")
    }

    private var isDouyinAnonymousAuthBlocked: Bool {
        guard task.platform == .douyin else { return false }
        let combined = combinedAuthText
        return combined.contains("需要登录后下载")
    }

    private var isDouyinBrowserAuthBlocked: Bool {
        guard task.platform == .douyin else { return false }
        let combined = combinedAuthText
        return combined.contains("无法读取浏览器登录状态")
            || combined.contains("登录状态已失效")
    }

    private var combinedAuthText: String {
        let combined = [
            task.errorMessage,
            task.subtitleFailureReason,
            task.statusMessage
        ]
        .compactMap { $0 }
        .joined(separator: "\n")
        return combined + "\n" + task.commandLog
    }

    private func statusLine(_ text: String, systemImage: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(task.status.tint)
            Text(text)
                .lineLimit(2)
                .layoutPriority(1)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

private struct DownloadMetric: View {
    let title: String
    let value: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .frame(width: 16)
                .foregroundStyle(.secondary)
            Text("\(title)：")
                .fontWeight(.medium)
                .fixedSize(horizontal: true, vertical: false)
            Text(value)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)
    }
}

private extension DownloadStatus {
    var tint: Color {
        switch self {
        case .queued:
            return .secondary
        case .preparing:
            return .orange
        case .downloading:
            return .blue
        case .postProcessing:
            return .purple
        case .verifyingFinalFile:
            return .teal
        case .cleaningTempFiles:
            return .teal
        case .completed:
            return .green
        case .completedWithWarning:
            return .orange
        case .failed:
            return .red
        case .cancelled:
            return .secondary
        }
    }
}
