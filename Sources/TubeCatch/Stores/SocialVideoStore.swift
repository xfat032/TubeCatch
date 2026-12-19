import AppKit
import Foundation
import TubeCatchCore

enum TikTokAccessMode: String {
    case guest, cookies
}

/// Owns keyword/link input and independently verified cookie state for Instagram and TikTok.
@MainActor
final class SocialVideoStore: ObservableObject {
    private static let modeKey = "socialVideo.tiktok.accessMode"
    @Published private(set) var tikTokMode: TikTokAccessMode
    @Published var links: [PlatformType: String] = [:]
    @Published var keywords: [PlatformType: String] = [:]
    @Published var browsers: [PlatformType: BrowserCookieSource] = [:]
    @Published private(set) var auth: [PlatformType: SocialVideoAuthSettings] = [:]
    @Published private(set) var importingPlatform: PlatformType?
    @Published private(set) var authMessages: [PlatformType: String] = [:]
    @Published private(set) var authStates: [PlatformType: SocialVideoAuthState] = [:]
    @Published private(set) var verifyingPlatform: PlatformType?
    private let defaults: UserDefaults
    private let directory: URL
    private var importTask: Task<Void, Never>?
    private var verifyTask: Task<Void, Never>?
    private let searchService: any SocialVideoSearching

    init(defaults: UserDefaults = .standard, directory: URL? = nil, searchService: any SocialVideoSearching = SocialVideoSearchService()) {
        self.defaults = defaults
        tikTokMode = defaults.string(forKey: Self.modeKey).flatMap(TikTokAccessMode.init) ?? .guest
        self.searchService = searchService
        self.directory = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TubeCatch", isDirectory: true)
        for platform in [PlatformType.instagram, .tiktok] {
            if let data = defaults.data(forKey: Self.key(platform)),
               let settings = try? JSONDecoder().decode(SocialVideoAuthSettings.self, from: data),
               settings.platform == platform {
                auth[platform] = settings
                authStates[platform] = .unconfirmed
            }
        }
    }

    var isBusy: Bool { importingPlatform != nil || verifyingPlatform != nil }

    func state(for platform: PlatformType) -> SocialVideoAuthState { authStates[platform] ?? .notImported }

    func confirm(_ platform: PlatformType, settings: SocialVideoAuthSettings?) {
        guard let settings, settings == auth[platform] else { return }
        authStates[platform] = .valid
        authMessages[platform] = "\(platform.title) Cookie 已通过官网验证。"
    }

    func record(_ error: Error, platform: PlatformType, settings: SocialVideoAuthSettings?) {
        guard settings == auth[platform], !(error is CancellationError) else { return }
        switch error as? SocialVideoSearchError {
        case .cookiesRequired: authStates[platform] = .notImported
        case .cookiesExpired: authStates[platform] = .expired
        case .missingLoginSession: authStates[platform] = .missingSession
        case .verificationRequired: authStates[platform] = .needsVerification
        default: if auth[platform] != nil { authStates[platform] = .unconfirmed }
        }
        authMessages[platform] = error.localizedDescription
    }

    func settings(for platform: PlatformType) -> SocialVideoAuthSettings? {
        platform.isInstagramOrTikTok ? auth[platform] : nil
    }

    func selectTikTokMode(_ mode: TikTokAccessMode) {
        guard !isBusy else { return }
        tikTokMode = mode
        defaults.set(mode.rawValue, forKey: Self.modeKey)
    }

    // The saved bookmark remains available for explicit verification, never for guest requests.
    func requestSettings(for platform: PlatformType) -> SocialVideoAuthSettings? {
        platform == .tiktok && tikTokMode == .guest ? nil : settings(for: platform)
    }

    func openLogin(_ platform: PlatformType) {
        let keyword = keywords[platform] ?? ""
        let search = state(for: platform) == .needsVerification && !keyword.isEmpty
            ? SocialVideoSearchService.searchURL(keyword: keyword, platform: platform) : nil
        let url = search ?? URL(string: platform == .instagram ? "https://www.instagram.com/accounts/login/" : "https://www.tiktok.com/login")!
        let identifiers: [BrowserCookieSource: String] = [.chrome: "com.google.Chrome", .safari: "com.apple.Safari", .firefox: "org.mozilla.firefox",
                                                         .edge: "com.microsoft.edgemac", .brave: "com.brave.Browser"]
        guard let application = identifiers[browsers[platform] ?? .chrome].flatMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }) else {
            authMessages[platform] = "未找到所选浏览器，请先安装或更换浏览器。"
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
    }

    func importBrowser(_ platform: PlatformType, ytdlpPath: String?) {
        guard !isBusy, platform.isInstagramOrTikTok else { return }
        guard let path = ytdlpPath else {
            authMessages[platform] = "暂时无法导入，请稍后重试。"
            return
        }
        let browser = browsers[platform] ?? .chrome
        let destination = directory.appendingPathComponent("\(platform.rawValue)-cookies.txt")
        importingPlatform = platform
        authMessages[platform] = "正在从 \(browser.title) 导入…"
        importTask = Task {
            defer { importingPlatform = nil; importTask = nil }
            do {
                try await BrowserCookieImportService().importSocialVideoCookies(from: browser, platform: platform,
                    ytdlpPath: path, outputURL: destination)
                try save(destination, platform: platform)
                await validate(platform)
            } catch {
                // Keep browser diagnostics and local credential paths out of the user interface.
                authMessages[platform] = error is CancellationError ? "已取消 Cookie 导入。"
                    : "未能导入 \(platform.title) 登录状态。请确认所选浏览器已登录，或导入登录文件。"
            }
        }
    }

    func chooseCookies(_ platform: PlatformType) {
        guard !isBusy, platform.isInstagramOrTikTok else { return }
        let panel = NSOpenPanel()
        panel.title = "导入 \(platform.title) 登录文件"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let source = panel.url else { return }
        do {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            guard SocialVideoAuthSettings.isValidCookieFile(source, platform: platform) else {
                authMessages[platform] = "文件无效，请选择包含 \(platform.title) 登录状态的 Netscape cookies.txt 文件。"
                return
            }
            let text = try String(contentsOf: source, encoding: .utf8)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent("\(platform.rawValue)-cookies.txt")
            try SocialVideoAuthSettings.filteredCookieText(text, platform: platform).write(to: destination, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            try save(destination, platform: platform)
            verifyCookies(platform)
        } catch {
            authMessages[platform] = "无法保存登录状态，请重新导入。"
        }
    }

    func clearAuth(_ platform: PlatformType) {
        guard !isBusy else { return }
        auth.removeValue(forKey: platform)
        authStates[platform] = .notImported
        defaults.removeObject(forKey: Self.key(platform))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(platform.rawValue)-cookies.txt"))
        authMessages[platform] = "已清除本机保存的 \(platform.title) 登录状态。"
    }

    private func save(_ url: URL, platform: PlatformType) throws {
        let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let settings = SocialVideoAuthSettings(platform: platform, cookiesFileBookmark: bookmark)
        defaults.set(try JSONEncoder().encode(settings), forKey: Self.key(platform))
        auth[platform] = settings
        authStates[platform] = .unconfirmed
        authMessages[platform] = "Cookie 已保存在本机，等待官网验证。"
    }

    func verifyCookies(_ platform: PlatformType) {
        guard !isBusy else { return }
        verifyingPlatform = platform
        verifyTask = Task {
            defer { verifyTask = nil }
            await validate(platform)
        }
    }

    func cancelAuthentication() {
        importTask?.cancel()
        verifyTask?.cancel()
    }

    private func validate(_ platform: PlatformType) async {
        let settings = settings(for: platform)
        verifyingPlatform = platform
        authStates[platform] = .checking
        authMessages[platform] = "正在确认 \(platform.title) Cookie…"
        defer { verifyingPlatform = nil }
        do {
            try await searchService.verifyCookies(platform: platform, auth: settings)
            try Task.checkCancellation()
            confirm(platform, settings: settings)
        } catch {
            if error is CancellationError {
                authStates[platform] = settings == nil ? .notImported : .unconfirmed
                authMessages[platform] = "已取消 Cookie 验证。"
            }
            else { record(error, platform: platform, settings: settings) }
        }
    }

    func shutdown() async {
        importTask?.cancel()
        verifyTask?.cancel()
        await importTask?.value
        await verifyTask?.value
    }

    private static func key(_ platform: PlatformType) -> String { "socialVideoAuth.\(platform.rawValue)" }
}
