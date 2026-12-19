import Darwin
import Foundation

/// Connects only to the dedicated Chrome process over inherited file descriptors.
final class ChromeDevToolsPipe {
    private let input: Int32
    private let output: Int32
    private var buffer = Data()
    private var requestID = 0
    private let terminated = DispatchSemaphore(value: 0)
    private var closed = false
    let isHeadless: Bool

    init(chrome: URL, profile: URL, headless: Bool) throws {
        var request = [Int32](repeating: -1, count: 2)
        var response = [Int32](repeating: -1, count: 2)
        guard pipe(&request) == 0 else { throw DouyinChromeError.browserUnavailable }
        guard pipe(&response) == 0 else {
            request.forEach { _ = Darwin.close($0) }
            throw DouyinChromeError.browserUnavailable
        }
        var launched = false
        defer {
            _ = Darwin.close(request[0])
            _ = Darwin.close(response[1])
            if !launched {
                _ = Darwin.close(request[1])
                _ = Darwin.close(response[0])
            }
        }
        // Move child ends out of the way before assigning Chrome's fixed fds 3 and 4.
        let childInput = fcntl(request[0], F_DUPFD_CLOEXEC, 10)
        let childOutput = fcntl(response[1], F_DUPFD_CLOEXEC, 10)
        defer {
            if childInput >= 0 { _ = Darwin.close(childInput) }
            if childOutput >= 0 { _ = Darwin.close(childOutput) }
        }
        guard childInput >= 0, childOutput >= 0 else { throw DouyinChromeError.browserUnavailable }

        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw DouyinChromeError.browserUnavailable }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw DouyinChromeError.browserUnavailable }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawn_file_actions_adddup2(&actions, childInput, 3) == 0,
              posix_spawn_file_actions_adddup2(&actions, childOutput, 4) == 0,
              posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0) == 0,
              posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0 else {
            throw DouyinChromeError.browserUnavailable
        }
        var arguments = [chrome.path, "--remote-debugging-pipe", "--no-first-run", "--no-default-browser-check",
                         "--mute-audio", "--user-data-dir=\(profile.path)"]
        if headless { arguments.append("--headless=new") }
        arguments.append("about:blank")
        var argv = arguments.map { strdup($0) } + [nil]
        var environment = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            environment.forEach { free($0) }
        }
        var pid: pid_t = 0
        guard posix_spawn(&pid, chrome.path, &actions, &attributes, &argv, &environment) == 0 else {
            throw DouyinChromeError.browserUnavailable
        }
        let browserPID = pid
        let terminated = terminated
        DispatchQueue.global(qos: .utility).async {
            while waitpid(browserPID, nil, 0) < 0 && errno == EINTR {}
            terminated.signal()
        }
        input = request[1]
        output = response[0]
        isHeadless = headless
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
        _ = fcntl(input, F_SETFD, FD_CLOEXEC)
        _ = fcntl(output, F_SETFD, FD_CLOEXEC)
        launched = true
    }

    deinit {
        close()
    }

    func closeAndWait() throws {
        close()
        guard terminated.wait(timeout: .now() + 30) == .success else { throw DouyinChromeError.browserUnavailable }
        terminated.signal()
    }

    func pageUserAgent() throws -> String {
        guard let agent = try call("Browser.getVersion")["userAgent"] as? String else {
            throw DouyinChromeError.browserUnavailable
        }
        // Douyin serves a blank bootstrap page for the default headless product token.
        return agent.replacingOccurrences(of: "HeadlessChrome/", with: "Chrome/")
    }

    private func close() {
        guard !closed else { return }
        closed = true
        try? send("Browser.close", params: [:], session: nil)
        _ = Darwin.close(input)
        _ = Darwin.close(output)
    }

    func call(_ method: String, params: [String: Any] = [:], session: String? = nil,
              ignoringCancellation: Bool = false, pollingPage: Bool = false) throws -> [String: Any] {
        guard !closed else { throw DouyinChromeError.browserUnavailable }
        try send(method, params: params, session: session)
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        while ProcessInfo.processInfo.systemUptime < deadline {
            // Cleanup commands must still run after cancellation; other calls poll cancellation promptly.
            if !ignoringCancellation && method != "Target.closeTarget" && method != "Target.detachFromTarget" {
                try Task.checkCancellation()
            }
            if let separator = buffer.firstIndex(of: 0) {
                let frame = buffer[..<separator]
                buffer.removeSubrange(...separator)
                guard let reply = try? JSONSerialization.jsonObject(with: frame) as? [String: Any],
                      reply["id"] as? Int == requestID else { continue }
                if let error = reply["error"] as? [String: Any] {
                    // The previous document can disappear between attaching and reading its DOM.
                    if pollingPage, let message = error["message"] as? String,
                       message.contains("Execution context was destroyed") || message.contains("Cannot find context") { return [:] }
                    throw DouyinChromeError.browserUnavailable
                }
                return reply["result"] as? [String: Any] ?? [:]
            }
            var descriptor = pollfd(fd: output, events: Int16(POLLIN), revents: 0)
            let remaining = max(1, Int32((deadline - ProcessInfo.processInfo.systemUptime) * 1000))
            let ready = poll(&descriptor, 1, min(remaining, 100))
            if ready < 0 && errno == EINTR { continue }
            if ready == 0 { continue }
            guard ready > 0 else { throw DouyinChromeError.browserUnavailable }
            var bytes = [UInt8](repeating: 0, count: 16 * 1024)
            let count = read(output, &bytes, bytes.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0, buffer.count + count < 1024 * 1024 else { throw DouyinChromeError.browserUnavailable }
            buffer.append(contentsOf: bytes.prefix(count))
        }
        // A slow renderer can miss a poll while the browser pipe is still healthy.
        if pollingPage { return [:] }
        throw DouyinChromeError.browserUnavailable
    }

    private func send(_ method: String, params: [String: Any], session: String?) throws {
        requestID += 1
        var request: [String: Any] = ["id": requestID, "method": method, "params": params]
        request["sessionId"] = session
        var frame = try JSONSerialization.data(withJSONObject: request)
        frame.append(0)
        try frame.withUnsafeBytes { bytes in
            guard let address = bytes.baseAddress else { throw DouyinChromeError.browserUnavailable }
            var offset = 0
            while offset < bytes.count {
                let count = write(input, address.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw DouyinChromeError.browserUnavailable }
                offset += count
            }
        }
    }
}
