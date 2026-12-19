import Foundation
import Testing
@testable import TubeCatchCore

@Suite("ToolDetector")
struct ToolDetectorTests {
    @Test("开发目录中的内置引擎优先于旧虚拟环境")
    func prefersProjectBundledYTDLPOverVirtualEnvironment() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["Resources/Binaries/yt-dlp", ".venv/bin/yt-dlp"] {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "#!/bin/sh\necho test\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let status = await ToolDetector(mainResourceURL: nil, projectRootURL: root, systemFFmpegPaths: []).detect()
        #expect(status.ytdlp.path == root.appendingPathComponent("Resources/Binaries/yt-dlp").path)
        #expect(status.ytdlp.source == .bundled)
    }

    @Test("优先检测内置 yt-dlp")
    func prefersBundledYTDLP() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let resources = folder.appendingPathComponent("AppResources", isDirectory: true)
        let binaries = resources.appendingPathComponent("Binaries", isDirectory: true)
        try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
        let ytdlp = binaries.appendingPathComponent("yt-dlp")
        try "#!/bin/sh\nif [ \"$1\" = \"--version\" ]; then echo 2026.test; fi\nexit 0\n".write(to: ytdlp, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ytdlp.path)

        let detector = ToolDetector(
            mainResourceURL: resources,
            projectRootURL: folder.appendingPathComponent("Project", isDirectory: true),
            systemFFmpegPaths: []
        )

        let status = await detector.detect()

        #expect(status.ytdlp.path == ytdlp.path)
        #expect(status.ytdlp.source == .bundled)
        #expect(status.ytdlp.version == "2026.test")
        #expect(status.ytdlp.displayStatus == "内置版本已可用")
    }

    @Test("优先检测并修复内置 FFmpeg 执行权限")
    func prefersBundledFFmpegAndChmodsWhenNeeded() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let resources = folder.appendingPathComponent("AppResources", isDirectory: true)
        let binaries = resources.appendingPathComponent("Binaries", isDirectory: true)
        try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
        let ffmpeg = binaries.appendingPathComponent("ffmpeg")
        try "#!/bin/sh\nif [ \"$1\" = \"-version\" ]; then echo 'ffmpeg version test'; fi\nexit 0\n".write(to: ffmpeg, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: ffmpeg.path)

        let detector = ToolDetector(
            mainResourceURL: resources,
            projectRootURL: folder.appendingPathComponent("Project", isDirectory: true),
            systemFFmpegPaths: []
        )

        let status = await detector.detect()

        #expect(status.ffmpeg.path == ffmpeg.path)
        #expect(status.ffmpeg.source == .bundled)
        #expect(status.ffmpeg.version == "ffmpeg version test")
        #expect(status.ffmpeg.displayStatus == "内置版本已可用")
        #expect(FileManager.default.isExecutableFile(atPath: ffmpeg.path))
    }

    @Test("内置 FFmpeg 不存在时 fallback 到系统路径")
    func fallsBackToSystemFFmpegPath() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bin = folder.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let ffmpeg = bin.appendingPathComponent("ffmpeg")
        try "#!/bin/sh\nexit 0\n".write(to: ffmpeg, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ffmpeg.path)

        let detector = ToolDetector(
            mainResourceURL: nil,
            projectRootURL: folder.appendingPathComponent("Project", isDirectory: true),
            systemFFmpegPaths: [ffmpeg.path]
        )

        let status = await detector.detect()

        #expect(status.ffmpeg.path == ffmpeg.path)
        #expect(status.ffmpeg.source == .system)
        #expect(status.ffmpeg.displayStatus == "系统版本已可用")
    }
}
