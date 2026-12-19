import Foundation
import TubeCatchCore

struct BrowserCookieImportResult: Sendable {
    var cookiesURL: URL
    var browser: BrowserCookieSource
    var terminationStatus: Int32
    var validation: YouTubeCookiesFileValidation
    var diagnosticSummary: String
}

struct DouyinBrowserCookieImportResult: Sendable {
    var cookiesURL: URL
    var browser: BrowserCookieSource
    var terminationStatus: Int32
    var validation: DouyinCookiesFileValidation
    var diagnosticSummary: String
}

enum BrowserCookieImportError: LocalizedError {
    case ytdlpUnavailable
    case processLaunchFailed(String)
    case noCookieFile(String)
    case invalidCookieFile(String)

    var errorDescription: String? {
        switch self {
        case .ytdlpUnavailable:
            return "yt-dlp 不可用，无法从浏览器读取登录状态。"
        case .processLaunchFailed(let message):
            return "读取浏览器登录状态失败：\(message)"
        case .noCookieFile(let message):
            return "没有从浏览器读取到可用 Cookie。\(message)"
        case .invalidCookieFile(let message):
            return "已读取浏览器状态，但没有拿到可用的登录状态。\(message)"
        }
    }
}

struct BrowserCookieImportService: Sendable {
    func importSocialVideoCookies(from browser: BrowserCookieSource, platform: PlatformType,
                                 ytdlpPath: String, outputURL: URL, probeURL: URL? = nil) async throws {
        let address = probeURL ?? URL(string: platform == .instagram ? "https://www.instagram.com/" : "https://www.tiktok.com/")!
        guard platform.isInstagramOrTikTok, address.scheme == "https", address.user == nil, address.password == nil,
              address.port == nil,
              [platform == .instagram ? "www.instagram.com" : "www.tiktok.com", platform == .instagram ? "instagram.com" : "tiktok.com"]
                .contains(address.host ?? "") else {
            throw BrowserCookieImportError.invalidCookieFile("请选择本平台的登录状态。")
        }
        let operationID = UUID()
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let imported = try Self.runImportAndFilter(from: browser, ytdlpPath: ytdlpPath,
                probeURL: address.absoluteString, filteredFileName: "\(platform.rawValue)-cookies.txt",
                extraArguments: ["--ignore-config", "--playlist-end", "1", "--socket-timeout", "20", "--retries", "0", "--extractor-retries", "0"],
                operationID: operationID,
                filter: { SocialVideoAuthSettings.filteredCookieText($0, platform: platform) })
            defer { imported.cleanup() }
            try Task.checkCancellation()
            guard SocialVideoAuthSettings.isValidCookieFile(imported.filteredCookiesURL, platform: platform) else {
                throw BrowserCookieImportError.invalidCookieFile("请确认该浏览器已登录 \(platform.title)。")
            }
            try Self.finalizeImportedCookies(tempURL: imported.filteredCookiesURL, outputURL: outputURL)
        }
        try await withTaskCancellationHandler { try await worker.value } onCancel: {
            worker.cancel()
            DownloadProcessRegistry.shared.terminateProcess(for: operationID)
        }
    }

    func importYouTubeCookies(
        from browser: BrowserCookieSource,
        ytdlpPath: String,
        outputURL: URL
    ) async throws -> BrowserCookieImportResult {
        try await Task.detached(priority: .userInitiated) {
            try Self.runImport(from: browser, ytdlpPath: ytdlpPath, outputURL: outputURL)
        }.value
    }

    func importDouyinCookies(
        from browser: BrowserCookieSource,
        ytdlpPath: String,
        outputURL: URL,
        probeURL: URL
    ) async throws -> DouyinBrowserCookieImportResult {
        try await Task.detached(priority: .userInitiated) {
            try Self.runDouyinImport(
                from: browser,
                ytdlpPath: ytdlpPath,
                outputURL: outputURL,
                probeURL: probeURL
            )
        }.value
    }

    private static func runImport(
        from browser: BrowserCookieSource,
        ytdlpPath: String,
        outputURL: URL
    ) throws -> BrowserCookieImportResult {
        let imported = try runImportAndFilter(
            from: browser,
            ytdlpPath: ytdlpPath,
            probeURL: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            filteredFileName: "youtube-cookies.txt",
            filter: filteredYouTubeCookieText
        )
        defer { imported.cleanup() }
        let validation = YouTubeCookiesFileValidator.validate(imported.filteredCookiesURL)
        guard validation.isValid else {
            throw BrowserCookieImportError.invalidCookieFile(
                Self.validationMessage(validation, diagnostics: imported.diagnosticSummary)
            )
        }

        try finalizeImportedCookies(tempURL: imported.filteredCookiesURL, outputURL: outputURL)

        return BrowserCookieImportResult(
            cookiesURL: outputURL,
            browser: browser,
            terminationStatus: imported.terminationStatus,
            validation: validation,
            diagnosticSummary: imported.diagnosticSummary
        )
    }

    private static func runDouyinImport(
        from browser: BrowserCookieSource,
        ytdlpPath: String,
        outputURL: URL,
        probeURL: URL
    ) throws -> DouyinBrowserCookieImportResult {
        AppLogger.shared.douyinAuth(
            "event=import-start browser=\(browser.rawValue) probeHost=\(probeURL.host ?? "unknown")"
        )

        do {
            let imported = try runImportAndFilter(
                from: browser,
                ytdlpPath: ytdlpPath,
                probeURL: probeURL.absoluteString,
                filteredFileName: "douyin-cookies.txt",
                filter: filteredDouyinCookieText
            )
            defer { imported.cleanup() }

            AppLogger.shared.douyinAuth(
                "event=browser-export-finished browser=\(browser.rawValue) exitCode=\(imported.terminationStatus) rawCookieLines=\(imported.audit.rawCookieLineCount) acceptedCookieLines=\(imported.audit.acceptedCookieLineCount) acceptedDomains=\(imported.audit.acceptedDomainSummary)"
            )

            let validation = DouyinCookiesFileValidator.validate(imported.filteredCookiesURL)
            AppLogger.shared.douyinAuth(
                "event=filtered-file-validation exists=\(validation.exists) readable=\(validation.isReadable) headerValid=\(validation.hasValidHeader) containsDouyinCookie=\(validation.containsDouyinCookie) bytes=\(validation.size)"
            )
            guard validation.isValid else {
                throw BrowserCookieImportError.invalidCookieFile(
                    Self.douyinValidationMessage(validation, diagnostics: imported.diagnosticSummary)
                )
            }

            try finalizeImportedCookies(tempURL: imported.filteredCookiesURL, outputURL: outputURL)
            AppLogger.shared.douyinAuth(
                "event=import-saved outputFile=douyin-cookies.txt bytes=\(validation.size)"
            )

            return DouyinBrowserCookieImportResult(
                cookiesURL: outputURL,
                browser: browser,
                terminationStatus: imported.terminationStatus,
                validation: validation,
                diagnosticSummary: imported.diagnosticSummary
            )
        } catch let error as BrowserCookieImportError {
            AppLogger.shared.douyinAuth(
                "event=import-failed browser=\(browser.rawValue) category=\(error.logCategory)"
            )
            throw error
        } catch {
            AppLogger.shared.douyinAuth(
                "event=import-failed browser=\(browser.rawValue) category=unexpected"
            )
            throw error
        }
    }

    private static func runImportAndFilter(
        from browser: BrowserCookieSource,
        ytdlpPath: String,
        probeURL: String,
        filteredFileName: String,
        extraArguments: [String] = [],
        operationID: UUID? = nil,
        filter: (String) -> String
    ) throws -> ImportedCookieFile {
        let fileManager = FileManager.default
        let workingDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("TubeCatchBrowserCookies-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        var shouldKeepWorkingDirectory = false
        defer {
            if !shouldKeepWorkingDirectory {
                try? fileManager.removeItem(at: workingDirectory)
            }
        }

        let rawCookiesURL = workingDirectory.appendingPathComponent("raw-cookies.txt")
        let filteredCookiesURL = workingDirectory.appendingPathComponent(filteredFileName)
        let stdoutURL = workingDirectory.appendingPathComponent("stdout.txt")
        let stderrURL = workingDirectory.appendingPathComponent("stderr.txt")
        fileManager.createFile(atPath: stdoutURL.path, contents: nil)
        fileManager.createFile(atPath: stderrURL.path, contents: nil)

        let stdoutHandle = try FileHandle(forWritingTo: stdoutURL)
        let stderrHandle = try FileHandle(forWritingTo: stderrURL)
        defer {
            try? stdoutHandle.close()
            try? stderrHandle.close()
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ytdlpPath)
        process.arguments = [
            "--cookies-from-browser", browser.ytdlpArgument,
            "--cookies", rawCookiesURL.path,
            "--skip-download",
            "--simulate",
            "--no-warnings",
            "--no-playlist",
        ] + extraArguments + [probeURL]
        process.standardOutput = stdoutHandle
        process.standardError = stderrHandle

        if let operationID { DownloadProcessRegistry.shared.register(process, for: operationID) }
        defer { if let operationID { DownloadProcessRegistry.shared.unregister(taskID: operationID) } }

        do {
            try process.run()
            if let operationID, DownloadProcessRegistry.shared.wasTerminationRequested(for: operationID), process.isRunning {
                process.terminate()
            }
            process.waitUntilExit()
        } catch {
            throw BrowserCookieImportError.processLaunchFailed(error.localizedDescription)
        }

        if let operationID, DownloadProcessRegistry.shared.wasTerminationRequested(for: operationID) {
            throw CancellationError()
        }

        try? stdoutHandle.synchronize()
        try? stderrHandle.synchronize()

        let stdout = (try? String(contentsOf: stdoutURL, encoding: .utf8)) ?? ""
        let stderr = (try? String(contentsOf: stderrURL, encoding: .utf8)) ?? ""
        let diagnosticSummary = Self.diagnosticSummary(stdout: stdout, stderr: stderr)

        guard fileManager.fileExists(atPath: rawCookiesURL.path) else {
            throw BrowserCookieImportError.noCookieFile(diagnosticSummary)
        }

        let rawCookies = (try? String(contentsOf: rawCookiesURL, encoding: .utf8)) ?? ""
        let filteredCookies = filter(rawCookies)
        try filteredCookies.write(to: filteredCookiesURL, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: filteredCookiesURL.path)
        shouldKeepWorkingDirectory = true

        return ImportedCookieFile(
            workingDirectory: workingDirectory,
            filteredCookiesURL: filteredCookiesURL,
            terminationStatus: process.terminationStatus,
            diagnosticSummary: diagnosticSummary,
            audit: CookieImportAudit(rawCookies: rawCookies, filteredCookies: filteredCookies)
        )
    }

    private static func filteredYouTubeCookieText(_ rawText: String) -> String {
        var lines: [String] = [
            "# Netscape HTTP Cookie File",
            "# Generated by TubeCatch from a user-approved browser cookie import."
        ]

        for rawLine in rawText.components(separatedBy: .newlines) {
            guard let line = normalizedCookieLine(rawLine) else { continue }
            let columns = line.components(separatedBy: "\t")
            guard let domain = columns.first?.lowercased() else { continue }
            if domain.contains("youtube.com") || domain.contains("google.com") {
                lines.append(line)
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func filteredDouyinCookieText(_ rawText: String) -> String {
        var lines: [String] = [
            "# Netscape HTTP Cookie File",
            "# Generated by TubeCatch from a user-approved browser cookie import."
        ]

        for rawLine in rawText.components(separatedBy: .newlines) {
            guard let line = normalizedCookieLine(rawLine) else { continue }
            let columns = line.components(separatedBy: "\t")
            guard let domain = columns.first?.lowercased() else { continue }
            if isDouyinCookieDomain(domain) {
                lines.append(line)
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func validationMessage(_ validation: YouTubeCookiesFileValidation, diagnostics: String) -> String {
        if !validation.exists {
            return "未生成 cookies.txt。\(diagnostics)"
        }
        if !validation.isReadable {
            return "cookies.txt 不可读取。\(diagnostics)"
        }
        if !validation.hasValidHeader {
            return "cookies.txt 缺少 Netscape 文件头。\(diagnostics)"
        }
        if !validation.containsYouTubeCookie {
            return "未检测到 youtube.com Cookie。请确认浏览器已登录 YouTube。\(diagnostics)"
        }
        return diagnostics
    }

    private static func douyinValidationMessage(_ validation: DouyinCookiesFileValidation, diagnostics: String) -> String {
        if !validation.exists {
            return "未生成抖音认证文件。\(diagnostics)"
        }
        if !validation.isReadable {
            return "抖音认证文件不可读取。\(diagnostics)"
        }
        if !validation.hasValidHeader {
            return "抖音认证文件缺少 Netscape 文件头。\(diagnostics)"
        }
        if !validation.containsDouyinCookie {
            return "已读取浏览器 Cookie，但没有筛出可用的抖音登录状态。请确认当前浏览器资料已登录抖音，并先在该浏览器里打开目标视频。\(diagnostics)"
        }
        return diagnostics
    }

    private static func isDouyinCookieDomain(_ domain: String) -> Bool {
        let acceptedDomains = [
            "douyin.com",
            ".douyin.com",
            "www.douyin.com",
            ".www.douyin.com",
            "iesdouyin.com",
            ".iesdouyin.com",
            "amemv.com",
            ".amemv.com",
            "snssdk.com",
            ".snssdk.com",
            "bytedance.com",
            ".bytedance.com",
            "byteimg.com",
            ".byteimg.com",
            "douyinvod.com",
            ".douyinvod.com",
            "ibytedtos.com",
            ".ibytedtos.com",
            "byteoversea.com",
            ".byteoversea.com",
            "toutiao.com",
            ".toutiao.com"
        ]
        return acceptedDomains.contains { accepted in
            domain == accepted || domain.hasSuffix(accepted)
        }
    }

    private static func normalizedCookieLine(_ rawLine: String) -> String? {
        let line = rawLine.trimmingCharacters(in: .newlines)
        guard !line.isEmpty else { return nil }
        if line.hasPrefix("#HttpOnly_") {
            return String(line.dropFirst("#HttpOnly_".count))
        }
        guard !line.hasPrefix("#") else { return nil }
        return line
    }

    private static func finalizeImportedCookies(tempURL: URL, outputURL: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: outputURL.path) {
            try fileManager.removeItem(at: outputURL)
        }
        try fileManager.moveItem(at: tempURL, to: outputURL)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: outputURL.path)
    }

    private static func diagnosticSummary(stdout: String, stderr: String) -> String {
        let lines = (stdout + "\n" + stderr)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .suffix(4)
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: " ")
    }
}

private struct ImportedCookieFile: Sendable {
    var workingDirectory: URL
    var filteredCookiesURL: URL
    var terminationStatus: Int32
    var diagnosticSummary: String
    var audit: CookieImportAudit

    func cleanup() {
        try? FileManager.default.removeItem(at: workingDirectory)
    }
}

private struct CookieImportAudit: Sendable {
    var rawCookieLineCount: Int
    var acceptedCookieLineCount: Int
    var acceptedDomainSummary: String

    init(rawCookies: String, filteredCookies: String) {
        rawCookieLineCount = Self.cookieLines(in: rawCookies).count
        let acceptedLines = Self.cookieLines(in: filteredCookies)
        acceptedCookieLineCount = acceptedLines.count
        let counts = Dictionary(grouping: acceptedLines, by: { $0.components(separatedBy: "\t").first?.lowercased() ?? "unknown" })
            .mapValues(\.count)
        acceptedDomainSummary = counts
            .keys
            .sorted()
            .map { "\($0):\(counts[$0] ?? 0)" }
            .joined(separator: ",")
    }

    private static func cookieLines(in text: String) -> [String] {
        text.components(separatedBy: .newlines).compactMap { rawLine in
            var line = rawLine.trimmingCharacters(in: .newlines)
            if line.hasPrefix("#HttpOnly_") {
                line = String(line.dropFirst("#HttpOnly_".count))
            } else if line.hasPrefix("#") || line.isEmpty {
                return nil
            }
            return line.components(separatedBy: "\t").count >= 7 ? line : nil
        }
    }
}

private extension BrowserCookieImportError {
    var logCategory: String {
        switch self {
        case .ytdlpUnavailable:
            return "ytdlp-unavailable"
        case .processLaunchFailed:
            return "process-launch-failed"
        case .noCookieFile:
            return "no-cookie-file"
        case .invalidCookieFile:
            return "invalid-cookie-file"
        }
    }
}
