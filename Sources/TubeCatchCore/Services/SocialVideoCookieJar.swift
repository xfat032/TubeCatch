import Foundation

/// Converts only unexpired, platform-scoped Netscape cookies into browser requests.
struct SocialVideoBrowserCookie: Equatable, Sendable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let secure: Bool
    let httpOnly: Bool
    let expires: Double?

    var devToolsValue: [String: Any] {
        var result: [String: Any] = ["name": name, "value": value, "domain": domain,
                                   "path": path, "secure": secure, "httpOnly": httpOnly]
        if let expires { result["expires"] = expires }
        return result
    }
}

enum SocialVideoCookieJar {
    static func sessionCookies(auth: SocialVideoAuthSettings?, platform: PlatformType) throws -> [SocialVideoBrowserCookie] {
        guard let auth, auth.platform == platform, auth.cookiesFileBookmark != nil else {
            throw SocialVideoSearchError.cookiesRequired(platform)
        }
        let context: SocialVideoAuthContext
        do { context = try SocialVideoAuthContext(settings: auth, platform: platform) }
        catch { throw SocialVideoSearchError.cookiesExpired(platform) }
        defer { context.stopAccessing() }
        guard let file = context.cookiesURL, let text = try? String(contentsOf: file, encoding: .utf8) else {
            throw SocialVideoSearchError.cookiesExpired(platform)
        }
        let active = cookies(from: text, platform: platform)
        if hasSession(active, platform: platform) { return active }
        if platform == .tiktok && !hasSession(cookies(from: text, platform: platform, now: .distantPast), platform: platform) {
            throw SocialVideoSearchError.missingLoginSession
        }
        throw SocialVideoSearchError.cookiesExpired(platform)
    }

    static func cookies(from text: String, platform: PlatformType, now: Date = Date()) -> [SocialVideoBrowserCookie] {
        text.components(separatedBy: .newlines).compactMap { line in
            let httpOnly = line.hasPrefix("#HttpOnly_")
            let line = httpOnly ? String(line.dropFirst(10)) : line
            guard !line.hasPrefix("#") else { return nil }
            let fields = line.components(separatedBy: "\t")
            guard fields.count == 7, SocialVideoAuthSettings.acceptsCookieDomain(fields[0], platform: platform),
                  fields[2].hasPrefix("/"), let expiration = Double(fields[4]), expiration.isFinite,
                  expiration == 0 || expiration > now.timeIntervalSince1970,
                  !fields[5].isEmpty, !fields[6].isEmpty else { return nil }
            return SocialVideoBrowserCookie(name: fields[5], value: fields[6], domain: fields[0], path: fields[2],
                secure: fields[3].uppercased() == "TRUE", httpOnly: httpOnly, expires: expiration > 0 ? expiration : nil)
        }
    }

    static func hasSession(_ cookies: [SocialVideoBrowserCookie], platform: PlatformType) -> Bool {
        let names: Set<String> = platform == .instagram ? ["sessionid"] : ["sessionid", "sessionid_ss", "sid_tt", "sid_guard"]
        return cookies.contains { names.contains($0.name) }
    }
}
