import Foundation

final class AppLogger: @unchecked Sendable {
    static let shared = AppLogger()

    private let queue = DispatchQueue(label: "com.local.TubeCatch.AppLogger")
    private let fileManager = FileManager.default
    private let logURL: URL
    private let douyinAuthLogURL: URL

    init(directory: URL? = nil) {
        let logsDirectory = directory ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("TubeCatch", isDirectory: true)
        logURL = logsDirectory.appendingPathComponent("TubeCatch.log")
        douyinAuthLogURL = logsDirectory.appendingPathComponent("DouyinAuth.log")
        try? fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: douyinAuthLogURL.path) {
            fileManager.createFile(atPath: douyinAuthLogURL.path, contents: nil)
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: douyinAuthLogURL.path)
        }
    }

    func info(_ message: String) {
        let line = "\(Self.timestamp()) \(message)\n"
        print(line, terminator: "")
        write(line, to: logURL)
    }

    // This file contains only authentication stages and aggregate counts, never Cookie values.
    func douyinAuth(_ message: String) {
        let line = "\(Self.timestamp()) \(message)\n"
        write(line, to: douyinAuthLogURL)
    }

    private func write(_ line: String, to url: URL) {
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if !self.fileManager.fileExists(atPath: url.path) {
                self.fileManager.createFile(atPath: url.path, contents: nil)
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }

    private static func timestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}
