import Foundation

public struct DownloadOptions: Codable, Equatable, Sendable {
    public var exportMP4: Bool
    public var exportMP3: Bool
    public var quality: VideoQuality
    public var subtitleSettings: SubtitleSettings
    public var youtubeAuthSettings: YouTubeAuthSettings
    public var douyinAuthSettings: DouyinAuthSettings
    public var socialVideoAuthSettings: SocialVideoAuthSettings?
    public var usesDouyinChromeDownload = false

    public init(
        exportMP4: Bool = true,
        exportMP3: Bool = false,
        quality: VideoQuality = .p1080,
        subtitleSettings: SubtitleSettings = SubtitleSettings(),
        youtubeAuthSettings: YouTubeAuthSettings = YouTubeAuthSettings(),
        douyinAuthSettings: DouyinAuthSettings = DouyinAuthSettings(),
        socialVideoAuthSettings: SocialVideoAuthSettings? = nil
    ) {
        self.exportMP4 = exportMP4
        self.exportMP3 = exportMP3
        self.quality = quality
        self.subtitleSettings = subtitleSettings
        self.youtubeAuthSettings = youtubeAuthSettings
        self.douyinAuthSettings = douyinAuthSettings
        self.socialVideoAuthSettings = socialVideoAuthSettings
    }

    public var hasAnyOutput: Bool {
        exportMP4 || exportMP3 || subtitleSettings.isEnabled
    }

    enum CodingKeys: String, CodingKey {
        case exportMP4
        case exportMP3
        case quality
        case subtitleSettings
        case youtubeAuthSettings
        case douyinAuthSettings
        case socialVideoAuthSettings
        case usesDouyinChromeDownload
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        exportMP4 = (try? container.decodeIfPresent(Bool.self, forKey: .exportMP4)) ?? true
        exportMP3 = (try? container.decodeIfPresent(Bool.self, forKey: .exportMP3)) ?? false
        quality = (try? container.decodeIfPresent(VideoQuality.self, forKey: .quality)) ?? .p1080
        subtitleSettings = (try? container.decodeIfPresent(SubtitleSettings.self, forKey: .subtitleSettings)) ?? SubtitleSettings()
        youtubeAuthSettings = (try? container.decodeIfPresent(YouTubeAuthSettings.self, forKey: .youtubeAuthSettings)) ?? YouTubeAuthSettings()
        douyinAuthSettings = (try? container.decodeIfPresent(DouyinAuthSettings.self, forKey: .douyinAuthSettings)) ?? DouyinAuthSettings()
        socialVideoAuthSettings = try? container.decodeIfPresent(SocialVideoAuthSettings.self, forKey: .socialVideoAuthSettings)
        usesDouyinChromeDownload = (try? container.decodeIfPresent(Bool.self, forKey: .usesDouyinChromeDownload)) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(exportMP4, forKey: .exportMP4)
        try container.encode(exportMP3, forKey: .exportMP3)
        try container.encode(quality, forKey: .quality)
        try container.encode(subtitleSettings, forKey: .subtitleSettings)
        try container.encode(youtubeAuthSettings, forKey: .youtubeAuthSettings)
        try container.encode(douyinAuthSettings, forKey: .douyinAuthSettings)
        try container.encodeIfPresent(socialVideoAuthSettings, forKey: .socialVideoAuthSettings)
        try container.encode(usesDouyinChromeDownload, forKey: .usesDouyinChromeDownload)
    }
}

public enum YouTubeAuthMode: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case none
    case manualCookiesFile

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none:
            return "匿名下载"
        case .manualCookiesFile:
            return "手动 cookies.txt"
        }
    }
}

public struct YouTubeAuthSettings: Codable, Equatable, Sendable {
    public var youtubeAuthMode: YouTubeAuthMode
    public var youtubeCookiesFileBookmarkData: Data?
    public var youtubeCookiesFileDisplayName: String?
    public var youtubeUserAgent: String?

    public init(
        youtubeAuthMode: YouTubeAuthMode = .none,
        youtubeCookiesFileBookmarkData: Data? = nil,
        youtubeCookiesFileDisplayName: String? = nil,
        youtubeUserAgent: String? = nil
    ) {
        self.youtubeAuthMode = youtubeAuthMode
        self.youtubeCookiesFileBookmarkData = youtubeCookiesFileBookmarkData
        self.youtubeCookiesFileDisplayName = youtubeCookiesFileDisplayName
        self.youtubeUserAgent = youtubeUserAgent
    }

    public var hasSelectedCookiesFile: Bool {
        youtubeCookiesFileBookmarkData != nil
    }

    public var sanitizedUserAgent: String? {
        let trimmed = (youtubeUserAgent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func resolvingCookiesFileURL() -> URL? {
        guard youtubeAuthMode == .manualCookiesFile,
              let bookmarkData = youtubeCookiesFileBookmarkData else {
            return nil
        }

        var stale = false
        if let url = try? URL(
            resolvingBookmarkData: bookmarkData,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) {
            return url
        }

        stale = false
        return try? URL(
            resolvingBookmarkData: bookmarkData,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
    }
}

public struct YouTubeCookiesFileValidation: Equatable, Sendable {
    public var exists: Bool
    public var isReadable: Bool
    public var hasValidHeader: Bool
    public var containsYouTubeCookie: Bool
    public var size: Int64

    public var isValid: Bool {
        exists && isReadable && size > 0 && hasValidHeader && containsYouTubeCookie
    }
}

public enum YouTubeCookiesFileValidator {
    public static func validate(_ url: URL) -> YouTubeCookiesFileValidation {
        let fileManager = FileManager.default
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else {
            return YouTubeCookiesFileValidation(
                exists: false,
                isReadable: false,
                hasValidHeader: false,
                containsYouTubeCookie: false,
                size: 0
            )
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return YouTubeCookiesFileValidation(
                exists: true,
                isReadable: false,
                hasValidHeader: false,
                containsYouTubeCookie: false,
                size: size.int64Value
            )
        }
        defer {
            try? handle.close()
        }

        let sampleData = handle.readData(ofLength: 256 * 1024)
        let sample = String(data: sampleData, encoding: .utf8) ?? ""
        let firstLines = sample
            .components(separatedBy: .newlines)
            .prefix(8)
            .joined(separator: "\n")
            .lowercased()
        let lowercasedSample = sample.lowercased()
        return YouTubeCookiesFileValidation(
            exists: true,
            isReadable: true,
            hasValidHeader: firstLines.contains("# netscape http cookie file")
                || firstLines.contains("# http cookie file"),
            containsYouTubeCookie: lowercasedSample.contains("youtube.com")
                || lowercasedSample.contains(".youtube.com"),
            size: size.int64Value
        )
    }
}

public enum VideoQuality: String, CaseIterable, Codable, Identifiable, Sendable {
    case p720
    case p1080

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .p720:
            return "720p"
        case .p1080:
            return "1080p"
        }
    }

    public var maxHeight: Int {
        switch self {
        case .p720:
            return 720
        case .p1080:
            return 1080
        }
    }
}

public struct SubtitleSettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var languagePreset: SubtitleLanguagePreset
    public var customLanguages: String
    public var allowTranslatedSubtitles: Bool

    public init(
        isEnabled: Bool = false,
        languagePreset: SubtitleLanguagePreset = .chineseAndEnglish,
        customLanguages: String = "",
        allowTranslatedSubtitles: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.languagePreset = languagePreset
        self.customLanguages = customLanguages
        self.allowTranslatedSubtitles = allowTranslatedSubtitles
    }

    public func subLanguages(for platform: PlatformType) -> String {
        switch platform {
        case .youtube:
            let rawValue: String
            switch languagePreset {
            case .chineseAndEnglish:
                rawValue = "zh-Hans,zh-Hant,zh,en,en-US,en-GB"
            case .chineseOnly:
                rawValue = "zh-Hans,zh-Hant,zh"
            case .englishOnly:
                rawValue = "en,en-US,en-GB"
            case .custom:
                rawValue = customLanguages
            }
            return Self.withoutLiveChat(rawValue)
        case .bilibili:
            let rawValue: String
            switch languagePreset {
            case .chineseAndEnglish:
                rawValue = "zh.*,zh-CN,zh-Hans,zh-Hant,zh,en.*,en-US,en-GB,en"
            case .chineseOnly:
                rawValue = "zh.*,zh-CN,zh-Hans,zh-Hant,zh"
            case .englishOnly:
                rawValue = "en.*,en-US,en-GB,en"
            case .custom:
                rawValue = customLanguages
            }
            return Self.withoutLiveChat(rawValue)
        case .douyin, .instagram, .tiktok:
            return ""
        }
    }

    private static func withoutLiveChat(_ value: String) -> String {
        var components = value
            .split(separator: ",")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "-live_chat" }
        components.append("-live_chat")
        return components.joined(separator: ",")
    }
}

public enum SubtitleLanguagePreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case chineseAndEnglish
    case chineseOnly
    case englishOnly
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .chineseAndEnglish:
            return "中英字幕"
        case .chineseOnly:
            return "中文字幕"
        case .englishOnly:
            return "英文字幕"
        case .custom:
            return "自定义"
        }
    }
}
