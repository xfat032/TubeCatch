import Foundation

public struct DouyinBatchProgress: Equatable, Sendable {
    public var detectedURLCount: Int
    public var normalizedURLCount: Int
    public var currentIndex: Int
    public var completedCount: Int
    public var successCount: Int
    public var duplicateCount: Int
    public var failedCount: Int

    public init(
        detectedURLCount: Int,
        normalizedURLCount: Int,
        currentIndex: Int,
        completedCount: Int,
        successCount: Int,
        duplicateCount: Int,
        failedCount: Int
    ) {
        self.detectedURLCount = detectedURLCount
        self.normalizedURLCount = normalizedURLCount
        self.currentIndex = currentIndex
        self.completedCount = completedCount
        self.successCount = successCount
        self.duplicateCount = duplicateCount
        self.failedCount = failedCount
    }
}

public struct DouyinSearchService: Sendable {
    private let ytdlpPath: String?
    private let processRegistry: DownloadProcessRegistry

    public init(
        ytdlpPath: String? = nil,
        processRegistry: DownloadProcessRegistry = .shared
    ) {
        self.ytdlpPath = ytdlpPath
        self.processRegistry = processRegistry
    }

    public func cancel(batchID: UUID) {
        processRegistry.terminateProcess(for: batchID)
    }

    public func resolveLinks(
        _ rawText: String,
        authSettings: DouyinAuthSettings = DouyinAuthSettings(),
        batchID: UUID = UUID(),
        onProgress: (@Sendable (DouyinBatchProgress) async -> Void)? = nil
    ) async throws -> SearchResponse {
        let urls = Self.extractDouyinURLs(from: rawText)
        guard !urls.isEmpty else {
            throw SearchServiceError.douyinInvalidURL
        }

        return try await resolveURLs(
            urls,
            authSettings: authSettings,
            batchID: batchID,
            onProgress: onProgress
        )
    }

    public func resolveLink(
        _ url: URL,
        authSettings: DouyinAuthSettings = DouyinAuthSettings(),
        operationID: UUID = UUID(),
        requireSavedAuth: Bool = false
    ) async throws -> VideoItem {
        let response = try await resolveURLs(
            [url],
            authSettings: authSettings,
            batchID: operationID,
            onProgress: nil,
            requireSavedAuth: requireSavedAuth
        )
        if let video = response.videos.first {
            return video
        }
        if let failure = response.failedLinks.first {
            throw failure.reason.searchServiceError
        }
        throw SearchServiceError.douyinMetadataFailed
    }

    private func resolveURLs(
        _ urls: [URL],
        authSettings: DouyinAuthSettings,
        batchID: UUID,
        onProgress: (@Sendable (DouyinBatchProgress) async -> Void)?,
        requireSavedAuth: Bool = false
    ) async throws -> SearchResponse {
        guard let executablePath = ytdlpPath ?? YTDLPSearchSupport.findYTDLP() else {
            throw SearchServiceError.missingYTDLP
        }

        let authContext = douyinAuthContext(for: authSettings)
        defer {
            authContext.stopAccessing()
        }
        if requireSavedAuth, authContext.cookiesFileURL == nil {
            throw SearchServiceError.douyinCookieRequired
        }

        return try await Task.detached(priority: .userInitiated) {
            var videos: [VideoItem] = []
            var seenVideoIDs: Set<String> = []
            var duplicateCount = 0
            var failures: [LinkResolutionFailure] = []

            for (index, url) in urls.enumerated() {
                try Task.checkCancellation()
                await onProgress?(
                    DouyinBatchProgress(
                        detectedURLCount: urls.count,
                        normalizedURLCount: urls.count,
                        currentIndex: index + 1,
                        completedCount: index,
                        successCount: videos.count,
                        duplicateCount: duplicateCount,
                        failedCount: failures.count
                    )
                )

                do {
                    let output = try YTDLPSearchSupport.runYTDLP(
                        executablePath: executablePath,
                        query: url.absoluteString,
                        dumpSingleJSON: true,
                        showWarnings: true,
                        extraArguments: authArguments(for: authContext),
                        operationID: batchID,
                        processRegistry: processRegistry
                    )
                    let parsed = try YTDLPSearchSupport.parseSearchOutputWithDiagnostics(
                        output.stdout,
                        platform: .douyin
                    )

                    if let video = parsed.videos.first {
                        if seenVideoIDs.insert(video.id).inserted {
                            var result = video
                            result.originalURL = url
                            videos.append(result)
                        } else {
                            duplicateCount += 1
                        }
                    } else if parsed.skippedUnavailableCount > 0 {
                        failures.append(linkFailure(url: url, reason: .videoUnavailable))
                    } else if output.terminationStatus != 0 {
                        failures.append(linkFailure(
                            url: url,
                            reason: classifyFailureReason(output.stderr, authSettings: authSettings)
                        ))
                    } else {
                        failures.append(linkFailure(url: url, reason: .metadataFailed))
                    }
                } catch let error as SearchServiceError {
                    if error == .cancelled {
                        throw error
                    }
                    failures.append(linkFailure(
                        url: url,
                        reason: failureReason(for: error),
                        message: error.localizedDescription
                    ))
                } catch is CancellationError {
                    throw SearchServiceError.cancelled
                } catch {
                    failures.append(linkFailure(
                        url: url,
                        reason: .metadataFailed,
                        message: error.localizedDescription
                    ))
                }

                await onProgress?(
                    DouyinBatchProgress(
                        detectedURLCount: urls.count,
                        normalizedURLCount: urls.count,
                        currentIndex: min(index + 1, urls.count),
                        completedCount: index + 1,
                        successCount: videos.count,
                        duplicateCount: duplicateCount,
                        failedCount: failures.count
                    )
                )
            }

            return SearchResponse(
                videos: videos,
                batchSummary: LinkBatchSummary(
                    detectedURLCount: urls.count,
                    normalizedURLCount: urls.count,
                    successCount: videos.count,
                    duplicateCount: duplicateCount,
                    failedCount: failures.count
                ),
                failedLinks: failures
            )
        }.value
    }

    public static func extractDouyinURLs(from text: String) -> [URL] {
        let pattern = #"https?://[^\s]+"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }

        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = expression.matches(in: text, range: nsRange)
        var results: [URL] = []
        var seen: Set<String> = []

        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            let rawCandidate = String(text[range])
            guard let normalized = normalizeDouyinURL(rawCandidate) else { continue }
            let key = normalized.absoluteString.lowercased()
            guard seen.insert(key).inserted else { continue }
            results.append(normalized)
        }

        return results
    }

    private static func normalizeDouyinURL(_ rawValue: String) -> URL? {
        let trailingPunctuation = CharacterSet(charactersIn: "。，、；：！？,.!?:;)]}\"'》】）")
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var scalars = Array(trimmed.unicodeScalars)
        while let last = scalars.last, trailingPunctuation.contains(last) {
            scalars.removeLast()
        }
        let cleaned = String(String.UnicodeScalarView(scalars))
        guard var components = URLComponents(string: cleaned) else { return nil }
        guard let host = components.host?.lowercased() else { return nil }
        let path = components.path.lowercased()
        let isSupportedHost = host == "v.douyin.com"
            || host == "www.douyin.com"
            || host == "douyin.com"
        let isSupportedPath = host == "v.douyin.com" || path.hasPrefix("/video/")
        guard isSupportedHost, isSupportedPath else { return nil }
        components.scheme = "https"
        components.fragment = nil
        return components.url
    }

    private func classifyFailureReason(_ stderr: String, authSettings: DouyinAuthSettings) -> LinkResolutionFailureReason {
        let lowercased = stderr.lowercased()
        if lowercased.contains("http error 403")
            || lowercased.contains("http error 429")
            || lowercased.contains("too many requests")
            || lowercased.contains("captcha")
            || lowercased.contains("risk control")
            || lowercased.contains("verification") {
            return .platformRestricted
        }
        if looksLikeCookieRequired(lowercased) {
            return authSettings.douyinAuthMode == .browserCookies ? .cookiesRejected : .cookieRequired
        }
        if lowercased.contains("private")
            || lowercased.contains("removed")
            || lowercased.contains("unavailable")
            || lowercased.contains("not available") {
            return .videoUnavailable
        }
        if lowercased.contains("unsupported url")
            || lowercased.contains("unable to extract")
            || lowercased.contains("redirect") {
            return .resolveFailed
        }
        return .metadataFailed
    }

    private func failureReason(for error: SearchServiceError) -> LinkResolutionFailureReason {
        switch error {
        case .douyinInvalidURL:
            return .invalidURL
        case .douyinResolveFailed:
            return .resolveFailed
        case .douyinMetadataFailed:
            return .metadataFailed
        case .douyinVideoUnavailable:
            return .videoUnavailable
        case .douyinCookieRequired:
            return .cookieRequired
        case .douyinBrowserCookiesReadFailed:
            return .browserCookiesReadFailed
        case .douyinCookiesRejected:
            return .cookiesRejected
        case .douyinPlatformRestricted:
            return .platformRestricted
        case .missingYTDLP, .cancelled, .emptyKeyword, .emptyLinks, .noResults, .processFailed, .parseFailed:
            return .metadataFailed
        }
    }

    private func linkFailure(
        url: URL,
        reason: LinkResolutionFailureReason,
        message: String? = nil
    ) -> LinkResolutionFailure {
        LinkResolutionFailure(url: url, reason: reason, message: message)
    }

    private func douyinAuthContext(for settings: DouyinAuthSettings) -> DouyinMetadataAuthContext {
        guard settings.douyinAuthMode == .browserCookies else {
            return DouyinMetadataAuthContext(
                mode: .anonymous,
                cookiesFileURL: nil,
                didStartSecurityScope: false,
                securityScopedURL: nil
            )
        }

        guard let cookiesFileURL = settings.resolvingCookiesFileURL() else {
            return DouyinMetadataAuthContext(
                mode: .browserCookies,
                cookiesFileURL: nil,
                didStartSecurityScope: false,
                securityScopedURL: nil
            )
        }

        let didStartAccess = cookiesFileURL.startAccessingSecurityScopedResource()
        let validation = DouyinCookiesFileValidator.validate(cookiesFileURL)
        guard validation.isValid else {
            return DouyinMetadataAuthContext(
                mode: .browserCookies,
                cookiesFileURL: nil,
                didStartSecurityScope: didStartAccess,
                securityScopedURL: cookiesFileURL
            )
        }

        return DouyinMetadataAuthContext(
            mode: .browserCookies,
            cookiesFileURL: cookiesFileURL,
            didStartSecurityScope: didStartAccess,
            securityScopedURL: cookiesFileURL
        )
    }

    private func authArguments(for context: DouyinMetadataAuthContext) -> [String] {
        guard context.mode == .browserCookies,
              let cookiesFileURL = context.cookiesFileURL else {
            return []
        }
        return ["--cookies", cookiesFileURL.path]
    }

    private func looksLikeCookieRequired(_ lowercased: String) -> Bool {
        let patterns = [
            "fresh cookies are needed",
            "fresh cookies",
            "cookies are needed",
            "cookies required",
            "login required",
            "authentication required",
            "please login",
            "sign in"
        ]
        return patterns.contains { lowercased.contains($0) }
    }

}

private struct DouyinMetadataAuthContext: Sendable {
    var mode: PlatformAuthMode
    var cookiesFileURL: URL?
    var didStartSecurityScope: Bool
    var securityScopedURL: URL?

    func stopAccessing() {
        guard didStartSecurityScope else { return }
        securityScopedURL?.stopAccessingSecurityScopedResource()
    }
}
