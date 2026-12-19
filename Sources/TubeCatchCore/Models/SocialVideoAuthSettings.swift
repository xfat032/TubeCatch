import Foundation

public enum SocialVideoAuthState: String, Equatable, Sendable {
    case notImported, unconfirmed, checking, valid, expired, needsVerification, missingSession

    public var title: String {
        switch self {
        case .notImported: return "未导入 Cookie"
        case .unconfirmed: return "Cookie 待验证"
        case .checking: return "正在验证 Cookie"
        case .valid: return "Cookie 已验证"
        case .expired: return "Cookie 已失效"
        case .needsVerification: return "需要官网验证"
        case .missingSession: return "未检测到登录会话"
        }
    }
}

/// Keeps Instagram and TikTok authentication separate, using only user-imported local files.
public struct SocialVideoAuthSettings: Codable, Equatable, Sendable {
    public var platform: PlatformType
    public var cookiesFileBookmark: Data?

    public init(platform: PlatformType, cookiesFileBookmark: Data? = nil) {
        self.platform = platform
        self.cookiesFileBookmark = cookiesFileBookmark
    }

    public func resolvingCookiesURL() -> URL? {
        guard platform.isInstagramOrTikTok, let bookmark = cookiesFileBookmark else { return nil }
        var stale = false
        return (try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                         relativeTo: nil, bookmarkDataIsStale: &stale))
            ?? (try? URL(resolvingBookmarkData: bookmark, options: [],
                          relativeTo: nil, bookmarkDataIsStale: &stale))
    }

    public static func acceptsCookieDomain(_ domain: String, platform: PlatformType) -> Bool {
        guard platform.isInstagramOrTikTok else { return false }
        let domain = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let root = platform == .instagram ? "instagram.com" : "tiktok.com"
        return domain == root || domain.hasSuffix(".\(root)")
    }

    public static func filteredCookieText(_ text: String, platform: PlatformType) -> String {
        let lines = text.components(separatedBy: .newlines).compactMap { line -> String? in
            let cookie = line.hasPrefix("#HttpOnly_") ? String(line.dropFirst(10)) : line
            guard !cookie.hasPrefix("#") else { return nil }
            let fields = cookie.components(separatedBy: "\t")
            guard fields.count == 7, acceptsCookieDomain(fields[0], platform: platform) else { return nil }
            return line
        }
        return (["# Netscape HTTP Cookie File"] + lines).joined(separator: "\n") + "\n"
    }

    public static func isValidCookieFile(_ url: URL, platform: PlatformType) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              text.prefix(512).lowercased().contains("http cookie file") else { return false }
        return filteredCookieText(text, platform: platform).components(separatedBy: .newlines)
            .contains { !$0.isEmpty && (!$0.hasPrefix("#") || $0.hasPrefix("#HttpOnly_")) }
    }
}

/// Holds security-scoped access for the entire parse or download operation.
struct SocialVideoAuthContext {
    let cookiesURL: URL?
    private let didStartAccess: Bool

    init(settings: SocialVideoAuthSettings?, platform: PlatformType) throws {
        guard platform.isInstagramOrTikTok, let settings, settings.platform == platform,
              settings.cookiesFileBookmark != nil else {
            cookiesURL = nil
            didStartAccess = false
            return
        }
        guard let url = settings.resolvingCookiesURL() else {
            throw SocialVideoLinkError.failed("\(platform.title) 登录状态不可用，请重新导入登录状态。")
        }
        let access = url.startAccessingSecurityScopedResource()
        guard SocialVideoAuthSettings.isValidCookieFile(url, platform: platform) else {
            if access { url.stopAccessingSecurityScopedResource() }
            throw SocialVideoLinkError.failed("\(platform.title) 登录状态不可用，请重新导入登录状态。")
        }
        cookiesURL = url
        didStartAccess = access
    }

    var arguments: [String] { cookiesURL.map { ["--cookies", $0.path] } ?? [] }

    func stopAccessing() {
        if didStartAccess { cookiesURL?.stopAccessingSecurityScopedResource() }
    }
}
