import Foundation

public struct ToolDetector: Sendable {
    private let mainResourceURL: URL?
    private let projectRootURL: URL
    private let systemFFmpegPaths: [String]

    public init(
        mainResourceURL: URL? = Bundle.main.resourceURL,
        projectRootURL: URL = ToolDetector.projectRootURL(),
        systemFFmpegPaths: [String] = [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg"
        ]
    ) {
        self.mainResourceURL = mainResourceURL
        self.projectRootURL = projectRootURL
        self.systemFFmpegPaths = systemFFmpegPaths
    }

    public func detect() async -> ToolStatus {
        async let ytdlp = findYTDLP()
        async let ffmpeg = findFFmpeg()

        return await ToolStatus(
            ytdlp: ytdlp,
            ffmpeg: ffmpeg
        )
    }

    private func findYTDLP() async -> ToolAvailability {
        let candidates = ytdlpCandidatePaths()
        for (path, source) in candidates {
            let url = URL(fileURLWithPath: path)
            let executable = source == .bundled
                ? FileManager.default.fileExists(atPath: path) && ensureExecutable(at: url)
                : FileManager.default.isExecutableFile(atPath: path)
            if executable {
                return await availability(name: "yt-dlp", path: path, source: source, versionArguments: ["--version"])
            }
        }

        let path = await lookupExecutableInPath(named: "yt-dlp")
        guard let path else {
            return ToolAvailability(name: "yt-dlp", path: nil)
        }
        return await availability(name: "yt-dlp", path: path, source: .system, versionArguments: ["--version"])
    }

    private func findFFmpeg() async -> ToolAvailability {
        if let bundledPath = findBundledFFmpeg() {
            return await availability(name: "ffmpeg", path: bundledPath, source: .bundled, versionArguments: ["-version"])
        }

        for path in systemFFmpegPaths where FileManager.default.isExecutableFile(atPath: path) {
            return await availability(name: "ffmpeg", path: path, source: .system, versionArguments: ["-version"])
        }

        let path = await lookupExecutableInPath(named: "ffmpeg")
        guard let path else {
            return ToolAvailability(name: "ffmpeg", path: nil)
        }
        return await availability(name: "ffmpeg", path: path, source: .system, versionArguments: ["-version"])
    }

    private func availability(
        name: String,
        path: String,
        source: ToolAvailabilitySource,
        versionArguments: [String]
    ) async -> ToolAvailability {
        let version = await versionString(executablePath: path, arguments: versionArguments)
        return ToolAvailability(name: name, path: path, source: source, version: version)
    }

    private func findBundledFFmpeg() -> String? {
        let optionalCandidates: [URL?] = [
            mainResourceURL?.appendingPathComponent("Binaries/ffmpeg"),
            projectRootURL.appendingPathComponent("Resources/Binaries/ffmpeg")
        ]
        let candidates = optionalCandidates.compactMap { $0?.standardizedFileURL }

        var seen = Set<String>()
        for url in candidates where seen.insert(url.path).inserted {
            guard FileManager.default.fileExists(atPath: url.path),
                  ensureExecutable(at: url) else {
                continue
            }
            return url.path
        }

        return nil
    }

    private func ensureExecutable(at url: URL) -> Bool {
        if FileManager.default.isExecutableFile(atPath: url.path) {
            return true
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/chmod")
        process.arguments = ["+x", url.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return false
        }

        return process.terminationStatus == 0 && FileManager.default.isExecutableFile(atPath: url.path)
    }

    private func lookupExecutableInPath(named name: String) async -> String? {
        await Task.detached {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["which", name]
            process.standardOutput = pipe
            process.standardError = Pipe()

            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { return nil }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return output?.isEmpty == false ? output : nil
            } catch {
                return nil
            }
        }.value
    }

    private func versionString(executablePath: String, arguments: [String]) async -> String? {
        await Task.detached {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.standardOutput = pipe
            process.standardError = pipe

            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { return nil }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                return String(data: data, encoding: .utf8)?
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty }
            } catch {
                return nil
            }
        }.value
    }

    private func ytdlpCandidatePaths() -> [(String, ToolAvailabilitySource)] {
        let optionalCandidates: [(String?, ToolAvailabilitySource)] = [
            (mainResourceURL?.appendingPathComponent("Binaries/yt-dlp").path, .bundled),
            (projectRootURL.appendingPathComponent("Resources/Binaries/yt-dlp").path, .bundled),
            (projectRootURL.appendingPathComponent(".venv/bin/yt-dlp").path, .system),
            ("/opt/homebrew/bin/yt-dlp", .system),
            ("/usr/local/bin/yt-dlp", .system),
            ("/usr/bin/yt-dlp", .system)
        ]
        return optionalCandidates.compactMap { path, source in
            guard let path else { return nil }
            return (path, source)
        }
    }

    public static func projectRootURL() -> URL {
        let bundleURL = Bundle.main.bundleURL
        if bundleURL.pathExtension == "app" {
            return bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }
}
