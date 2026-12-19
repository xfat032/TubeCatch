import Foundation
import Testing
@testable import TubeCatchCore

/// A loopback fixture exercises real URLSession delegates without Chrome or public video URLs.
struct DouyinMediaTransferTests {
    @Test("URLSession 持续上报真实进度并完成传输", arguments: ["known", "unknown"])
    func streamsProgress(_ mode: String) async throws {
        let fixture = try LocalTransferFixture()
        defer { fixture.close() }
        let recorder = TransferRecorder()
        let request = URLRequest(url: fixture.url(mode), timeoutInterval: 5)
        let (file, _) = try await DouyinMediaTransfer.download(request, temporaryDirectory: fixture.directory, onProgress: { await recorder.append($0) })
        defer { try? FileManager.default.removeItem(at: file) }
        let updates = await recorder.updates
        #expect(updates.count >= 2)
        #expect(updates.contains { ($0.downloadedBytes ?? 0) > 0 && ($0.downloadedBytes ?? 0) < 524_288 })
        #expect(updates.last?.downloadedBytes == 524_288)
        #expect(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == 524_288)
        #expect(updates.contains { ($0.speedBytesPerSecond ?? 0) > 0 })
        if mode == "known" {
            #expect(updates.last?.progress == 1)
            #expect(updates.last?.totalBytes == 524_288)
        } else {
            #expect(updates.allSatisfy { $0.progress == nil && $0.totalBytes == nil && $0.etaSeconds == nil })
        }
    }

    @Test("取消中止真实 URLSession 连接，临时文件无残留")
    func cancelsTransfer() async throws {
        let fixture = try LocalTransferFixture()
        defer { fixture.close() }
        let recorder = TransferRecorder()
        let request = URLRequest(url: fixture.url("slow"), timeoutInterval: 5)
        let temporaryDirectory = fixture.directory
        let worker = Task { try await DouyinMediaTransfer.download(request, temporaryDirectory: temporaryDirectory, onProgress: { await recorder.append($0) }) }
        for _ in 0..<100 {
            if await !recorder.updates.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        worker.cancel()
        await #expect(throws: CancellationError.self) { try await worker.value }
        for _ in 0..<100 {
            if FileManager.default.fileExists(atPath: fixture.marker.path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: fixture.marker.path))
        #expect(await recorder.updates.allSatisfy { $0.progress != 1 })
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path).isEmpty)
    }

    @Test("连接截断不能返回完成文件")
    func truncatedTransfer() async throws {
        let fixture = try LocalTransferFixture()
        defer { fixture.close() }
        let recorder = TransferRecorder()
        await #expect(throws: (any Error).self) {
            try await DouyinMediaTransfer.download(URLRequest(url: fixture.url("truncated")), temporaryDirectory: fixture.directory, onProgress: { await recorder.append($0) })
        }
        #expect(await recorder.updates.allSatisfy { $0.progress != 1 })
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path).isEmpty)
    }

    @Test("HTTP 重定向不可跳转到白名单外域名")
    func refusesRedirect() async throws {
        let fixture = try LocalTransferFixture()
        defer { fixture.close() }
        let (file, response) = try await DouyinMediaTransfer.download(URLRequest(url: fixture.url("redirect")))
        defer { try? FileManager.default.removeItem(at: file) }
        #expect((response as? HTTPURLResponse)?.statusCode == 302)
        #expect(response.url?.host == "127.0.0.1")
    }
}

private actor TransferRecorder {
    var updates: [DownloadProgressUpdate] = []
    func append(_ update: DownloadProgressUpdate) { updates.append(update) }
}

private final class LocalTransferFixture {
    private let process: Process
    private let exitSignal = DispatchSemaphore(value: 0)
    private let port: Int
    let marker: URL
    let directory: URL
    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatch-transfer-test-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        marker = FileManager.default.temporaryDirectory.appendingPathComponent("TubeCatch-test-disconnected-\(UUID())")
        process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-u", "-c", Self.server, marker.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let exitSignal = self.exitSignal
        process.terminationHandler = { _ in exitSignal.signal() }
        try process.run()
        var data = Data()
        while let byte = try pipe.fileHandleForReading.read(upToCount: 1), !byte.isEmpty, byte != Data([10]) { data.append(byte) }
        guard let text = String(data: data, encoding: .utf8), let port = Int(text) else {
            process.terminate()
            throw URLError(.cannotConnectToHost)
        }
        self.port = port
    }
    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)/\(path)")! }
    func close() {
        if process.isRunning { process.terminate() }
        // Foundation's waitUntilExit can wait indefinitely after a fast SIGTERM in the async test runner.
        _ = exitSignal.wait(timeout: .now() + 2)
        try? FileManager.default.removeItem(at: marker)
        try? FileManager.default.removeItem(at: directory)
    }
    private static let server = #"""
import http.server, sys, time
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        if self.path == '/redirect':
            self.send_response(302)
            self.send_header('Location', 'https://example.com/private')
            self.end_headers()
            return
        self.send_response(200)
        self.send_header('Content-Type', 'video/mp4')
        count = 256 if self.path == '/slow' else 32
        if self.path != '/unknown': self.send_header('Content-Length', str(count*16384))
        self.end_headers()
        try:
            for i in range(2 if self.path == '/truncated' else count):
                self.wfile.write(b'x'*16384)
                self.wfile.flush()
                time.sleep(0.03)
        except (BrokenPipeError, ConnectionResetError):
            open(sys.argv[1], 'w').write('disconnected')
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
"""#
}
