import Foundation

public struct DownloadTaskItem: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var platform: PlatformType
    public var videoID: String?
    public var title: String
    public var sourceURL: URL
    public var keyword: String
    public var outputFolder: URL
    public var baseFileName: String
    public var options: DownloadOptions
    public var status: DownloadStatus
    public var progress: Double
    public var speedText: String
    public var etaText: String
    public var downloadedBytes: Int64?
    public var totalBytes: Int64?
    public var sizeText: String
    public var commandLog: String
    public var errorMessage: String?
    public var statusMessage: String?
    public var processWarningMessage: String?
    public var createdAt: Date
    public var startedAt: Date?
    public var statusStartedAt: Date
    public var lastProcessOutputAt: Date?
    public var completedAt: Date?
    public var retryCount: Int
    public var automaticRetryCount: Int
    public var retryAfter: Date?
    public var subtitleStatus: SubtitleStatus
    public var subtitleRetryAfter: Date?
    public var subtitleFailureReason: String?
    public var subtitleFiles: [URL]

    public init(
        id: UUID = UUID(),
        platform: PlatformType = .youtube,
        videoID: String? = nil,
        title: String,
        sourceURL: URL,
        keyword: String,
        outputFolder: URL,
        baseFileName: String,
        options: DownloadOptions
    ) {
        self.id = id
        self.platform = platform
        self.videoID = videoID
        self.title = title
        self.sourceURL = sourceURL
        self.keyword = keyword
        self.outputFolder = outputFolder
        self.baseFileName = baseFileName
        self.options = options
        self.status = .queued
        self.progress = 0
        self.speedText = "等待"
        self.etaText = "等待"
        self.downloadedBytes = nil
        self.totalBytes = nil
        self.sizeText = "等待"
        self.commandLog = ""
        self.errorMessage = nil
        self.statusMessage = nil
        self.processWarningMessage = nil
        self.createdAt = Date()
        self.startedAt = nil
        self.statusStartedAt = self.createdAt
        self.lastProcessOutputAt = nil
        self.completedAt = nil
        self.retryCount = 0
        self.automaticRetryCount = 0
        self.retryAfter = nil
        self.subtitleStatus = options.subtitleSettings.isEnabled ? .pending : .notRequested
        self.subtitleRetryAfter = nil
        self.subtitleFailureReason = nil
        self.subtitleFiles = []
    }

    enum CodingKeys: String, CodingKey {
        case id
        case platform
        case videoID
        case title
        case sourceURL
        case keyword
        case outputFolder
        case baseFileName
        case options
        case status
        case progress
        case speedText
        case etaText
        case downloadedBytes
        case totalBytes
        case sizeText
        case commandLog
        case errorMessage
        case statusMessage
        case processWarningMessage
        case createdAt
        case startedAt
        case statusStartedAt
        case lastProcessOutputAt
        case completedAt
        case retryCount
        case automaticRetryCount
        case retryAfter
        case subtitleStatus
        case subtitleRetryAfter
        case subtitleFailureReason
        case subtitleFiles
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedPlatform = (try? container.decodeIfPresent(PlatformType.self, forKey: .platform)) ?? .youtube
        let decodedTitle = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? "下载记录"
        let decodedCreatedAt = (try? container.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()

        id = (try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        platform = decodedPlatform
        videoID = try? container.decodeIfPresent(String.self, forKey: .videoID)
        title = decodedTitle
        sourceURL = (try? container.decodeIfPresent(URL.self, forKey: .sourceURL)) ?? URL(fileURLWithPath: "/")
        keyword = (try? container.decodeIfPresent(String.self, forKey: .keyword)) ?? decodedPlatform.defaultKeyword
        outputFolder = (try? container.decodeIfPresent(URL.self, forKey: .outputFolder))
            ?? FileManager.default.homeDirectoryForCurrentUser
        baseFileName = (try? container.decodeIfPresent(String.self, forKey: .baseFileName)) ?? decodedTitle
        options = (try? container.decodeIfPresent(DownloadOptions.self, forKey: .options)) ?? DownloadOptions()
        status = (try? container.decodeIfPresent(DownloadStatus.self, forKey: .status)) ?? .queued
        progress = (try? container.decodeIfPresent(Double.self, forKey: .progress)) ?? 0
        speedText = (try? container.decodeIfPresent(String.self, forKey: .speedText)) ?? "等待"
        etaText = (try? container.decodeIfPresent(String.self, forKey: .etaText)) ?? "等待"
        downloadedBytes = try? container.decodeIfPresent(Int64.self, forKey: .downloadedBytes)
        totalBytes = try? container.decodeIfPresent(Int64.self, forKey: .totalBytes)
        sizeText = (try? container.decodeIfPresent(String.self, forKey: .sizeText)) ?? "等待"
        commandLog = (try? container.decodeIfPresent(String.self, forKey: .commandLog)) ?? ""
        errorMessage = try? container.decodeIfPresent(String.self, forKey: .errorMessage)
        statusMessage = try? container.decodeIfPresent(String.self, forKey: .statusMessage)
        processWarningMessage = try? container.decodeIfPresent(String.self, forKey: .processWarningMessage)
        createdAt = decodedCreatedAt
        startedAt = try? container.decodeIfPresent(Date.self, forKey: .startedAt)
        statusStartedAt = (try? container.decodeIfPresent(Date.self, forKey: .statusStartedAt)) ?? decodedCreatedAt
        lastProcessOutputAt = try? container.decodeIfPresent(Date.self, forKey: .lastProcessOutputAt)
        completedAt = try? container.decodeIfPresent(Date.self, forKey: .completedAt)
        retryCount = (try? container.decodeIfPresent(Int.self, forKey: .retryCount)) ?? 0
        automaticRetryCount = (try? container.decodeIfPresent(Int.self, forKey: .automaticRetryCount)) ?? 0
        retryAfter = try? container.decodeIfPresent(Date.self, forKey: .retryAfter)
        subtitleStatus = (try? container.decodeIfPresent(SubtitleStatus.self, forKey: .subtitleStatus))
            ?? (options.subtitleSettings.isEnabled ? .pending : .notRequested)
        subtitleRetryAfter = try? container.decodeIfPresent(Date.self, forKey: .subtitleRetryAfter)
        subtitleFailureReason = try? container.decodeIfPresent(String.self, forKey: .subtitleFailureReason)
        subtitleFiles = (try? container.decodeIfPresent([URL].self, forKey: .subtitleFiles)) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(platform, forKey: .platform)
        try container.encodeIfPresent(videoID, forKey: .videoID)
        try container.encode(title, forKey: .title)
        try container.encode(sourceURL, forKey: .sourceURL)
        try container.encode(keyword, forKey: .keyword)
        try container.encode(outputFolder, forKey: .outputFolder)
        try container.encode(baseFileName, forKey: .baseFileName)
        try container.encode(options, forKey: .options)
        try container.encode(status, forKey: .status)
        try container.encode(progress, forKey: .progress)
        try container.encode(speedText, forKey: .speedText)
        try container.encode(etaText, forKey: .etaText)
        try container.encodeIfPresent(downloadedBytes, forKey: .downloadedBytes)
        try container.encodeIfPresent(totalBytes, forKey: .totalBytes)
        try container.encode(sizeText, forKey: .sizeText)
        try container.encode(commandLog, forKey: .commandLog)
        try container.encodeIfPresent(errorMessage, forKey: .errorMessage)
        try container.encodeIfPresent(statusMessage, forKey: .statusMessage)
        try container.encodeIfPresent(processWarningMessage, forKey: .processWarningMessage)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(startedAt, forKey: .startedAt)
        try container.encode(statusStartedAt, forKey: .statusStartedAt)
        try container.encodeIfPresent(lastProcessOutputAt, forKey: .lastProcessOutputAt)
        try container.encodeIfPresent(completedAt, forKey: .completedAt)
        try container.encode(retryCount, forKey: .retryCount)
        try container.encode(automaticRetryCount, forKey: .automaticRetryCount)
        try container.encodeIfPresent(retryAfter, forKey: .retryAfter)
        try container.encode(subtitleStatus, forKey: .subtitleStatus)
        try container.encodeIfPresent(subtitleRetryAfter, forKey: .subtitleRetryAfter)
        try container.encodeIfPresent(subtitleFailureReason, forKey: .subtitleFailureReason)
        try container.encode(subtitleFiles, forKey: .subtitleFiles)
    }

    public var hasMP4: Bool {
        finalFileExists("\(baseFileName).mp4")
    }

    public var hasMP3: Bool {
        finalFileExists("\(baseFileName).mp3")
    }

    public var hasAnyFinalMediaFile: Bool {
        !finalMediaExtensionsInOutputFolder().isEmpty
    }

    public var existingOutputSummary: String {
        var files: [String] = []
        if hasMP4 { files.append("mp4") }
        if hasMP3 { files.append("mp3") }
        let subtitleCount = existingSubtitleFiles.count
        if subtitleCount > 0 { files.append("\(subtitleCount) 字幕") }
        if files.isEmpty {
            files = finalMediaExtensionsInOutputFolder()
        }
        return files.isEmpty ? "无" : files.joined(separator: " / ")
    }

    public var existingSubtitleFiles: [URL] {
        Self.subtitleFiles(in: outputFolder, baseFileName: baseFileName)
    }

    public var hasExistingSubtitleFiles: Bool {
        !existingSubtitleFiles.isEmpty
    }

    private func finalFileExists(_ filename: String) -> Bool {
        let url = outputFolder.appendingPathComponent(filename)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else {
            return false
        }
        return size.int64Value > 0
    }

    private func finalMediaExtensionsInOutputFolder() -> [String] {
        let supportedExtensions = Set(["mp4", "mp3", "m4a", "webm", "mkv"])
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: outputFolder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let extensions = urls.compactMap { url -> String? in
            let pathExtension = url.pathExtension.lowercased()
            guard supportedExtensions.contains(pathExtension),
                  !url.lastPathComponent.hasSuffix(".part") else {
                return nil
            }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true,
                  let size = values?.fileSize,
                  size > 0 else {
                return nil
            }
            return pathExtension
        }

        return Array(Set(extensions)).sorted()
    }

    public static func subtitleFiles(in folder: URL, baseFileName: String) -> [URL] {
        let supportedExtensions = Set(["srt", "vtt", "ass", "ttml"])
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return urls.filter { url in
            let pathExtension = url.pathExtension.lowercased()
            guard supportedExtensions.contains(pathExtension),
                  url.lastPathComponent.hasPrefix(baseFileName + ".") || url.lastPathComponent.contains(baseFileName),
                  !url.lastPathComponent.hasSuffix(".part") else {
                return false
            }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            return values?.isRegularFile == true && (values?.fileSize ?? 0) > 0
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

public enum SubtitleStatus: Codable, Equatable, Sendable {
    case notRequested
    case pending
    case downloading
    case downloaded(count: Int)
    case notFound
    case failed(reason: String)

    public var title: String {
        switch self {
        case .notRequested:
            return "字幕：未请求"
        case .pending:
            return "字幕：等待下载"
        case .downloading:
            return "字幕：正在下载..."
        case .downloaded(let count):
            return "字幕：已保存 \(count) 个字幕"
        case .notFound:
            return "字幕：该视频没有可用字幕"
        case .failed(let reason):
            if reason.contains("限流") {
                return "字幕：被平台限流，稍后可补齐"
            }
            return "字幕：下载失败，但视频已完成"
        }
    }

    public var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

public enum DownloadTaskSort {
    public static func currentDisplay(_ tasks: [DownloadTaskItem]) -> [DownloadTaskItem] {
        tasks.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id.uuidString > rhs.id.uuidString
        }
    }

    public static func historyDisplay(_ tasks: [DownloadTaskItem]) -> [DownloadTaskItem] {
        tasks.sorted { lhs, rhs in
            let lhsDate = lhs.completedAt ?? lhs.createdAt
            let rhsDate = rhs.completedAt ?? rhs.createdAt
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.id.uuidString > rhs.id.uuidString
        }
    }
}

public enum DownloadStatus: String, Codable, Sendable {
    case queued
    case preparing
    case downloading
    case postProcessing
    case verifyingFinalFile
    case cleaningTempFiles
    case completed
    case completedWithWarning
    case failed
    case cancelled

    public var title: String {
        switch self {
        case .queued:
            return "等待中"
        case .preparing:
            return "准备中"
        case .downloading:
            return "下载中"
        case .postProcessing:
            return "处理中"
        case .verifyingFinalFile:
            return "验证中"
        case .cleaningTempFiles:
            return "清理中"
        case .completed:
            return "已完成"
        case .completedWithWarning:
            return "有警告"
        case .failed:
            return "失败"
        case .cancelled:
            return "已取消"
        }
    }

    public var canCancel: Bool {
        switch self {
        case .queued, .preparing, .downloading, .postProcessing, .verifyingFinalFile, .cleaningTempFiles:
            return true
        case .completed, .completedWithWarning, .failed, .cancelled:
            return false
        }
    }
}
