import Foundation

public final class DownloadProcessRegistry: @unchecked Sendable {
    public static let shared = DownloadProcessRegistry()

    private let lock = NSLock()
    private var processes: [UUID: Process] = [:]
    private var terminationRequestedIDs: Set<UUID> = []

    public init() {}

    public func register(_ process: Process, for taskID: UUID) {
        lock.lock()
        processes[taskID] = process
        lock.unlock()
    }

    public func unregister(taskID: UUID) {
        lock.lock()
        processes.removeValue(forKey: taskID)
        terminationRequestedIDs.remove(taskID)
        lock.unlock()
    }

    public func terminateProcess(for taskID: UUID) {
        let process: Process?
        lock.lock()
        terminationRequestedIDs.insert(taskID)
        process = processes[taskID]
        lock.unlock()

        guard let process, process.isRunning else { return }
        process.terminate()
    }

    public func terminateAll() {
        let snapshot: [(UUID, Process)]
        lock.lock()
        terminationRequestedIDs.formUnion(processes.keys)
        snapshot = Array(processes)
        lock.unlock()

        for (_, process) in snapshot where process.isRunning {
            process.terminate()
        }
    }

    public func wasTerminationRequested(for taskID: UUID) -> Bool {
        lock.lock()
        let value = terminationRequestedIDs.contains(taskID)
        lock.unlock()
        return value
    }
}
