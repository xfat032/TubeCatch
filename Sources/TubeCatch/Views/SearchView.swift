import SwiftUI
import TubeCatchCore

struct SearchView: View {
    @ObservedObject var store: AppStore
    @ObservedObject private var author: DouyinAuthorStore

    init(store: AppStore) {
        self.store = store
        self.author = store.douyinAuthor
    }

    private var isAuthorMode: Bool { store.selectedPlatform == .douyin && store.showsDouyinAuthor }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if store.selectedPlatform == .youtube {
                        YouTubeLoginHomeCard(store: store)
                        youtubeLinks
                    }
                    if store.selectedPlatform == .bilibili {
                        bilibiliLinks
                    }
                    if store.selectedPlatform == .douyin {
                        DouyinAuthHomeCard(store: store)
                            .disabled(author.isLoading)
                        Picker("查找方式", selection: $store.showsDouyinAuthor) {
                            Text("关键词 / 视频链接").tag(false)
                            Text("作者主页").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .disabled(store.isSearching)
                        .onChange(of: store.showsDouyinAuthor) { _, value in if !value { author.cancel() } }
                        if isAuthorMode {
                            DouyinAuthorView(store: store, author: author)
                        } else {
                            douyinLinks
                        }
                    }
                    if store.selectedPlatform.isInstagramOrTikTok {
                        SocialVideoLinksView(store: store, social: store.socialVideo, platform: store.selectedPlatform)
                    }
                    if store.selectedPlatform != .douyin && !store.selectedPlatform.isInstagramOrTikTok {
                        filters
                    }
                    if !isAuthorMode {
                        options
                        resultToolbar
                        resultList
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle("搜索")
        .sheet(isPresented: $store.isYouTubeLoginPresented) {
            YouTubeLoginSheet(store: store)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("平台", selection: Binding(
                get: { store.selectedPlatform },
                set: { store.setPlatform($0) }
            )) {
                ForEach(PlatformType.allCases) { platform in
                    Text(platform.title).tag(platform)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 460)

            HStack(spacing: 10) {
                if !isAuthorMode {
                    TextField(store.selectedPlatform.searchPlaceholder, text: $store.searchKeyword)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            if !store.isSearching {
                                store.runSearch()
                            }
                        }

                    Button {
                        store.runSearch()
                    } label: {
                        Label("搜索", systemImage: "magnifyingglass")
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(store.isSearching)
                    if store.selectedPlatform.isInstagramOrTikTok && store.isSearching {
                        Button("取消") { store.cancelSocialVideoLinks() }
                    }
                } else {
                    Text("作者作品批量下载").foregroundStyle(.secondary)
                    Spacer()
                }

                Button {
                    store.selectedSection = .downloads
                } label: {
                    Label("下载任务", systemImage: "arrow.down.circle")
                }

                if store.selectedPlatform == .youtube {
                    Button {
                        store.presentYouTubeLogin()
                    } label: {
                        Label(youtubeLoginButtonTitle, systemImage: "person.crop.circle.badge.checkmark")
                    }
                } else if store.selectedPlatform == .douyin {
                    Button {
                        store.handleDouyinHeaderAction()
                    } label: {
                        Label(store.douyinHeaderButtonTitle,
                              systemImage: (store.usesDouyinChromeDownload ? store.douyinChromeVerified : store.isDouyinValidated)
                              ? "checkmark.shield.fill" : "person.crop.circle.badge.checkmark")
                    }
                    .disabled(store.isSearching || author.isLoading)
                }
            }

            HStack(spacing: 12) {
                ProgressView(value: store.overallProgress)
                    .frame(maxWidth: 360)

                Text("已完成 \(store.completedCount) / \(store.downloadTasks.count)")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if store.isSearching {
                    ProgressView()
                        .controlSize(.small)

                    Text("正在处理 \(store.selectedPlatform.title)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if !store.notice.isEmpty {
                    Text(store.notice)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(20)
    }

    private var youtubeLoginButtonTitle: String {
        if store.youtubeAuthSettings.youtubeAuthMode == .manualCookiesFile,
           store.youtubeCookiesValidation?.isValid == true {
            return "已登录"
        }
        return "登录 YouTube"
    }

    private var bilibiliLinks: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("B站链接")
                    .font(.headline)

                Spacer()

                Button {
                    store.resolveBilibiliLinks()
                } label: {
                    Label("解析链接", systemImage: "link")
                }
                .disabled(store.isSearching)
            }

            TextEditor(text: $store.bilibiliLinksText)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 92)
                .scrollContentBackground(.hidden)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var douyinLinks: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("抖音链接")
                    .font(.headline)

                Spacer()

                if store.isSearching {
                    Button(role: .destructive) {
                        store.cancelDouyinParse()
                    } label: {
                        Label("取消", systemImage: "xmark.circle")
                    }
                }

                Button {
                    store.resolveDouyinLinks()
                } label: {
                    Label("解析链接", systemImage: "link")
                }
                .disabled(store.isSearching)
            }

            Text("支持一次粘贴多个链接或完整分享文案，TubeCatch 会自动提取有效抖音 URL。")
                .font(.callout)
                .foregroundStyle(.secondary)

            TextEditor(text: $store.douyinLinksText)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 132)
                .scrollContentBackground(.hidden)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var youtubeLinks: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("YouTube 链接")
                    .font(.headline)

                Spacer()

                Button {
                    store.resolveYouTubeLinks()
                } label: {
                    Label("解析链接", systemImage: "link")
                }
                .disabled(store.isSearching)
            }

            TextEditor(text: $store.youtubeLinksText)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 92)
                .scrollContentBackground(.hidden)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("时长筛选")
                .font(.headline)

            Picker("时长筛选", selection: $store.durationFilter) {
                ForEach(DurationFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityLabel("时长筛选")
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("下载选项")
                .font(.headline)

            HStack(spacing: 18) {
                Toggle("MP4 视频", isOn: Binding(
                    get: { true },
                    set: { _ in store.downloadOptions.exportMP4 = true }
                ))
                .disabled(true)
                if store.selectedPlatform != .douyin {
                    Toggle("同时导出 MP3", isOn: $store.downloadOptions.exportMP3)
                }

                if store.selectedPlatform == .youtube {
                    Toggle("同时下载字幕", isOn: $store.downloadOptions.subtitleSettings.isEnabled)
                }

                Picker("清晰度", selection: $store.downloadOptions.quality) {
                    ForEach(VideoQuality.allCases) { quality in
                        Text(quality.title).tag(quality)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
                .disabled(store.selectedPlatform == .douyin && store.usesDouyinChromeDownload)
            }

            if store.selectedPlatform == .douyin {
                Label(
                    store.usesDouyinChromeDownload ? "MP4 清晰度取决于 Chrome 当前可播放的视频源。" : "抖音当前只支持 MP4 批量选择下载，不导出 MP3，不处理字幕。",
                    systemImage: "info.circle"
                )
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if store.selectedPlatform == .youtube, store.downloadOptions.subtitleSettings.isEnabled {
                HStack(spacing: 12) {
                    Picker("字幕语言", selection: $store.downloadOptions.subtitleSettings.languagePreset) {
                        ForEach(SubtitleLanguagePreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 320)

                    if store.downloadOptions.subtitleSettings.languagePreset == .custom {
                        TextField("zh-Hans,zh,en", text: $store.downloadOptions.subtitleSettings.customLanguages)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                    }
                }

                Label(subtitleStableModeText, systemImage: "text.badge.checkmark")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let warning = store.ffmpegWarningText {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var subtitleStableModeText: String {
        "带字幕下载会依次完成，所需时间可能更长。"
    }

    private var resultToolbar: some View {
        HStack(spacing: 10) {
            Button("全选") {
                store.selectAllVisible()
            }

            Button("反选") {
                store.invertVisibleSelection()
            }

            Button {
                store.enqueueSelectedVideos()
            } label: {
                Label(
                    store.selectedPlatform == .douyin && !store.usesDouyinChromeDownload && store.douyinSelectionNeedsLogin
                        ? "登录并下载已选" : "下载已选",
                    systemImage: "arrow.down.to.line"
                )
            }
            .disabled(!store.canEnqueueSelection)

            Spacer()

            Text("已选 \(store.selectedCount) / 可选 \(store.selectableCount) / 当前显示 \(store.displayedCount)")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var resultList: some View {
        VStack(spacing: 0) {
            if store.isSearching {
                loadingState
            } else if let searchError = store.searchError,
                      !(store.selectedPlatform.isInstagramOrTikTok && !store.visibleVideos.isEmpty) {
                errorState(searchError)
            } else if store.visibleVideos.isEmpty {
                emptyState
            } else {
                if store.selectedPlatform.isInstagramOrTikTok, let message = store.searchError {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    Divider()
                }
                ForEach(store.visibleVideos) { video in
                    VideoResultRow(
                        video: video,
                        selection: Binding(
                            get: { store.isVideoSelected(video) },
                            set: { selected in store.setVideo(video.id, selected: selected) }
                        )
                    )
                    Divider()
                }
            }
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var loadingState: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(store.selectedPlatform == .douyin || store.selectedPlatform.isInstagramOrTikTok ? store.notice : "正在搜索 \(store.selectedPlatform.title)")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.orange)

            Text(message)
                .font(.headline)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)

            if store.selectedPlatform == .douyin,
               store.douyinProtectedFailureCount > 0 {
                HStack(spacing: 10) {
                    if store.canUseChromeRetryForDouyin {
                        Button {
                            store.retryCurrentDouyinFailuresUsingChrome()
                        } label: {
                            Label("登录并重试", systemImage: "checkmark.shield")
                        }
                    }

                    if store.canRetryProtectedDouyinItems {
                        Button {
                            store.retryProtectedDouyinItems()
                        } label: {
                            Label("重新解析需要验证的项目", systemImage: "arrow.clockwise")
                        }
                    }

                    Button {
                        store.prepareDouyinAlternateBrowserRetry()
                    } label: {
                        Label("更换浏览器", systemImage: "globe")
                    }
                }
                .padding(.top, 6)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 180)
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "暂无结果",
            systemImage: "magnifyingglass",
            description: Text(
                store.selectedPlatform.isInstagramOrTikTok
                    ? "输入关键词后搜索，或展开视频链接进行解析。"
                    : store.selectedPlatform == .douyin
                    ? "输入关键词搜索抖音视频，或粘贴视频链接。"
                    : "输入关键词后点击搜索。"
            )
        )
        .frame(maxWidth: .infinity, minHeight: 220)
    }
}

private struct YouTubeLoginHomeCard: View {
    @ObservedObject var store: AppStore

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: isLoggedIn ? "checkmark.shield.fill" : "person.crop.circle.badge.questionmark")
                .font(.title2)
                .foregroundStyle(isLoggedIn ? .green : .orange)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 4) {
                Text(isLoggedIn ? "YouTube 已验证" : "YouTube 未验证")
                    .font(.headline)
                Text(statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            Button {
                store.presentYouTubeLogin()
            } label: {
                Label(isLoggedIn ? "更新登录" : "登录 YouTube", systemImage: "person.crop.circle.badge.checkmark")
            }

            if store.youtubeAuthSettings.youtubeAuthMode == .manualCookiesFile {
                Button(role: .destructive) {
                    store.removeYouTubeCookiesFile()
                } label: {
                    Label("退出", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
        .padding(14)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var isLoggedIn: Bool {
        store.youtubeAuthSettings.youtubeAuthMode == .manualCookiesFile
            && store.youtubeCookiesValidation?.isValid == true
    }

    private var statusText: String {
        if isLoggedIn {
            return "登录状态已保存，可用于下载。"
        }
        return "部分内容需要登录后才能下载。不会上传账号信息。"
    }
}

private struct DouyinAuthHomeCard: View {
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: store.usesDouyinChromeDownload ? chromeStatusIcon : statusIcon)
                    .font(.title2)
                    .foregroundStyle(statusColor)
                    .frame(width: 30)

                VStack(alignment: .leading, spacing: 4) {
                    Text(store.usesDouyinChromeDownload ? chromeStatusTitle : statusTitle)
                        .font(.headline)
                    Text(store.usesDouyinChromeDownload ? chromeStatusDetail : store.douyinAuthStatusText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                if store.usesDouyinChromeDownload {
                    Button(store.douyinHeaderButtonTitle) { store.handleDouyinHeaderAction() }
                        .disabled(store.isSearching)
                } else {
                    actionButtons
                }
            }

            HStack(alignment: .center, spacing: 12) {
                Picker("浏览器", selection: Binding(
                    get: { store.douyinAuthSettings.douyinBrowserCookieSource },
                    set: { store.setDouyinBrowserCookieSource($0) }
                )) {
                    ForEach(BrowserCookieSource.allCases) { browser in
                        Text(browser.title).tag(browser)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 180)
                .disabled(store.isSearching)

                Spacer()
            }

            if let protectedText = store.douyinProtectedFailureText {
                Label(protectedText, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 6) {
                Label("不接收账号密码，不上传 Cookie", systemImage: "key.slash")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch store.douyinAuthSettings.douyinAuthMode {
        case .anonymous:
            HStack(spacing: 10) {
                Button {
                    store.loginOrValidateDouyin(shouldRetryProtectedFailures: false)
                } label: {
                    Label(store.douyinProtectedFailureCount > 0 ? "登录并重试" : "登录 / 验证", systemImage: "person.crop.circle.badge.checkmark")
                }
                .disabled(store.isSearching)

                if store.canUseChromeRetryForDouyin {
                    Button {
                        store.retryCurrentDouyinFailuresUsingChrome()
                    } label: {
                        Label("登录并重试", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.isSearching)
                }
            }

        case .browserCookies:
            HStack(spacing: 10) {
                Button {
                    if store.douyinProtectedFailureCount > 0 {
                        store.loginOrValidateDouyin(
                            using: store.douyinAuthSettings.douyinBrowserCookieSource,
                            shouldRetryProtectedFailures: true
                        )
                    } else {
                        store.revalidateDouyinBrowserState()
                    }
                } label: {
                    Label(store.douyinAuthState == .valid ? "更新登录" : "更新登录并重试", systemImage: "arrow.clockwise")
                }
                .disabled(store.isSearching)

                if store.canRetryProtectedDouyinItems {
                    Button {
                        store.retryProtectedDouyinItems()
                    } label: {
                        Label("重新解析需要验证的项目", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(store.isSearching)
                }

                Button(role: .destructive) {
                    store.removeDouyinAuth()
                } label: {
                    Label("退出", systemImage: "rectangle.portrait.and.arrow.right")
                }
                .disabled(store.isSearching)
            }
        }
    }

    private var chromeStatusTitle: String {
        if store.douyinChromeVerified { return "抖音已登录" }
        if store.douyinChromeWaitingForLogin { return "等待抖音登录" }
        return store.douyinChromeNeedsLogin ? "抖音需要重新登录" : "抖音登录待验证"
    }

    private var chromeStatusIcon: String {
        if store.douyinChromeVerified { return "checkmark.shield.fill" }
        return store.douyinChromeWaitingForLogin ? "hourglass" : "person.crop.circle"
    }

    private var chromeStatusDetail: String {
        if store.douyinChromeVerified { return "可以搜索、勾选并下载视频。" }
        if store.douyinChromeWaitingForLogin { return "在 Chrome 完成登录后，这里会自动确认。" }
        if store.douyinChromeNeedsLogin { return "打开抖音完成登录后，等待中的抖音下载会继续。" }
        return "下载时会复用本机保存的 Chrome 登录状态；首次使用请打开抖音登录。"
    }

    private var statusTitle: String {
        if store.douyinAuthSettings.douyinAuthMode == .anonymous {
            return "抖音未验证"
        }
        switch store.douyinAuthState {
        case .notChecked:
            return store.douyinAuthSettings.hasSelectedCookiesFile ? "抖音登录待验证" : "抖音需要登录"
        case .checking:
            return "正在验证抖音登录状态..."
        case .valid:
            return "抖音 已验证"
        case .browserReadFailed:
            return "无法读取浏览器状态"
        case .cookiesRejected:
            return store.douyinAuthSettings.hasSelectedCookiesFile ? "抖音登录状态需要更新" : "未拿到可用登录状态"
        }
    }

    private var statusIcon: String {
        if store.douyinAuthSettings.douyinAuthMode == .anonymous {
            return "person.slash"
        }
        switch store.douyinAuthState {
        case .notChecked:
            return "questionmark.shield"
        case .checking:
            return "hourglass"
        case .valid:
            return "checkmark.shield.fill"
        case .browserReadFailed:
            return "exclamationmark.lock"
        case .cookiesRejected:
            return "xmark.shield"
        }
    }

    private var statusColor: Color {
        if store.douyinAuthSettings.douyinAuthMode == .anonymous {
            return .secondary
        }
        switch store.douyinAuthState {
        case .notChecked:
            return .orange
        case .checking:
            return .blue
        case .valid:
            return .green
        case .browserReadFailed, .cookiesRejected:
            return .red
        }
    }
}

private struct YouTubeLoginSheet: View {
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "play.rectangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.red)

                VStack(alignment: .leading, spacing: 4) {
                    Text("登录 YouTube")
                        .font(.title2.bold())
                    Text("请选择已登录 YouTube 的浏览器完成登录。")
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("选择浏览器")
                    .font(.headline)

                LazyVGrid(
                    columns: [
                        GridItem(.flexible()),
                        GridItem(.flexible())
                    ],
                    spacing: 10
                ) {
                    ForEach(BrowserCookieSource.allCases) { browser in
                        Button {
                            store.importYouTubeCookiesFromBrowser(browser)
                        } label: {
                            Label(browser.title, systemImage: browser.systemImage)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isImportingBrowserCookies)
                    }
                }

                if store.isImportingBrowserCookies {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在读取浏览器登录状态...")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }

                Text("登录过程可能需要系统授权，请按提示完成。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Label("不会要求账号密码，也不会上传登录信息", systemImage: "key.slash")
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            HStack {
                Button("取消") {
                    dismiss()
                }

                Spacer()

                if store.youtubeAuthSettings.youtubeAuthMode == .manualCookiesFile {
                    Button(role: .destructive) {
                        store.removeYouTubeCookiesFile()
                    } label: {
                        Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}
