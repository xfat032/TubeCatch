import Foundation

public enum PlatformType: String, CaseIterable, Codable, Identifiable, Sendable {
    case bilibili
    case douyin
    case youtube
    case instagram
    case tiktok

    public var isInstagramOrTikTok: Bool { self == .instagram || self == .tiktok }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .youtube:
            return "YouTube"
        case .bilibili:
            return "Bilibili"
        case .douyin:
            return "Douyin / 抖音"
        case .instagram:
            return "Instagram"
        case .tiktok:
            return "TikTok"
        }
    }

    public var folderName: String {
        switch self {
        case .youtube:
            return "YouTube"
        case .bilibili:
            return "Bilibili"
        case .douyin:
            return "Douyin"
        case .instagram:
            return "Instagram"
        case .tiktok:
            return "TikTok"
        }
    }

    public var defaultKeyword: String {
        switch self {
        case .youtube:
            return "蛋堡"
        case .bilibili:
            return "国蛋"
        case .douyin, .instagram, .tiktok:
            return "链接下载"
        }
    }

    public var linkBatchKeyword: String {
        "Links"
    }

    public var searchPlaceholder: String {
        switch self {
        case .youtube:
            return "YouTube 关键词"
        case .bilibili:
            return "B站关键词"
        case .douyin:
            return "抖音关键词"
        case .instagram, .tiktok:
            return "\(title) 关键词"
        }
    }
}
