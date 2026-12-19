import Foundation

public struct YouTubeSearchService: SearchService {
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

        guard let executablePath = ytdlpPath ?? YTDLPSearchSupport.findYTDLP() else {
            throw SearchServiceError.missingYTDLP
        }

        return try await Task.detached(priority: .userInitiated) {
            let output = try YTDLPSearchSupport.runYTDLP(
                executablePath: executablePath,
                query: "ytsearch\(min(maxResults, 50)):\(cleanKeyword)",
                flatPlaylist: true
            )
            let parsed = try YTDLPSearchSupport.parseSearchOutputWithDiagnostics(
                output.stdout,
                platform: .youtube
            )
            let stderrSummary = YTDLPSearchSupport.summarizeSearchStderr(output.stderr)

            if output.terminationStatus != 0, !stderrSummary.fatalLines.isEmpty {
                throw SearchServiceError.processFailed(YTDLPSearchSupport.searchFailureMessage(from: output.stderr))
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
                        platform: .youtube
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
                throw SearchServiceError.processFailed(message.isEmpty ? "YouTube 链接解析失败。" : message)
            }

            return SearchResponse(videos: videos)
        }.value
    }

    public static func parseSearchOutput(_ output: String) throws -> [VideoItem] {
        try YTDLPSearchSupport.parseSearchOutputWithDiagnostics(output, platform: .youtube).videos
    }

    public static func parseUploadDate(_ rawValue: String?) -> Date? {
        YTDLPSearchSupport.parseUploadDate(rawValue)
    }
}
