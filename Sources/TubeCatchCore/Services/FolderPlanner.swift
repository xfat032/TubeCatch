import Foundation

public struct FolderPlan: Equatable, Sendable {
    public var keywordFolder: URL
    public var videoFolder: URL
    public var baseFileName: String

    public init(keywordFolder: URL, videoFolder: URL, baseFileName: String) {
        self.keywordFolder = keywordFolder
        self.videoFolder = videoFolder
        self.baseFileName = baseFileName
    }
}

public enum FolderPlannerError: LocalizedError, Sendable {
    case pathTooLong(String)
    case notWritable(String)

    public var errorDescription: String? {
        switch self {
        case .pathTooLong(let path):
            return "输出路径过长：\(path)"
        case .notWritable(let path):
            return "下载目录不可写：\(path)"
        }
    }
}

public struct FolderPlanner: @unchecked Sendable {
    public let rootURL: URL
    private let fileManager: FileManager

    public init(rootURL: URL? = nil, fileManager: FileManager = .default) {
        self.rootURL = rootURL ?? Self.defaultRootURL(fileManager: fileManager)
        self.fileManager = fileManager
    }

    public static func defaultRootURL(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads")
            .appendingPathComponent("TubeCatchDownloads")
    }

    public func prepareFolder(platform: PlatformType, keyword: String, title: String, videoID: String? = nil) throws -> FolderPlan {
        let keywordName = Self.sanitizedName(keyword)
        let titleName = Self.sanitizedName(title)
        try ensureWritableDirectory(rootURL)

        let platformFolder = rootURL.appendingPathComponent(platform.folderName, isDirectory: true)
        let keywordFolder: URL
        let videoFolder: URL
        let baseFileName: String

        if platform == .douyin {
            keywordFolder = platformFolder.appendingPathComponent(platform.defaultKeyword, isDirectory: true)
            try fileManager.createDirectory(at: keywordFolder, withIntermediateDirectories: true)
            videoFolder = keywordFolder
            baseFileName = Self.outputFileBaseName(platform: platform, titleName: titleName, videoID: videoID)
            try validatePathLength(videoFolder.appendingPathComponent("\(baseFileName).mp4"))
        } else {
            keywordFolder = platformFolder.appendingPathComponent(keywordName, isDirectory: true)
            try fileManager.createDirectory(at: keywordFolder, withIntermediateDirectories: true)
            let videoFolderName = try uniqueFolderName(
                in: keywordFolder,
                preferredName: Self.videoFolderName(platform: platform, titleName: titleName, videoID: videoID)
            )
            videoFolder = keywordFolder.appendingPathComponent(videoFolderName, isDirectory: true)
            try fileManager.createDirectory(at: videoFolder, withIntermediateDirectories: true)
            baseFileName = titleName
            try validatePathLength(videoFolder.appendingPathComponent("\(baseFileName).mp4"))
        }

        return FolderPlan(
            keywordFolder: keywordFolder,
            videoFolder: videoFolder,
            baseFileName: baseFileName
        )
    }

    /// Douyin uses a fixed flat folder, so planning it never needs a disk lookup.
    public static func planDouyinFolder(rootURL: URL, title: String, videoID: String?) -> FolderPlan {
        let folder = rootURL.appendingPathComponent(PlatformType.douyin.folderName, isDirectory: true)
            .appendingPathComponent(PlatformType.douyin.defaultKeyword, isDirectory: true)
        return FolderPlan(keywordFolder: folder, videoFolder: folder,
                          baseFileName: outputFileBaseName(platform: .douyin, titleName: sanitizedName(title), videoID: videoID))
    }

    /// Called by the download worker, after the task has appeared in the queue.
    public static func preparePlannedFolder(_ plan: FolderPlan) throws {
        let planner = FolderPlanner(rootURL: plan.videoFolder, fileManager: FileManager())
        try planner.validatePathLength(plan.videoFolder.appendingPathComponent("\(plan.baseFileName).mp4"))
        try planner.ensureWritableDirectory(plan.videoFolder)
    }

    public func containsDownloadedMedia(platform: PlatformType, keyword: String, title: String, videoID: String? = nil) -> Bool {
        let titleName = Self.sanitizedName(title)
        let baseFileName = Self.outputFileBaseName(platform: platform, titleName: titleName, videoID: videoID)
        let keywordFolder = rootURL
            .appendingPathComponent(platform.folderName, isDirectory: true)
            .appendingPathComponent(platform == .douyin ? platform.defaultKeyword : Self.sanitizedName(keyword), isDirectory: true)
        if containsMediaFile(in: keywordFolder, baseFileName: baseFileName) {
            return true
        }
        if platform != .douyin, baseFileName != titleName, containsMediaFile(in: keywordFolder, baseFileName: titleName) {
            return true
        }

        if platform == .douyin {
            return false
        }

        let videoFolder = keywordFolder.appendingPathComponent(Self.videoFolderName(platform: platform, titleName: titleName, videoID: videoID), isDirectory: true)
        if containsMedia(in: videoFolder) {
            return true
        }

        let legacyVideoFolder = keywordFolder.appendingPathComponent(titleName, isDirectory: true)
        guard legacyVideoFolder != videoFolder else { return false }
        return containsMedia(in: legacyVideoFolder)
    }

    public func isRootWritable() -> Bool {
        (try? ensureWritableDirectory(rootURL)) != nil
    }

    private func containsMedia(in videoFolder: URL) -> Bool {
        guard let contents = try? fileManager.contentsOfDirectory(at: videoFolder, includingPropertiesForKeys: nil) else {
            return false
        }
        return contents.contains { url in
            ["mp4", "mp3", "m4a", "webm", "mkv"].contains(url.pathExtension.lowercased())
        }
    }

    private func containsMediaFile(in folder: URL, baseFileName: String) -> Bool {
        ["mp4", "mp3", "m4a", "webm", "mkv"].contains { fileExtension in
            let url = folder.appendingPathComponent("\(baseFileName).\(fileExtension)")
            guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
                  let size = attributes[.size] as? NSNumber else {
                return false
            }
            return size.int64Value > 0
        }
    }

    public static func sanitizedName(_ rawValue: String) -> String {
        let illegalCharacters = CharacterSet(charactersIn: "/\\?%*|\"<>:")
            .union(.controlCharacters)
        let components = rawValue.components(separatedBy: illegalCharacters)
        let joined = components.joined(separator: " ")
        let collapsedWhitespace = joined
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let trimmed = collapsedWhitespace.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return trimmed.isEmpty ? "Untitled" : String(trimmed.prefix(120))
    }

    public static func videoIDShort(_ rawID: String?) -> String? {
        guard let rawID else { return nil }
        let suffix = rawID.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: true).last.map(String.init) ?? rawID
        let allowed = CharacterSet.alphanumerics
        let cleanedScalars = suffix.unicodeScalars.filter { allowed.contains($0) }
        let cleaned = String(String.UnicodeScalarView(cleanedScalars))
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(12))
    }

    public static func videoFolderName(platform: PlatformType, titleName: String, videoID: String?) -> String {
        outputFileBaseName(platform: platform, titleName: titleName, videoID: videoID)
    }

    public static func outputFileBaseName(platform: PlatformType, titleName: String, videoID: String?) -> String {
        if platform.isInstagramOrTikTok, let videoID {
            let prefix = platform.rawValue + "-"
            let rawID = videoID.hasPrefix(prefix) ? String(videoID.dropFirst(prefix.count)) : videoID
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
            let identifier = String(String.UnicodeScalarView(rawID.unicodeScalars.filter { allowed.contains($0) }).prefix(64))
            // TikTok IDs exceed 12 digits; truncating them can mistake a different video for an existing download.
            if !identifier.isEmpty { return "\(titleName)_\(identifier)" }
        }
        guard let shortID = platform == .douyin ? normalizedVideoID(videoID) : videoIDShort(videoID) else { return titleName }
        if platform == .douyin {
            return "\(titleName) [\(shortID)]"
        }
        return "\(titleName)_\(shortID)"
    }

    public static func normalizedVideoID(_ rawID: String?) -> String? {
        guard let rawID else { return nil }
        let suffix = rawID.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: true).last.map(String.init) ?? rawID
        let allowed = CharacterSet.alphanumerics
        let cleanedScalars = suffix.unicodeScalars.filter { allowed.contains($0) }
        let cleaned = String(String.UnicodeScalarView(cleanedScalars))
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(40))
    }

    private func ensureWritableDirectory(_ url: URL) throws {
        do {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            let probe = url.appendingPathComponent(".tubecatch-write-check-\(UUID().uuidString)")
            try Data().write(to: probe, options: .atomic)
            try? fileManager.removeItem(at: probe)
        } catch {
            throw FolderPlannerError.notWritable(url.path)
        }
    }

    private func validatePathLength(_ url: URL) throws {
        guard url.path.utf8.count <= 900 else {
            throw FolderPlannerError.pathTooLong(url.path)
        }
    }

    private func uniqueFolderName(in parent: URL, preferredName: String) throws -> String {
        guard folderIsAvailable(parent.appendingPathComponent(preferredName, isDirectory: true)) else {
            var index = 1
            while true {
                let candidate = "\(preferredName) (\(index))"
                if folderIsAvailable(parent.appendingPathComponent(candidate, isDirectory: true)) {
                    return candidate
                }
                index += 1
            }
        }
        return preferredName
    }

    private func folderIsAvailable(_ folder: URL) -> Bool {
        guard fileManager.fileExists(atPath: folder.path) else { return true }
        guard let contents = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return false
        }
        return contents.isEmpty
    }
}
