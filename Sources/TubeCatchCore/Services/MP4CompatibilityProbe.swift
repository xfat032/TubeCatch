import Foundation

struct MP4CompatibilityReport: Equatable, Sendable {
    static let userWarningMessage = "文件已下载，但编码可能不兼容 macOS 自带播放器。建议使用兼容模式重新下载。"

    var finalFileExists: Bool
    var fileSize: Int64
    var probeTool: String
    var containerFormat: String?
    var videoCodec: String?
    var audioCodec: String?
    var duration: Double?
    var isLikelyAppleCompatible: Bool?
    var warningReasons: [String]
    var probeError: String?

    var userWarning: String? {
        isLikelyAppleCompatible == false ? Self.userWarningMessage : nil
    }

    var logLines: [String] {
        var lines = [
            "[Compatibility] finalFileExists=\(finalFileExists)",
            "[Compatibility] fileSize=\(fileSize)",
            "[Compatibility] probeTool=\(probeTool)",
            "[Compatibility] containerFormat=\(containerFormat ?? "unknown")",
            "[Compatibility] videoCodec=\(videoCodec ?? "unknown")",
            "[Compatibility] audioCodec=\(audioCodec ?? "unknown")",
            "[Compatibility] duration=\(duration.map { String(format: "%.2f", $0) } ?? "unknown")",
            "[Compatibility] appleCompatible=\(isLikelyAppleCompatible.map { String($0) } ?? "unknown")"
        ]
        if !warningReasons.isEmpty {
            lines.append("[Compatibility] warning=\(warningReasons.joined(separator: ","))")
        }
        if let probeError, !probeError.isEmpty {
            lines.append("[Compatibility] probeError=\"\(probeError)\"")
        }
        return lines
    }
}

struct MP4CompatibilityProbe {
    private let fileManager: FileManager

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    func inspect(file url: URL, ffmpegPath: String?) -> MP4CompatibilityReport {
        let fileState = finalFileState(url)
        guard fileState.exists, fileState.size > 0 else {
            return MP4CompatibilityReport(
                finalFileExists: fileState.exists,
                fileSize: fileState.size,
                probeTool: "not-run",
                containerFormat: nil,
                videoCodec: nil,
                audioCodec: nil,
                duration: nil,
                isLikelyAppleCompatible: false,
                warningReasons: ["final-file-missing-or-empty"],
                probeError: nil
            )
        }

        if let ffprobePath = siblingFFProbePath(for: ffmpegPath) {
            let output = runProcess(
                executablePath: ffprobePath,
                arguments: ["-v", "error", "-print_format", "json", "-show_format", "-show_streams", url.path]
            )
            if let metadata = Self.parseFFProbeJSON(output.text) {
                return report(
                    fileState: fileState,
                    probeTool: "ffprobe",
                    metadata: metadata,
                    probeError: output.terminationStatus == 0 ? nil : trimmedProbeError(output.text)
                )
            }
            if let failureReport = knownFailureReport(
                fileState: fileState,
                probeTool: "ffprobe",
                output: output.text
            ) {
                return failureReport
            }
        }

        if let ffmpegPath = usableFFmpegPath(ffmpegPath) {
            let output = runProcess(
                executablePath: ffmpegPath,
                arguments: ["-hide_banner", "-i", url.path]
            )
            if let metadata = Self.parseFFmpegMetadata(output.text) {
                return report(
                    fileState: fileState,
                    probeTool: "ffmpeg",
                    metadata: metadata,
                    probeError: nil
                )
            }
            if let failureReport = knownFailureReport(
                fileState: fileState,
                probeTool: "ffmpeg",
                output: output.text
            ) {
                return failureReport
            }
            return MP4CompatibilityReport(
                finalFileExists: fileState.exists,
                fileSize: fileState.size,
                probeTool: "ffmpeg",
                containerFormat: nil,
                videoCodec: nil,
                audioCodec: nil,
                duration: nil,
                isLikelyAppleCompatible: nil,
                warningReasons: [],
                probeError: trimmedProbeError(output.text)
            )
        }

        return MP4CompatibilityReport(
            finalFileExists: fileState.exists,
            fileSize: fileState.size,
            probeTool: "unavailable",
            containerFormat: nil,
            videoCodec: nil,
            audioCodec: nil,
            duration: nil,
            isLikelyAppleCompatible: nil,
            warningReasons: [],
            probeError: "ffprobe/ffmpeg not available"
        )
    }

    private func finalFileState(_ url: URL) -> (exists: Bool, size: Int64) {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else {
            return (false, 0)
        }
        return (true, size.int64Value)
    }

    private func siblingFFProbePath(for ffmpegPath: String?) -> String? {
        guard let ffmpegPath else { return nil }
        let folder = URL(fileURLWithPath: ffmpegPath).deletingLastPathComponent()
        let candidate = folder.appendingPathComponent("ffprobe").path
        return fileManager.isExecutableFile(atPath: candidate) ? candidate : nil
    }

    private func usableFFmpegPath(_ ffmpegPath: String?) -> String? {
        guard let ffmpegPath else { return nil }
        let url = URL(fileURLWithPath: ffmpegPath)
        guard url.lastPathComponent == "ffmpeg",
              fileManager.isExecutableFile(atPath: ffmpegPath) else {
            return nil
        }
        return ffmpegPath
    }

    private func runProcess(executablePath: String, arguments: [String]) -> (text: String, terminationStatus: Int32) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""
            return (text, process.terminationStatus)
        } catch {
            return (error.localizedDescription, -1)
        }
    }

    private func report(
        fileState: (exists: Bool, size: Int64),
        probeTool: String,
        metadata: MP4CompatibilityMetadata,
        probeError: String?
    ) -> MP4CompatibilityReport {
        let warnings = Self.warningReasons(for: metadata)
        return MP4CompatibilityReport(
            finalFileExists: fileState.exists,
            fileSize: fileState.size,
            probeTool: probeTool,
            containerFormat: metadata.containerFormat,
            videoCodec: metadata.videoCodec,
            audioCodec: metadata.audioCodec,
            duration: metadata.duration,
            isLikelyAppleCompatible: warnings.isEmpty,
            warningReasons: warnings,
            probeError: probeError
        )
    }

    private func knownFailureReport(
        fileState: (exists: Bool, size: Int64),
        probeTool: String,
        output: String
    ) -> MP4CompatibilityReport? {
        let lowercased = output.lowercased()
        let knownFailurePatterns = [
            "moov atom not found",
            "invalid data found",
            "error opening input",
            "could not find codec parameters"
        ]
        guard knownFailurePatterns.contains(where: { lowercased.contains($0) }) else { return nil }
        return MP4CompatibilityReport(
            finalFileExists: fileState.exists,
            fileSize: fileState.size,
            probeTool: probeTool,
            containerFormat: nil,
            videoCodec: nil,
            audioCodec: nil,
            duration: nil,
            isLikelyAppleCompatible: false,
            warningReasons: ["moov-or-read-error"],
            probeError: trimmedProbeError(output)
        )
    }

    private func trimmedProbeError(_ output: String) -> String? {
        let lines = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .suffix(6)
        guard !lines.isEmpty else { return nil }
        return lines.joined(separator: " | ")
    }

    static func parseFFProbeJSON(_ text: String) -> MP4CompatibilityMetadata? {
        guard let data = text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(FFProbeOutput.self, from: data) else {
            return nil
        }
        let streams = decoded.streams ?? []
        let video = streams.first { $0.codecType == "video" }
        let audio = streams.first { $0.codecType == "audio" }
        return MP4CompatibilityMetadata(
            containerFormat: decoded.format?.formatName,
            videoCodec: video?.codecName ?? video?.codecTagString,
            audioCodec: audio?.codecName ?? audio?.codecTagString,
            duration: Self.doubleValue(decoded.format?.duration)
        )
    }

    static func parseFFmpegMetadata(_ text: String) -> MP4CompatibilityMetadata? {
        var container: String?
        var videoCodec: String?
        var audioCodec: String?
        var duration: Double?

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if container == nil,
               let inputRange = line.range(of: "Input #0,"),
               let fromRange = line.range(of: ", from") {
                container = String(line[inputRange.upperBound..<fromRange.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if duration == nil,
               let range = line.range(of: "Duration:") {
                let rest = line[range.upperBound...]
                let value = rest.split(separator: ",", maxSplits: 1).first.map(String.init) ?? ""
                duration = seconds(fromDurationText: value.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if videoCodec == nil,
               let range = line.range(of: "Video:") {
                videoCodec = codecName(from: String(line[range.upperBound...]))
            }
            if audioCodec == nil,
               let range = line.range(of: "Audio:") {
                audioCodec = codecName(from: String(line[range.upperBound...]))
            }
        }

        guard container != nil || videoCodec != nil || audioCodec != nil || duration != nil else {
            return nil
        }
        return MP4CompatibilityMetadata(
            containerFormat: container,
            videoCodec: videoCodec,
            audioCodec: audioCodec,
            duration: duration
        )
    }

    private static func codecName(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.split(separator: ",", maxSplits: 1).first else { return nil }
        return first
            .split(separator: " ", maxSplits: 1)
            .first
            .map { String($0).lowercased() }
    }

    private static func seconds(fromDurationText text: String) -> Double? {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 3 else { return nil }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }

    private static func doubleValue(_ text: String?) -> Double? {
        guard let text, text != "N/A" else { return nil }
        return Double(text)
    }

    private static func warningReasons(for metadata: MP4CompatibilityMetadata) -> [String] {
        var warnings: [String] = []
        let container = metadata.containerFormat?.lowercased() ?? ""
        let video = metadata.videoCodec?.lowercased()
        let audio = metadata.audioCodec?.lowercased()

        if !container.components(separatedBy: ",").contains(where: { ["mp4", "mov", "m4v"].contains($0) }) {
            warnings.append("container=\(container.isEmpty ? "unknown" : container)")
        }

        if let video {
            if ["av1", "av01", "vp9", "vp09", "webm"].contains(where: { video.contains($0) }) {
                warnings.append("videoCodec=\(video)")
            } else if !["h264", "avc1"].contains(where: { video.contains($0) }) {
                warnings.append("videoCodec=\(video)")
            }
        } else {
            warnings.append("videoCodec=missing")
        }

        if let audio {
            if ["opus", "vorbis", "webm"].contains(where: { audio.contains($0) }) {
                warnings.append("audioCodec=\(audio)")
            } else if !["aac", "mp4a"].contains(where: { audio.contains($0) }) {
                warnings.append("audioCodec=\(audio)")
            }
        } else {
            warnings.append("audioCodec=missing")
        }

        return warnings
    }
}

struct MP4CompatibilityMetadata: Equatable, Sendable {
    var containerFormat: String?
    var videoCodec: String?
    var audioCodec: String?
    var duration: Double?
}

private struct FFProbeOutput: Decodable {
    var streams: [FFProbeStream]?
    var format: FFProbeFormat?
}

private struct FFProbeStream: Decodable {
    var codecName: String?
    var codecType: String?
    var codecTagString: String?

    enum CodingKeys: String, CodingKey {
        case codecName = "codec_name"
        case codecType = "codec_type"
        case codecTagString = "codec_tag_string"
    }
}

private struct FFProbeFormat: Decodable {
    var formatName: String?
    var duration: String?

    enum CodingKeys: String, CodingKey {
        case formatName = "format_name"
        case duration
    }
}
