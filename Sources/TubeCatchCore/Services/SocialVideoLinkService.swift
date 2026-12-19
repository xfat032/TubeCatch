import Foundation

public enum SocialVideoLinkError: LocalizedError, Sendable {
    case failed(String)
    public var errorDescription: String? {
        switch self { case .failed(let message): return message }
    }
}

/// Resolves individual Instagram/TikTok videos serially; one failed link never drops other results.
public struct SocialVideoLinkService: Sendable {
    private let ytdlpPath: String?
    private let registry: DownloadProcessRegistry

    public init(ytdlpPath: String? = nil, registry: DownloadProcessRegistry = .shared) {
        self.ytdlpPath = ytdlpPath
        self.registry = registry
    }

    public static func normalizedURL(_ url: URL, platform: PlatformType) -> URL? {
        guard platform.isInstagramOrTikTok, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
              parts.user == nil, parts.password == nil, parts.port == nil,
              let host = parts.host?.lowercased() else { return nil }
        var path = parts.path
        let pattern: String
        if platform == .instagram {
            guard ["instagram.com", "www.instagram.com", "m.instagram.com"].contains(host) else { return nil }
            pattern = #"^/(?:(?!share/)[^/]+/)?(?:p|reel|reels|tv)/[A-Za-z0-9_-]+/?$"#
            parts.host = "www.instagram.com"
        } else {
            guard ["tiktok.com", "www.tiktok.com", "m.tiktok.com", "vm.tiktok.com", "vt.tiktok.com"].contains(host) else { return nil }
            pattern = ["vm.tiktok.com", "vt.tiktok.com"].contains(host)
                ? #"^/[A-Za-z0-9_-]+/?$"#
                : #"^/(?:@[^/]+/video/[0-9]+|t/[A-Za-z0-9_-]+)/?$"#
            if !["vm.tiktok.com", "vt.tiktok.com"].contains(host) { parts.host = "www.tiktok.com" }
        }
        guard path.range(of: pattern, options: .regularExpression) != nil else { return nil }
        if platform == .instagram {
            let components = path.split(separator: "/").suffix(2)
            path = "/" + components.joined(separator: "/")
            if path.hasPrefix("/reels/") { path = path.replacingOccurrences(of: "/reels/", with: "/reel/") }
        }
        parts.scheme = "https"
        parts.query = nil
        parts.fragment = nil
        parts.path = path.hasSuffix("/") ? path : path + "/"
        return parts.url
    }

    public static func extractURLs(_ text: String, platform: PlatformType) -> (detected: Int, urls: [URL]) {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return (0, []) }
        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var urls: [URL] = []
        var seen = Set<URL>()
        var detected = 0
        for match in matches {
            guard let range = Range(match.range, in: text),
                  let url = URL(string: String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: "。，、；：！？）】》’\"'.,;!?)>]"))),
                  let normalized = normalizedURL(url, platform: platform) else { continue }
            detected += 1
            if seen.insert(normalized).inserted { urls.append(normalized) }
        }
        return (detected, urls)
    }

    public func resolveLinks(_ text: String, platform: PlatformType, auth: SocialVideoAuthSettings? = nil,
                             onProgress: (@Sendable (Int, Int) async -> Void)? = nil) async throws -> SearchResponse {
        let extracted = Self.extractURLs(text, platform: platform)
        guard !extracted.urls.isEmpty else {
            throw SocialVideoLinkError.failed("请输入有效的 \(platform.title) 单条视频链接；暂不支持主页、图集和直播。")
        }
        guard let executable = ytdlpPath ?? YTDLPSearchSupport.findYTDLP() else { throw SearchServiceError.missingYTDLP }
        let worker = Task.detached(priority: .userInitiated) {
            let context = try SocialVideoAuthContext(settings: auth, platform: platform)
            defer { context.stopAccessing() }
            var videos: [VideoItem] = []
            var failures: [LinkResolutionFailure] = []
            var seen = Set<String>()
            var duplicates = extracted.detected - extracted.urls.count
            for (index, url) in extracted.urls.enumerated() {
                try Task.checkCancellation()
                await onProgress?(index + 1, extracted.urls.count)
                let operationID = UUID()
                do {
                    let output = try await withTaskCancellationHandler {
                        try Task.checkCancellation()
                        return try YTDLPSearchSupport.runYTDLP(
                            executablePath: executable, query: url.absoluteString, dumpSingleJSON: true, showWarnings: true,
                            extraArguments: ["--ignore-config", "--playlist-end", "1", "--socket-timeout", "20", "--retries", "0", "--extractor-retries", "0"] + context.arguments,
                            operationID: operationID, processRegistry: registry)
                    } onCancel: { registry.terminateProcess(for: operationID) }
                    try Task.checkCancellation()
                    if output.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        throw SocialVideoLinkError.failed(SocialVideoFailure.specificMessage(output.stderr, platform: platform)
                            ?? "\(platform.title) 视频解析失败，请稍后重试。")
                    }
                    let parsed: VideoItem
                    do { parsed = try Self.parseVideo(output.stdout, platform: platform, originalURL: url) }
                    catch {
                        if let message = SocialVideoFailure.specificMessage(output.stderr, platform: platform) {
                            throw SocialVideoLinkError.failed(message)
                        }
                        throw error
                    }
                    if seen.insert(parsed.id).inserted { videos.append(parsed) } else { duplicates += 1 }
                } catch {
                    if Task.isCancelled || (error as? SearchServiceError) == .cancelled { throw CancellationError() }
                    // Raw extractor diagnostics may contain signed URLs; show a classified message only.
                    let message: String
                    if let error = error as? SocialVideoLinkError { message = error.localizedDescription }
                    else { message = "\(platform.title) 视频解析失败，请稍后重试。" }
                    failures.append(LinkResolutionFailure(url: url, reason: .unknown, message: message))
                }
            }
            return SearchResponse(videos: videos, batchSummary: LinkBatchSummary(
                detectedURLCount: extracted.detected, normalizedURLCount: extracted.urls.count, successCount: videos.count,
                duplicateCount: duplicates, failedCount: failures.count), failedLinks: failures)
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    static func parseVideo(_ output: String, platform: PlatformType, originalURL: URL) throws -> VideoItem {
        guard let data = output.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw SocialVideoLinkError.failed("\(platform.title) 没有返回可下载的视频。可能需要登录，或平台暂时限制了访问。")
        }
        guard object["entries"] == nil, object["_type"] as? String != "playlist",
              object["is_live"] as? Bool != true else {
            throw SocialVideoLinkError.failed("该链接不是单条视频；暂不支持图集、直播或主页。")
        }
        let formats = object["formats"] as? [[String: Any]] ?? [object]
        guard formats.contains(where: { format in
            let codec = format["vcodec"] as? String
            return codec != "none" && (format["url"] as? String) != nil
                && (codec != nil || ["mp4", "webm", "mov"].contains(format["ext"] as? String ?? ""))
        }) else { throw SocialVideoLinkError.failed("\(platform.title) 未找到可下载的视频画面；图片和纯音频不支持。") }
        // Never let a CDN media URL become the saved source URL or redirect downloads to another platform.
        let page = (object["webpage_url"] as? String).flatMap(URL.init(string:))
            .flatMap { normalizedURL($0, platform: platform) } ?? originalURL
        object["webpage_url"] = page.absoluteString
        object["original_url"] = originalURL.absoluteString
        let sanitized = try JSONSerialization.data(withJSONObject: object)
        let response = try YTDLPSearchSupport.parseSearchOutputWithDiagnostics(String(decoding: sanitized, as: UTF8.self), platform: platform)
        guard let video = response.videos.first, !video.isLive else {
            throw SocialVideoLinkError.failed("\(platform.title) 视频不可用，可能已删除、设为私密或受到访问限制。")
        }
        return video
    }
}
