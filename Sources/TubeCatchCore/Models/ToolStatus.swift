import Foundation

public enum ToolAvailabilitySource: String, Equatable, Sendable {
    case bundled
    case system
}

public struct ToolAvailability: Equatable, Sendable {
    public var name: String
    public var path: String?
    public var source: ToolAvailabilitySource?
    public var version: String?

    public init(name: String, path: String?, source: ToolAvailabilitySource? = nil, version: String? = nil) {
        self.name = name
        self.path = path
        self.source = source
        self.version = version
    }

    public var isAvailable: Bool {
        path != nil
    }

    public var displayStatus: String {
        guard path != nil else { return "未找到" }
        if name.lowercased() == "ffmpeg" || name.lowercased() == "yt-dlp" {
            switch source {
            case .bundled:
                return "内置版本已可用"
            case .system:
                return "系统版本已可用"
            case nil:
                return "已可用"
            }
        }
        return "已可用"
    }

    public var displayVersion: String {
        version ?? "版本未知"
    }
}

public struct ToolStatus: Equatable, Sendable {
    public var ytdlp: ToolAvailability
    public var ffmpeg: ToolAvailability

    public init(ytdlp: ToolAvailability, ffmpeg: ToolAvailability) {
        self.ytdlp = ytdlp
        self.ffmpeg = ffmpeg
    }

    public static let unchecked = ToolStatus(
        ytdlp: ToolAvailability(name: "yt-dlp", path: nil),
        ffmpeg: ToolAvailability(name: "ffmpeg", path: nil)
    )
}
