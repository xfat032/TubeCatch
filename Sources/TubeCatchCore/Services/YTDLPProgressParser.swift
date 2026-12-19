import Foundation

public struct DownloadProgressUpdate: Equatable, Sendable {
    public var progress: Double?
    public var status: String?
    public var downloadedBytes: Int64?
    public var totalBytes: Int64?
    public var speedBytesPerSecond: Double?
    public var etaSeconds: Int?
    public var filename: String?

    public init(
        progress: Double?,
        status: String?,
        downloadedBytes: Int64?,
        totalBytes: Int64?,
        speedBytesPerSecond: Double?,
        etaSeconds: Int?,
        filename: String?
    ) {
        self.progress = progress
        self.status = status
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.speedBytesPerSecond = speedBytesPerSecond
        self.etaSeconds = etaSeconds
        self.filename = filename
    }

    public var speedText: String? {
        guard let speedBytesPerSecond else { return nil }
        return Self.formattedBytes(Int64(speedBytesPerSecond)) + "/s"
    }

    public var etaText: String? {
        guard let etaSeconds else { return nil }
        let minutes = etaSeconds / 60
        let seconds = etaSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    public var sizeText: String? {
        guard let downloadedBytes else { return nil }
        if let totalBytes {
            return "\(Self.formattedBytes(downloadedBytes)) / \(Self.formattedBytes(totalBytes))"
        }
        return Self.formattedBytes(downloadedBytes)
    }

    public func withProgress(_ progress: Double?) -> DownloadProgressUpdate {
        var copy = self
        copy.progress = progress
        return copy
    }

    public static func formattedBytes(_ bytes: Int64) -> String {
        let value = Double(max(bytes, 0))
        let units = ["B", "KB", "MB", "GB", "TB"]
        var currentValue = value
        var unitIndex = 0
        while currentValue >= 1024, unitIndex < units.count - 1 {
            currentValue /= 1024
            unitIndex += 1
        }
        if unitIndex == 0 {
            return "\(Int(currentValue)) \(units[unitIndex])"
        }
        return String(format: "%.1f %@", currentValue, units[unitIndex])
    }
}

public enum YTDLPProgressParser {
    public static func parseLine(_ line: String) -> DownloadProgressUpdate? {
        let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedLine.hasPrefix("{"), trimmedLine.hasSuffix("}"),
              let data = trimmedLine.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let type = stringValue(object["type"])
        guard type == nil || type == "download" else { return nil }

        let downloadedBytes = int64Value(object["downloaded"])
        let totalBytes = int64Value(object["total"]) ?? int64Value(object["total_estimate"])

        return DownloadProgressUpdate(
            progress: progressValue(object["percent"]),
            status: stringValue(object["status"]),
            downloadedBytes: downloadedBytes,
            totalBytes: totalBytes,
            speedBytesPerSecond: doubleValue(object["speed"]),
            etaSeconds: intValue(object["eta"]),
            filename: stringValue(object["filename"])
        )
    }

    private static func stringValue(_ rawValue: Any?) -> String? {
        guard let rawValue else { return nil }
        let value: String
        if let rawValue = rawValue as? String {
            value = rawValue
        } else {
            value = String(describing: rawValue)
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.uppercased() != "NA" else { return nil }
        return trimmed
    }

    private static func progressValue(_ rawValue: Any?) -> Double? {
        guard let string = stringValue(rawValue)?
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines),
              let value = Double(string) else {
            return nil
        }
        return min(max(value / 100, 0), 1)
    }

    private static func int64Value(_ rawValue: Any?) -> Int64? {
        guard let string = stringValue(rawValue) else { return nil }
        if let value = Int64(string) {
            return value
        }
        guard let doubleValue = Double(string) else { return nil }
        return Int64(doubleValue)
    }

    private static func intValue(_ rawValue: Any?) -> Int? {
        guard let int64 = int64Value(rawValue) else { return nil }
        return Int(int64)
    }

    private static func doubleValue(_ rawValue: Any?) -> Double? {
        guard let string = stringValue(rawValue) else { return nil }
        return Double(string)
    }
}
