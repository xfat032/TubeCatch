import Foundation

/// Finds individual Douyin videos in the public 360 Search index.
public struct DouyinKeywordSearchService: SearchService {
    public init() {}

    public func searchWithDiagnostics(keyword: String, maxResults: Int) async throws -> SearchResponse {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { throw SearchServiceError.emptyKeyword }
        guard maxResults > 0 else { throw SearchServiceError.noResults }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        for query in Self.queryTerms(for: keyword) {
            let videos = try await searchPages(query: query, limit: maxResults, session: session)
            if !videos.isEmpty { return SearchResponse(videos: videos) }
        }
        throw SearchServiceError.noResults
    }

    private func searchPages(query: String, limit: Int, session: URLSession) async throws -> [VideoItem] {
        var videos: [VideoItem] = []
        var seenIDs: Set<VideoItem.ID> = []
        for page in 1...2 {
            try Task.checkCancellation()
            var request = URLRequest(url: Self.searchURL(keyword: query, page: page), timeoutInterval: 10)
            request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      http.statusCode == 200,
                      http.url?.host == "www.so.com",
                      http.url?.path == "/s",
                      let html = String(data: data, encoding: .utf8),
                      html.contains("id=\"main\"") || html.contains("data-mdurl=") else {
                    throw SearchServiceError.processFailed("360 搜索暂时不可用")
                }
                for video in Self.parseResults(html) where seenIDs.insert(video.id).inserted {
                    videos.append(video)
                    if videos.count == limit { return videos }
                }
            } catch {
                try Task.checkCancellation()
                if videos.isEmpty { throw error }
                break
            }
        }
        return videos
    }

    static func queryTerms(for keyword: String) -> [String] {
        keyword.hasSuffix("相关视频") ? [keyword] : [keyword, "\(keyword) 相关视频"]
    }

    static func searchURL(keyword: String, page: Int) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.so.com"
        components.path = "/s"
        components.queryItems = [
            URLQueryItem(name: "q", value: "\(keyword) site:douyin.com"),
            URLQueryItem(name: "pn", value: String(page))
        ]
        return components.url!
    }

    static func parseResults(_ html: String) -> [VideoItem] {
        var seenIDs: Set<String> = []
        return matches(#"(?is)<h3\b[^>]*>(.*?)</h3\s*>"#, in: html).compactMap { headline in
            let links = matches(#"(?is)<a\b[^>]*?\s(?:data-mdurl|href)\s*=\s*["']https?://(?:www\.)?douyin\.com/video/([0-9]{8,25})/?(?:[?#][^"']*)?["'][^>]*>(.*?)</a\s*>"#, in: headline[1])
            guard let link = links.first else { return nil }
            let videoID = link[1]
            let title = decodeEntities(link[2].replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression))
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !title.isEmpty,
                  seenIDs.insert(videoID).inserted,
                  let canonicalURL = URL(string: "https://www.douyin.com/video/\(videoID)") else { return nil }
            return VideoItem(
                id: "douyin-\(videoID)", platform: .douyin, title: title, url: canonicalURL,
                channel: "", durationSeconds: 0, publishedText: ""
            )
        }
    }

    private static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let source = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: source.length)).map { match in
            (0..<match.numberOfRanges).map { source.substring(with: match.range(at: $0)) }
        }
    }

    private static func decodeEntities(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"&(#(?:[0-9]+|[xX][0-9a-fA-F]+)|amp|quot|apos|lt|gt|nbsp);"#) else { return text }
        let source = text as NSString
        let decoded = NSMutableString(string: text)
        let named = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": " "]
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)).reversed() {
            let name = source.substring(with: match.range(at: 1))
            if let replacement = named[name] {
                decoded.replaceCharacters(in: match.range, with: replacement)
            } else {
                let isHex = name.dropFirst().first?.lowercased() == "x"
                let digits = name.dropFirst(isHex ? 2 : 1)
                if let value = UInt32(digits, radix: isHex ? 16 : 10), let scalar = UnicodeScalar(value) {
                    decoded.replaceCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        return decoded as String
    }
}
