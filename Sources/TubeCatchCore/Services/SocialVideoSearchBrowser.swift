import Foundation

/// Owns a disposable browser and injects only the selected platform's previously imported cookies.
final class SocialVideoSearchBrowser {
    private let browser: ChromeDevToolsPipe
    private let session: String
    private let directory: URL
    private let platform: PlatformType
    private var closed = false
    private var destination: URL?

    init(chrome: URL?, cookies: [SocialVideoBrowserCookie], platform: PlatformType) throws {
        self.platform = platform
        let manager = FileManager.default
        let suffix = "Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        guard let executable = chrome ?? [URL(fileURLWithPath: "/"), manager.homeDirectoryForCurrentUser]
            .map({ $0.appendingPathComponent(suffix) }).first(where: { manager.isExecutableFile(atPath: $0.path) }),
              manager.isExecutableFile(atPath: executable.path) else {
            throw SocialVideoSearchError.chromeMissing
        }
        let profile = manager.temporaryDirectory.appendingPathComponent("TubeCatch-SocialSearch-\(UUID())")
        try manager.createDirectory(at: profile, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        directory = profile
        do {
            browser = try ChromeDevToolsPipe(chrome: executable, profile: profile, headless: true)
        } catch {
            try? manager.removeItem(at: profile)
            throw SocialVideoSearchError.unavailable(platform)
        }
        do {
            try Task.checkCancellation()
            guard let target = try browser.call("Target.createTarget", params: ["url": "about:blank"], ignoringCancellation: true)["targetId"] as? String,
                  let session = try browser.call("Target.attachToTarget", params: ["targetId": target, "flatten": true])["sessionId"] as? String else {
                throw SocialVideoSearchError.unavailable(platform)
            }
            self.session = session
            _ = try browser.call("Network.enable", session: session)
            _ = try browser.call("Page.enable", session: session)
            _ = try browser.call("Network.setUserAgentOverride", params: ["userAgent": try browser.pageUserAgent()], session: session)
            let filtered = cookies.filter { SocialVideoAuthSettings.acceptsCookieDomain($0.domain, platform: platform) }
            if !filtered.isEmpty {
                _ = try browser.call("Network.setCookies", params: ["cookies": filtered.map(\.devToolsValue)], session: session)
            }
        } catch {
            try? browser.closeAndWait()
            try? manager.removeItem(at: profile)
            if error is CancellationError { throw error }
            throw SocialVideoSearchError.unavailable(platform)
        }
    }

    deinit { close() }

    func navigate(_ url: URL) throws {
        destination = url
        let response = try browser.call("Page.navigate", params: ["url": url.absoluteString], session: session)
        if response["errorText"] != nil { throw SocialVideoSearchError.network(platform) }
    }

    func state(platform: PlatformType) throws -> SocialVideoSearchPage.State {
        let result = try browser.call("Runtime.evaluate", params: ["expression": SocialVideoSearchPage.expression(platform: platform, expectedURL: destination),
            "returnByValue": true], session: session, pollingPage: true)
        let value = (result["result"] as? [String: Any])?["value"] as? [String: Any] ?? [:]
        return SocialVideoSearchPage.state(from: value, platform: platform)
    }

    func scroll() throws {
        _ = try browser.call("Runtime.evaluate", params: ["expression": "window.scrollBy(0, Math.max(innerHeight * 0.8, 500))"], session: session)
    }

    func close() {
        guard !closed else { return }
        closed = true
        try? browser.closeAndWait()
        try? FileManager.default.removeItem(at: directory)
    }
}
