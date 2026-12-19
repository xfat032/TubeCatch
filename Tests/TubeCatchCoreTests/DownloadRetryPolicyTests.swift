import Foundation
import Testing
@testable import TubeCatchCore

struct DownloadRetryPolicyTests {
    @Test("Chrome 平台与浏览器错误均不自动重试", arguments: [DouyinChromeError.loginRequired, .noVideo, .invalidPage, .invalidMP4, .chromeMissing, .browserUnavailable, .browserBusy, .searchUnavailable, .searchVerificationRequired])
    func nonRetryable(_ error: DouyinChromeError) {
        #expect(!DownloadRetryPolicy.shouldRetry(error, attempt: 0, limit: 1))
    }

    @Test("只重试明确临时网络故障，取消及未知错误不重试")
    func limitedTransientRetry() {
        for code in [URLError.Code.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed] {
            #expect(DownloadRetryPolicy.shouldRetry(URLError(code), attempt: 0, limit: 1))
            #expect(!DownloadRetryPolicy.shouldRetry(URLError(code), attempt: 1, limit: 1))
        }
        for error in [CancellationError() as any Error, URLError(.cancelled), URLError(.badURL), CocoaError(.fileWriteNoPermission)] {
            #expect(!DownloadRetryPolicy.shouldRetry(error, attempt: 0, limit: 1))
        }
    }

    @Test("Chrome 文案无虚假续传，yt-dlp 续传参数和文案保留")
    func retryMessages() {
        for automatic in [true, false] {
            #expect(!DownloadRetryPolicy.retryMessage(chrome: true, automatic: automatic).contains(".part"))
            #expect(DownloadRetryPolicy.retryMessage(chrome: false, automatic: automatic).contains(".part"))
        }
        let network = DownloadServiceError.processFailed(command: "yt-dlp", message: "Connection reset by peer", log: "network")
        #expect(DownloadRetryPolicy.shouldRetry(network, attempt: 0, limit: 1) == network.isRetryable)
        let unknown = DownloadServiceError.processFailed(command: "yt-dlp", message: "Unexpected failure", log: "")
        #expect(!DownloadRetryPolicy.shouldRetry(unknown, attempt: 0, limit: 1))
    }

    @Test("真实进度按字节差计算速度；未知总大小不生成百分比或 ETA")
    func measuredProgress() throws {
        var progress = DouyinTransferProgress(now: 0)
        #expect(progress.update(bytes: 10, expected: 100, now: 0.1) == nil)
        let firstValue = progress.update(bytes: 50, expected: 100, now: 0.5)
        let first = try #require(firstValue)
        #expect(first.progress == 0.5)
        #expect(first.speedBytesPerSecond == 100)
        #expect(first.etaSeconds == nil)
        let nextValue = progress.update(bytes: 75, expected: 100, now: 1)
        let next = try #require(nextValue)
        #expect(next.speedBytesPerSecond == 50)
        #expect(next.etaSeconds == 1)
        let finalValue = progress.update(bytes: 100, expected: 100, now: 1.01, force: true)
        let final = try #require(finalValue)
        #expect(final.progress == 1)
        var unknown = DouyinTransferProgress(now: 0)
        let updateValue = unknown.update(bytes: 100, expected: -1, now: 1)
        let update = try #require(updateValue)
        #expect(update.progress == nil)
        #expect(update.totalBytes == nil)
        #expect(update.etaSeconds == nil)
        #expect(update.downloadedBytes == 100)
        #expect(update.speedBytesPerSecond == 100)
    }
}
