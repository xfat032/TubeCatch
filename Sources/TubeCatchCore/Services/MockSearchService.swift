import Foundation

#if DEBUG
public struct MockSearchService: Sendable {
    public init() {}

    public func search(keyword: String) -> [VideoItem] {
        let cleanKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "国蛋" : keyword
        let safeQuery = cleanKeyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cleanKeyword
        guard let referenceURL = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw"),
              let searchURL = URL(string: "https://www.youtube.com/results?search_query=\(safeQuery)") else {
            return []
        }

        return [
            VideoItem(
                id: "yt-dlp-test-\(cleanKeyword)",
                platform: .youtube,
                title: "\(cleanKeyword) 单条真实 URL 测试视频",
                url: referenceURL,
                channel: "yt-dlp test",
                durationSeconds: 10,
                publishedText: "真实 URL"
            ),
            VideoItem(
                id: "mock-1-\(cleanKeyword)",
                platform: .youtube,
                title: "\(cleanKeyword) 飞行少女 Live Session",
                url: searchURL,
                channel: "模拟频道 A",
                durationSeconds: 326,
                publishedText: "2年前"
            ),
            VideoItem(
                id: "mock-2-\(cleanKeyword)",
                platform: .youtube,
                title: "\(cleanKeyword) 城市夜晚采访完整版",
                url: searchURL,
                channel: "模拟频道 B",
                durationSeconds: 822,
                publishedText: "8个月前"
            ),
            VideoItem(
                id: "mock-3-\(cleanKeyword)",
                platform: .youtube,
                title: "\(cleanKeyword) 专题长谈 1080p",
                url: searchURL,
                channel: "模拟频道 C",
                durationSeconds: 1620,
                publishedText: "1个月前"
            ),
            VideoItem(
                id: "mock-shorts-\(cleanKeyword)",
                platform: .youtube,
                title: "\(cleanKeyword) Shorts 片段",
                url: searchURL,
                channel: "模拟频道 D",
                durationSeconds: 48,
                publishedText: "昨天"
            ),
            VideoItem(
                id: "mock-live-\(cleanKeyword)",
                platform: .youtube,
                title: "\(cleanKeyword) 正在直播",
                url: searchURL,
                channel: "模拟频道 E",
                durationSeconds: 0,
                publishedText: "直播中",
                isLive: true
            )
        ]
    }
}
#endif
