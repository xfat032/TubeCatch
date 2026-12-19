import Foundation

/// Translates platform diagnostics without exposing signed media URLs or authentication data.
public enum SocialVideoFailure {
    public static func platform(in text: String) -> PlatformType? {
        let text = text.lowercased()
        if text.contains("[instagram]") || text.contains("instagram.com/") || text.contains("platform=instagram") { return .instagram }
        if text.contains("[tiktok]") || text.contains("tiktok.com/") || text.contains("platform=tiktok") { return .tiktok }
        return nil
    }

    /// Only transient connection failures are eligible for the queue's single retry.
    static func tikTokConnectionFailed(_ text: String) -> Bool {
        let text = text.lowercased()
        let denied = ["http error 403", "http error 429", "too many requests", "forbidden", "captcha",
                      "challenge", "login required", "log in", "sign in", "authentication required", "geo-restricted",
                      "cookies required", "cookie expired", "certificate verify failed", "blocked"]
        guard !denied.contains(where: text.contains) else { return false }
        let temporary = ["proxyerror", "unable to connect to proxy", "tunnel connection failed", "503 service unavailable",
                         "timed out", "connection reset", "connection aborted", "connection refused", "connection lost",
                         "network is unreachable", "could not resolve host", "incompleteread"]
        return temporary.contains(where: text.contains)
    }

    public static func specificMessage(_ text: String, platform: PlatformType) -> String? {
        let text = text.lowercased()
        if (platform == .tiktok && tikTokConnectionFailed(text)) || ["timed out", "timeouterror", "unable to connect", "proxy", "connection refused", "resolve host", "network is unreachable", "ssl", "certificate"].contains(where: text.contains) {
            return "无法连接 \(platform.title)，请确认当前网络可以打开该平台的视频网页。"
        }
        if text.contains("429") || text.contains("too many requests") || text.contains("rate-limit") || text.contains("rate limit") {
            return "\(platform.title) 请求过于频繁，请稍后重试。"
        }
        if platform == .tiktok && text.contains("unexpected response from webpage request") {
            return "TikTok 未返回可用的视频页面，请稍后重试或更换公开视频链接。"
        }
        if ["login required", "log in", "please login", "sign in", "cookies are", "cookies required", "cookie expired", "--cookies-from-browser", "authentication required"].contains(where: text.contains) {
            return "\(platform.title) 需要登录或登录状态已失效，请在本平台导入登录状态后重试。"
        }
        if ["403", "captcha", "challenge", "not available in your country", "geo-restricted", "blocked"].contains(where: text.contains) {
            return "\(platform.title) 暂时限制了访问，请在浏览器确认视频可播放，完成验证后重试。"
        }
        if ["private", "removed", "unavailable", "not available", "404"].contains(where: text.contains) {
            return "\(platform.title) 视频不可用，可能已删除、设为私密或受到访问限制。"
        }
        return nil
    }
}
