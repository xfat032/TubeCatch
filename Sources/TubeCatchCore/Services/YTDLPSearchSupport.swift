import Foundation

struct SearchStderrSummary {
    var unavailableIssueCount: Int
    var fatalLines: [String]
}

struct YTDLPProcessOutput {
    var stdout: String
    var stderr: String
    var terminationStatus: Int32
}

enum YTDLPSearchSupport {
    static func findYTDLP() -> String? {
        let projectRoot = projectRootURL()
        let resourceURL = Bundle.main.resourceURL
        let candidates = [
            resourceURL?.appendingPathComponent("Binaries/yt-dlp").path,
            projectRoot.appendingPathComponent("Resources/Binaries/yt-dlp").path,
            projectRoot.appendingPathComponent(".venv/bin/yt-dlp").path,
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
            "/usr/bin/yt-dlp"
        ].compactMap(\.self)

        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    static func runYTDLP(
        executablePath: String,
        query: String,
        flatPlaylist: Bool = false,
        dumpSingleJSON: Bool = false,
        showWarnings: Bool = false,
        extraArguments: [String] = [],
        operationID: UUID? = nil,
        processRegistry: DownloadProcessRegistry = .shared
    ) throws -> YTDLPProcessOutput {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TubeCatch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }

        let stdoutURL = temporaryDirectory.appendingPathComponent("stdout.jsonl")
        let stderrURL = temporaryDirectory.appendingPathComponent("stderr.txt")
        FileManager.default.createFile(atPath: stdoutURL.path, contents: nil)
        FileManager.default.createFile(atPath: stderrURL.path, contents: nil)

        let stdoutHandle = try FileHandle(forWritingTo: stdoutURL)
        let stderrHandle = try FileHandle(forWritingTo: stderrURL)
        defer {
            try? stdoutHandle.close()
            try? stderrHandle.close()
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        var arguments = [
            dumpSingleJSON ? "--dump-single-json" : "--dump-json",
            "--skip-download",
            "--ignore-errors",
            "--ignore-no-formats-error",
            "--user-agent", Self.desktopUserAgent,
            "--no-playlist"
        ]
        if !showWarnings {
            arguments.append("--no-warnings")
        }
        arguments.append(contentsOf: YTDLPJavaScriptRuntime.arguments())
        if flatPlaylist {
            arguments.append("--flat-playlist")
        }
        arguments.append(contentsOf: extraArguments)
        arguments.append(query)
        process.arguments = arguments
        process.environment = processEnvironment()
        process.standardOutput = stdoutHandle
        process.standardError = stderrHandle
        var terminationRequested = false

        do {
            if let operationID {
                processRegistry.register(process, for: operationID)
            }
            defer {
                if let operationID {
                    terminationRequested = processRegistry.wasTerminationRequested(for: operationID)
                    processRegistry.unregister(taskID: operationID)
                }
            }
            try process.run()
            if let operationID, processRegistry.wasTerminationRequested(for: operationID), process.isRunning {
                process.terminate()
            }
            process.waitUntilExit()
        } catch {
            throw SearchServiceError.processFailed("yt-dlp 搜索启动失败：\(error.localizedDescription)")
        }

        try? stdoutHandle.synchronize()
        try? stderrHandle.synchronize()

        let stdout = (try? String(contentsOf: stdoutURL, encoding: .utf8)) ?? ""
        let stderr = (try? String(contentsOf: stderrURL, encoding: .utf8)) ?? ""
        if operationID != nil, terminationRequested {
            throw SearchServiceError.cancelled
        }

        return YTDLPProcessOutput(
            stdout: stdout,
            stderr: stderr,
            terminationStatus: process.terminationStatus
        )
    }

    static func parseSearchOutputWithDiagnostics(_ output: String, platform: PlatformType) throws -> SearchResponse {
        let decoder = JSONDecoder()
        let items = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("{") && $0.hasSuffix("}") }

        var videos: [VideoItem] = []
        var skippedUnavailableCount = 0
        for line in items {
            guard let data = line.data(using: .utf8) else { continue }
            do {
                let item = try decoder.decode(YTDLPSearchItem.self, from: data)
                if item.isUnavailableForSearch {
                    skippedUnavailableCount += 1
                    continue
                }
                guard let video = item.videoItem(platform: platform) else { continue }
                videos.append(video)
            } catch {
                throw SearchServiceError.parseFailed("yt-dlp 搜索结果解析失败：\(error.localizedDescription)")
            }
        }
        return SearchResponse(videos: videos, skippedUnavailableCount: skippedUnavailableCount)
    }

    static func parseUploadDate(_ rawValue: String?) -> Date? {
        guard let rawValue, rawValue.count == 8 else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        return formatter.date(from: rawValue)
    }

    static func summarizeSearchStderr(_ stderr: String) -> SearchStderrSummary {
        let lines = stderr
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var unavailableIssueCount = 0
        var fatalLines: [String] = []

        for line in lines where line.isSearchErrorLine {
            if line.isUnavailableSearchItemError {
                unavailableIssueCount += 1
            } else {
                fatalLines.append(line)
            }
        }

        return SearchStderrSummary(
            unavailableIssueCount: unavailableIssueCount,
            fatalLines: fatalLines
        )
    }

    static func searchFailureMessage(from stderr: String) -> String {
        let lines = stderr
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .suffix(8)
        let message = lines.joined(separator: "\n")
        return message.isEmpty ? "yt-dlp 搜索失败。" : message
    }

    private static func projectRootURL() -> URL {
        let bundleURL = Bundle.main.bundleURL
        if bundleURL.pathExtension == "app" {
            return bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }

    private static func processEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let path = environment["PATH"] ?? ""
        let additions = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        environment["PATH"] = ([path] + additions).filter { !$0.isEmpty }.joined(separator: ":")
        return environment
    }

    static var desktopUserAgent: String {
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    }
}

private struct YTDLPSearchItem: Decodable {
    var id: String?
    var title: String?
    var uploader: String?
    var channel: String?
    var duration: Double?
    var uploadDate: String?
    var timestamp: Double?
    var releaseTimestamp: Double?
    var thumbnail: String?
    var thumbnails: [YTDLPThumbnail]?
    var url: String?
    var webpageURL: String?
    var originalURL: String?
    var liveStatus: String?
    var isLive: Bool?
    var availability: String?
    var ageLimit: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case uploader
        case channel
        case duration
        case uploadDate = "upload_date"
        case timestamp
        case releaseTimestamp = "release_timestamp"
        case thumbnail
        case thumbnails
        case url
        case webpageURL = "webpage_url"
        case originalURL = "original_url"
        case liveStatus = "live_status"
        case isLive = "is_live"
        case availability
        case ageLimit = "age_limit"
    }

    var isUnavailableForSearch: Bool {
        if let ageLimit, ageLimit >= 18 {
            return true
        }

        let availabilityText = (availability ?? "").lowercased()
        if availabilityText.contains("private")
            || availabilityText.contains("deleted")
            || availabilityText.contains("unavailable")
            || availabilityText.contains("blocked")
            || availabilityText.contains("premium")
            || availabilityText.contains("subscriber")
            || availabilityText.contains("needs_auth") {
            return true
        }

        let titleText = (title ?? "").lowercased()
        return titleText.contains("private video")
            || titleText.contains("deleted video")
            || titleText.contains("video unavailable")
            || titleText.contains("this video is not available")
            || titleText.contains("age restricted")
            || titleText.contains("age-restricted")
            || titleText.contains("region blocked")
    }

    func videoItem(platform: PlatformType) -> VideoItem? {
        guard let id, !id.isEmpty else { return nil }
        guard let url = resolvedURL(platform: platform, id: id) else { return nil }

        let publishedAt = YTDLPSearchSupport.parseUploadDate(uploadDate) ?? timestampDate
        let resolvedTitle = (title ?? "Untitled").decodedHTMLEntities()
        let resolvedUploader = (uploader ?? channel ?? "未知作者").decodedHTMLEntities()
        let live = isLive == true || liveStatus == "is_live" || liveStatus == "live"

        return VideoItem(
            id: "\(platform.rawValue)-\(id)",
            platform: platform,
            title: resolvedTitle,
            url: url,
            originalURL: originalURL.flatMap(URL.init(string:)),
            channel: resolvedUploader,
            publishedAt: publishedAt,
            thumbnailURL: thumbnailURL,
            durationSeconds: Int(duration ?? 0),
            publishedText: displayDate(from: publishedAt, fallback: uploadDate ?? "未知日期"),
            isLive: live
        )
    }

    private var timestampDate: Date? {
        guard let value = timestamp ?? releaseTimestamp else { return nil }
        return Date(timeIntervalSince1970: value)
    }

    private func resolvedURL(platform: PlatformType, id: String) -> URL? {
        if let webpageURL, let url = URL(string: webpageURL) {
            return url
        }
        if let originalURL, let url = URL(string: originalURL) {
            return url
        }
        if let rawURL = self.url, let url = URL(string: rawURL), url.scheme != nil {
            return url
        }

        switch platform {
        case .youtube:
            return URL(string: "https://www.youtube.com/watch?v=\(id)")
        case .bilibili:
            return URL(string: "https://www.bilibili.com/video/\(id)")
        case .douyin:
            return URL(string: "https://www.douyin.com/video/\(id)")
        case .instagram, .tiktok:
            return nil
        }
    }

    private var thumbnailURL: URL? {
        if let thumbnail, let url = URL(string: thumbnail) {
            return url
        }
        return thumbnails?
            .compactMap { thumbnail -> (Int, URL)? in
                guard let url = URL(string: thumbnail.url) else { return nil }
                return ((thumbnail.width ?? 0) * (thumbnail.height ?? 0), url)
            }
            .max { $0.0 < $1.0 }?
            .1
    }

    private func displayDate(from date: Date?, fallback: String) -> String {
        guard let date else { return fallback }
        return DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none)
    }
}

private struct YTDLPThumbnail: Decodable {
    var url: String
    var width: Int?
    var height: Int?
}

private extension String {
    var isSearchErrorLine: Bool {
        localizedCaseInsensitiveContains("ERROR")
            || localizedCaseInsensitiveContains("WARNING")
            || localizedCaseInsensitiveContains("Traceback")
    }

    var isUnavailableSearchItemError: Bool {
        let lowercasedLine = lowercased()
        return lowercasedLine.contains("this video is not available")
            || lowercasedLine.contains("video is not available")
            || lowercasedLine.contains("video unavailable")
            || lowercasedLine.contains("private video")
            || lowercasedLine.contains("deleted video")
            || lowercasedLine.contains("has been removed")
            || lowercasedLine.contains("not available in your country")
            || lowercasedLine.contains("not available from your location")
            || lowercasedLine.contains("region blocked")
            || lowercasedLine.contains("geo restricted")
            || lowercasedLine.contains("geo-restricted")
            || lowercasedLine.contains("age restricted")
            || lowercasedLine.contains("age-restricted")
    }

    func decodedHTMLEntities() -> String {
        var decoded = self
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")

        let pattern = #"&#(\d+);"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return decoded
        }

        let matches = regex.matches(
            in: decoded,
            range: NSRange(decoded.startIndex..<decoded.endIndex, in: decoded)
        ).reversed()

        for match in matches {
            guard let fullRange = Range(match.range(at: 0), in: decoded),
                  let numberRange = Range(match.range(at: 1), in: decoded),
                  let scalarValue = UInt32(decoded[numberRange]),
                  let scalar = UnicodeScalar(scalarValue) else {
                continue
            }
            decoded.replaceSubrange(fullRange, with: String(Character(scalar)))
        }

        return decoded
    }
}
