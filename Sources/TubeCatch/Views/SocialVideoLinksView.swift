import SwiftUI
import TubeCatchCore

/// Cookie verification and the optional link input share the native search result/download workflow.
struct SocialVideoLinksView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var social: SocialVideoStore
    let platform: PlatformType
    @State private var showsLinks = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if platform == .tiktok {
                Picker("访问方式", selection: Binding(get: { social.tikTokMode }, set: { store.setTikTokMode($0) })) {
                    Text("游客模式").tag(TikTokAccessMode.guest)
                    Text("Cookie 模式").tag(TikTokAccessMode.cookies)
                }
                .pickerStyle(.segmented)
                .frame(width: 320)
                .disabled(store.isSearching || social.isBusy)
            }
            if platform == .tiktok && social.tikTokMode == .guest {
                Label("无需登录，优先搜索 TikTok 公开主题页。也可展开「视频链接」批量粘贴。", systemImage: "person")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                cookieControls
            }
            Divider()
            DisclosureGroup("视频链接", isExpanded: $showsLinks) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(platform == .instagram ? "支持 Reel、视频帖及多条分享文案。" : "支持视频长链接、分享短链接及多条分享文案。")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button { store.resolveSocialVideoLinks() } label: { Label("解析链接", systemImage: "link") }
                            .disabled(store.isSearching || social.isBusy)
                    }
                    TextEditor(text: Binding(get: { social.links[platform] ?? "" }, set: { social.links[platform] = $0 }))
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 100)
                        .scrollContentBackground(.hidden)
                        .background(.regularMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .padding(.top, 8)
            }
        }
    }

    @ViewBuilder
    private var cookieControls: some View {
        HStack {
            Label("\(platform.title) · \(social.state(for: platform).title)",
                  systemImage: social.state(for: platform) == .valid ? "checkmark.shield.fill" : "person.crop.circle.badge.checkmark")
                .font(.headline)
            if social.importingPlatform == platform || social.verifyingPlatform == platform {
                ProgressView().controlSize(.small)
                Button("取消") { social.cancelAuthentication() }
            }
            Spacer()
        }
        HStack(spacing: 12) {
            Button(social.state(for: platform) == .needsVerification ? "打开官网验证" : "打开官网登录") {
                social.openLogin(platform)
            }
            Picker("浏览器", selection: Binding(get: { social.browsers[platform] ?? .chrome }, set: { social.browsers[platform] = $0 })) {
                ForEach(BrowserCookieSource.allCases) { Text($0.title).tag($0) }
            }
            .frame(width: 170)
            Button("导入 / 更新 Cookie") { social.importBrowser(platform, ytdlpPath: store.toolStatus.ytdlp.path) }
            Button("验证 Cookie") { social.verifyCookies(platform) }
                .disabled(social.settings(for: platform) == nil)
            Menu("更多") {
                Button("导入 Cookie 文件…") { social.chooseCookies(platform) }
                if social.settings(for: platform) != nil {
                    Button("清除本机 Cookie") { social.clearAuth(platform) }
                }
            }
        }
        .disabled(store.isSearching || social.isBusy)
        Text("搜索使用本平台的 Cookie，下载继续复用；仅在点击导入时读取所选浏览器，Cookie 仅保存在本机。")
            .font(.caption).foregroundStyle(.secondary)
        if let message = social.authMessages[platform] {
            Text(message).font(.callout).foregroundStyle(.secondary)
        }
    }
}
