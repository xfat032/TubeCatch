import Foundation
import TubeCatchCore

/// Serializes snapshot writes off the UI thread; flush drains all accepted writes before exit.
final class DownloadTaskHistoryStore: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.TubeCatch.history", qos: .utility)
    private let historyURL: URL
    private let deletedIDsURL: URL

    init(fileManager: FileManager = .default, directory: URL? = nil) {
        let supportDirectory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let tubeCatchDirectory = directory ?? supportDirectory
            .appendingPathComponent("TubeCatch", isDirectory: true)
        self.historyURL = tubeCatchDirectory
            .appendingPathComponent("download_tasks.json")
        self.deletedIDsURL = tubeCatchDirectory
            .appendingPathComponent("download_deleted_ids.json")
    }

    func load() -> [DownloadTaskItem] {
        queue.sync { loadSnapshot() }
    }

    private func loadSnapshot() -> [DownloadTaskItem] {
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode([DownloadTaskItem].self, from: data)
        } catch {
            AppLogger.shared.info("[Download] history-load-error path=\"\(historyURL.path)\" error=\"\(error.localizedDescription)\"")
            return []
        }
    }

    func save(_ tasks: [DownloadTaskItem]) {
        queue.async { self.writeSnapshot(tasks) }
    }

    func flush() async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }

    private func writeSnapshot(_ tasks: [DownloadTaskItem]) {
        do {
            try FileManager.default.createDirectory(
                at: historyURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(tasks)
            try data.write(to: historyURL, options: .atomic)
        } catch {
            AppLogger.shared.info("[Download] history-save-error path=\"\(historyURL.path)\" error=\"\(error.localizedDescription)\"")
        }
    }

    func loadDeletedRecordIDs() -> Set<UUID> {
        queue.sync { readDeletedRecordIDs() }
    }

    private func readDeletedRecordIDs() -> Set<UUID> {
        guard let data = try? Data(contentsOf: deletedIDsURL) else { return [] }
        do {
            let ids = try JSONDecoder().decode([UUID].self, from: data)
            return Set(ids)
        } catch {
            AppLogger.shared.info("[Download] deleted-history-load-error path=\"\(deletedIDsURL.path)\" error=\"\(error.localizedDescription)\"")
            return []
        }
    }

    func markDeletedRecordIDs(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        queue.async { self.writeDeletedRecordIDs(self.readDeletedRecordIDs().union(ids)) }
    }

    func saveDeletedRecordIDs(_ ids: Set<UUID>) {
        queue.async { self.writeDeletedRecordIDs(ids) }
    }

    private func writeDeletedRecordIDs(_ ids: Set<UUID>) {
        do {
            try FileManager.default.createDirectory(
                at: deletedIDsURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(ids.sorted { $0.uuidString < $1.uuidString })
            try data.write(to: deletedIDsURL, options: .atomic)
        } catch {
            AppLogger.shared.info("[Download] deleted-history-save-error path=\"\(deletedIDsURL.path)\" error=\"\(error.localizedDescription)\"")
        }
    }
}
