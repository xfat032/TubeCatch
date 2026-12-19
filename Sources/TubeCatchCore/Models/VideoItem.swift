import Foundation

public struct VideoItem: Identifiable, Equatable, Sendable {
    public let id: String
    public var platform: PlatformType
    public var title: String
    public var url: URL
    public var originalURL: URL?
    public var channel: String
    public var publishedAt: Date?
    public var thumbnailURL: URL?
    public var durationSeconds: Int
    public var publishedText: String
    public var isLive: Bool
    public var isAlreadyDownloaded: Bool

    public init(
        id: String,
        platform: PlatformType = .youtube,
        title: String,
        url: URL,
        originalURL: URL? = nil,
        channel: String,
        publishedAt: Date? = nil,
        thumbnailURL: URL? = nil,
        durationSeconds: Int,
        publishedText: String,
        isLive: Bool = false,
        isAlreadyDownloaded: Bool = false
    ) {
        self.id = id
        self.platform = platform
        self.title = title
        self.url = url
        self.originalURL = originalURL
        self.channel = channel
        self.publishedAt = publishedAt
        self.thumbnailURL = thumbnailURL
        self.durationSeconds = durationSeconds
        self.publishedText = publishedText
        self.isLive = isLive
        self.isAlreadyDownloaded = isAlreadyDownloaded
    }

    public var formattedDuration: String {
        if isLive {
            return "直播中"
        }
        if durationSeconds <= 0 {
            return "未知时长"
        }
        let minutes = durationSeconds / 60
        let seconds = durationSeconds % 60
        return "\(minutes):" + String(format: "%02d", seconds)
    }

    public var isSelectableForDownload: Bool {
        !isLive
    }

    public var unselectableReason: String? {
        if isLive {
            return "正在直播，跳过"
        }
        return nil
    }
}
