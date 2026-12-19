import Foundation

public struct BilibiliSearchService: SearchService {
    private let ytdlpPath: String?

    public init(ytdlpPath: String? = nil) {
        self.ytdlpPath = ytdlpPath
    }

    public func search(keyword: String, maxResults: Int = 50) async throws -> [VideoItem] {
        try await searchWithDiagnostics(keyword: keyword, maxResults: maxResults).videos
    }

    public func searchWithDiagnostics(keyword: String, maxResults: Int = 50) async throws -> SearchResponse {
        let cleanKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKeyword.isEmpty else {
            throw SearchServiceError.emptyKeyword
        }

        var webSearchError: Error?
        do {
            let response = try await Self.searchWebAPI(keyword: cleanKeyword, maxResults: maxResults)
            if !response.videos.isEmpty {
                return response
            }
        } catch {
            webSearchError = error
        }

        guard let executablePath = ytdlpPath ?? YTDLPSearchSupport.findYTDLP() else {
            if let webSearchError {
                throw webSearchError
            }
            throw SearchServiceError.missingYTDLP
        }

        return try await Task.detached(priority: .userInitiated) {
            let output = try YTDLPSearchSupport.runYTDLP(
                executablePath: executablePath,
                query: "bilisearch\(min(maxResults, 50)):\(cleanKeyword)",
                flatPlaylist: true
            )
            let parsed = try YTDLPSearchSupport.parseSearchOutputWithDiagnostics(
                output.stdout,
                platform: .bilibili
            )
            let stderrSummary = YTDLPSearchSupport.summarizeSearchStderr(output.stderr)

            if output.terminationStatus != 0, parsed.videos.isEmpty {
                let ytdlpMessage = YTDLPSearchSupport.searchFailureMessage(from: output.stderr)
                if let webSearchError {
                    throw SearchServiceError.processFailed(
                        "B站搜索接口失败：\(webSearchError.localizedDescription)\n\(ytdlpMessage)"
                    )
                }
                throw SearchServiceError.processFailed(ytdlpMessage)
            }

            guard !parsed.videos.isEmpty else {
                throw SearchServiceError.noResults
            }

            return SearchResponse(
                videos: parsed.videos,
                skippedUnavailableCount: parsed.skippedUnavailableCount + stderrSummary.unavailableIssueCount
            )
        }.value
    }

    public func resolveLinks(_ rawLinks: String) async throws -> SearchResponse {
        let links = rawLinks
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !links.isEmpty else {
            throw SearchServiceError.emptyLinks
        }

        guard let executablePath = ytdlpPath ?? YTDLPSearchSupport.findYTDLP() else {
            throw SearchServiceError.missingYTDLP
        }

        return try await Task.detached(priority: .userInitiated) {
            var videos: [VideoItem] = []
            var failureMessages: [String] = []

            for link in links {
                do {
                    let output = try YTDLPSearchSupport.runYTDLP(executablePath: executablePath, query: link)
                    let parsed = try YTDLPSearchSupport.parseSearchOutputWithDiagnostics(
                        output.stdout,
                        platform: .bilibili
                    )
                    videos.append(contentsOf: parsed.videos)
                    if output.terminationStatus != 0, parsed.videos.isEmpty {
                        failureMessages.append(YTDLPSearchSupport.searchFailureMessage(from: output.stderr))
                    }
                } catch {
                    failureMessages.append(error.localizedDescription)
                }
            }

            guard !videos.isEmpty else {
                let message = failureMessages
                    .filter { !$0.isEmpty }
                    .prefix(3)
                    .joined(separator: "\n")
                throw SearchServiceError.processFailed(message.isEmpty ? "B站链接解析失败。" : message)
            }

            return SearchResponse(videos: videos)
        }.value
    }

    public static func parseSearchOutput(_ output: String) throws -> [VideoItem] {
        try YTDLPSearchSupport.parseSearchOutputWithDiagnostics(output, platform: .bilibili).videos
    }

    static func parseWebSearchOutput(_ data: Data, maxResults: Int) throws -> SearchResponse {
        do {
            let response = try JSONDecoder().decode(BilibiliWebSearchResponse.self, from: data)
            guard response.code == 0 else {
                throw SearchServiceError.processFailed("B站搜索接口失败：\(response.message ?? "未知错误")")
            }

            let videos = (response.data?.result ?? [])
                .compactMap { $0.videoItem() }
                .prefix(max(0, maxResults))
            return SearchResponse(videos: Array(videos))
        } catch let error as SearchServiceError {
            throw error
        } catch {
            throw SearchServiceError.parseFailed("B站搜索接口解析失败：\(error.localizedDescription)")
        }
    }

    private static func searchWebAPI(keyword: String, maxResults: Int) async throws -> SearchResponse {
        var components = URLComponents(string: "https://api.bilibili.com/x/web-interface/search/type")
        components?.queryItems = [
            URLQueryItem(name: "search_type", value: "video"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "page_size", value: "\(min(max(maxResults, 1), 50))")
        ]
        guard let url = components?.url else {
            throw SearchServiceError.processFailed("B站搜索接口地址生成失败。")
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw SearchServiceError.processFailed("B站搜索接口 HTTP \(httpResponse.statusCode)。")
        }

        return try parseWebSearchOutput(data, maxResults: maxResults)
    }
}

private struct BilibiliWebSearchResponse: Decodable {
    var code: Int
    var message: String?
    var data: BilibiliWebSearchData?
}

private struct BilibiliWebSearchData: Decodable {
    var result: [BilibiliWebSearchResult]?
}

private struct BilibiliWebSearchResult: Decodable {
    var type: String?
    var aid: Int64?
    var bvid: String?
    var title: String?
    var author: String?
    var duration: String?
    var pubdate: Double?
    var pic: String?
    var arcurl: String?
    var liveStatus: Int?

    enum CodingKeys: String, CodingKey {
        case type
        case aid
        case bvid
        case title
        case author
        case duration
        case pubdate
        case pic
        case arcurl
        case liveStatus = "live_status"
    }

    func videoItem() -> VideoItem? {
        if let type, type != "video" {
            return nil
        }

        let resolvedID = bvid?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? aid.map { "av\($0)" }
        guard let resolvedID else { return nil }
        guard let url = videoURL(id: resolvedID) else { return nil }

        let publishedAt = pubdate.map { Date(timeIntervalSince1970: $0) }
        let cleanedTitle = (title ?? "Untitled").bilibiliCleanedSearchText()
        let cleanedAuthor = (author ?? "未知作者").bilibiliCleanedSearchText()

        return VideoItem(
            id: "bilibili-\(resolvedID)",
            platform: .bilibili,
            title: cleanedTitle.isEmpty ? "Untitled" : cleanedTitle,
            url: url,
            channel: cleanedAuthor.isEmpty ? "未知作者" : cleanedAuthor,
            publishedAt: publishedAt,
            thumbnailURL: pic.flatMap { URL.bilibiliSearchURL(from: $0) },
            durationSeconds: Self.durationSeconds(from: duration),
            publishedText: Self.displayDate(from: publishedAt),
            isLive: liveStatus == 1
        )
    }

    private func videoURL(id: String) -> URL? {
        if id.hasPrefix("BV") {
            return URL(string: "https://www.bilibili.com/video/\(id)")
        }
        if id.hasPrefix("av") {
            return URL(string: "https://www.bilibili.com/video/\(id)")
        }
        if let arcurl, let url = URL.bilibiliSearchURL(from: arcurl) {
            return url
        }
        return URL(string: "https://www.bilibili.com/video/\(id)")
    }

    private static func durationSeconds(from value: String?) -> Int {
        guard let value else { return 0 }
        let parts = value
            .split(separator: ":")
            .compactMap { Int($0) }
        guard !parts.isEmpty else { return 0 }

        return parts.reduce(0) { partial, part in
            partial * 60 + part
        }
    }

    private static func displayDate(from date: Date?) -> String {
        guard let date else { return "未知日期" }
        return DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none)
    }
}

private extension URL {
    static func bilibiliSearchURL(from rawValue: String) -> URL? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("//") {
            return URL(string: "https:\(trimmed)")
        }
        if trimmed.hasPrefix("http://") {
            return URL(string: trimmed.replacingOccurrences(of: "http://", with: "https://"))
        }
        if trimmed.hasPrefix("https://") {
            return URL(string: trimmed)
        }
        return nil
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }

    func bilibiliCleanedSearchText() -> String {
        let withoutTags = replacingOccurrences(
            of: #"<[^>]+>"#,
            with: "",
            options: .regularExpression
        )
        var decoded = withoutTags
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
        decoded = decoded.replacingOccurrences(
            of: #"\s+"#,
            with: " ",
            options: .regularExpression
        )
        return decoded.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
