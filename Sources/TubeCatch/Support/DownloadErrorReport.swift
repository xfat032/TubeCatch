import Foundation
import SwiftUI
import TubeCatchCore
import UniformTypeIdentifiers

/// Exports diagnostics for failed download records without copying their full execution logs.
enum DownloadErrorReport {
    static func includes(_ task: DownloadTaskItem) -> Bool {
        task.status == .failed || task.status == .completedWithWarning || task.subtitleStatus.isFailure
    }

    static func text(for tasks: [DownloadTaskItem], version: String, date: Date = .now) -> String {
        let timestamp = ISO8601DateFormatter()
        var sections = [
            "TubeCatch \(version) 错误日志\n导出时间：\(timestamp.string(from: date))\n记录数：\(tasks.count)"
        ]
        for task in tasks {
            var lines = [
                "标题：\(sanitize(task.title))",
                "平台：\(task.platform.title)",
                "任务 ID：\(task.id.uuidString)",
                "任务状态：\(task.status.title)",
                "状态更新时间：\(timestamp.string(from: task.statusStartedAt))",
                "重试：手动 \(task.retryCount) 次，自动 \(task.automaticRetryCount) 次"
            ]
            if let videoID = task.videoID,
               videoID.range(of: #"^[A-Za-z0-9_-]{1,64}$"#, options: .regularExpression) != nil {
                lines.append("作品 ID：\(videoID)")
            }
            if let error = task.errorMessage {
                lines.append("下载提示：\(sanitize(error))")
            }
            if task.subtitleStatus.isFailure, let reason = task.subtitleFailureReason {
                lines.append("字幕提示：\(sanitize(reason))")
            }
            let evidence = diagnosticLines(from: task.commandLog)
            lines += ["", "诊断明细"] + (evidence.isEmpty ? ["这条记录没有保留可导出的技术明细。"] : evidence)
            sections.append(lines.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n--------------------\n\n") + "\n"
    }

    private static func diagnosticLines(from log: String) -> [String] {
        // Keep errors and selected diagnostic lines. Raw commands, headers and verbose output stay local.
        let prefixes = ["ERROR:", "WARNING:", "[FailureRootCause] ", "[Process] exitCode=",
                        "[Douyin] ", "[Subtitle] classification="]
        let diagnostics = log.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in prefixes.contains(where: { line.hasPrefix($0) }) }
        return diagnostics.suffix(80).map { sanitize($0) }
    }

    private static func sanitize(_ text: String) -> String {
        // Strip terminal controls before testing for secrets in old task records.
        var value = text.replacingOccurrences(of: #"\x1B\[[0-?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
        value = value.components(separatedBy: .controlCharacters).joined(separator: " ")
        for (pattern, replacement) in redactions {
            value = pattern.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value),
                                                     withTemplate: replacement)
        }
        return String(value.prefix(2_000))
    }

    private static let redactions: [(NSRegularExpression, String)] = [
        (#"(?i)(?:[a-z][a-z0-9+.-]*:)?//[^\s\"'<>]+"#, "<链接已隐藏>"),
        (#"(?i)\b(?:cookie|set-cookie|authorization|proxy-authorization|password|api[_ -]?key|(?:access|refresh|id|session|csrf|po)[_ -]?token|token|signature)[\"']?\s*[:=].*$"#, "<认证信息已隐藏>"),
        (#"(?i)(?:--(?:cookies(?:-from-browser)?|add-headers|username|password|proxy|extractor-args)(?:\s|=)|\b(?:bearer|basic)\s+(?=[A-Za-z0-9._~+/=-]{8,})).*$"#, "<认证参数已隐藏>"),
        (#"(?<![\w.])(?:~?/|[A-Za-z]:\\)[^\s\"'<>][^\"'<>]*"#, "<路径已隐藏>")
    ].map { pattern, replacement in (try! NSRegularExpression(pattern: pattern), replacement) }
}

struct DownloadErrorLogDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    let text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents,
              let text = String(data: bytes, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.text = text
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
