import Foundation

/// Submits searches through the signed-in Douyin page and reads its rendered video cards.
extension DouyinChromeDownloadService {
    public func search(keyword: String, maxResults: Int,
                       onAuthenticated: @Sendable () async -> Void = {}) async throws -> SearchResponse {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { throw SearchServiceError.emptyKeyword }
        guard maxResults > 0 else { throw SearchServiceError.noResults }
        guard activePageChecks == 0 else { throw DouyinChromeError.browserBusy }
        pendingVerificationURL = nil
        let browser = try browserForBackgroundPage()
        activePageChecks += 1
        defer { activePageChecks -= 1 }
        let originalTargets = try browser.call("Target.getTargets")["targetInfos"] as? [[String: Any]] ?? []
        let originalIDs = Set(originalTargets.compactMap { $0["targetId"] as? String })
        let page = try createPage(browser, address: "https://www.douyin.com/")
        let target = page.target
        var ownedTargets = Set([target])
        defer {
            // Enter can open a new tab. Include it even when cancellation arrives during navigation.
            let targets = (try? browser.call("Target.getTargets", ignoringCancellation: true))?["targetInfos"] as? [[String: Any]] ?? []
            for info in targets where Self.matchesSearchTarget(info, keyword: keyword) {
                if let id = info["targetId"] as? String, !originalIDs.contains(id) { ownedTargets.insert(id) }
            }
            for id in ownedTargets { _ = try? browser.call("Target.closeTarget", params: ["targetId": id]) }
        }
        var session = page.session
        var inputReady = false
        let homeDeadline = ContinuousClock.now + .seconds(75)
        while ContinuousClock.now < homeDeadline {
            try Task.checkCancellation()
            inputReady = try evaluate(Self.focusSearchInput, browser: browser, session: session, pollingPage: true) as? Bool == true
            if inputReady { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        guard inputReady else { throw DouyinChromeError.searchUnavailable }
        if try signedIn(browser, session: session, pollingPage: true) { await onAuthenticated() }
        try Task.checkCancellation()
        _ = try browser.call("Input.insertText", params: ["text": keyword], session: session)
        for type in ["keyDown", "keyUp"] {
            _ = try browser.call("Input.dispatchKeyEvent", params: ["type": type, "key": "Enter", "code": "Enter", "windowsVirtualKeyCode": 13], session: session)
        }

        var resultTarget: String?
        var resultURL: URL?
        var selectedVideoTab = false
        let resultsDeadline = ContinuousClock.now + .seconds(75)
        while ContinuousClock.now < resultsDeadline {
            try Task.checkCancellation()
            if resultTarget == nil {
                let targets = try browser.call("Target.getTargets")["targetInfos"] as? [[String: Any]] ?? []
                if let info = targets.first(where: {
                    Self.matchesSearchTarget($0, keyword: keyword) && !originalIDs.contains($0["targetId"] as? String ?? "")
                }), let id = info["targetId"] as? String {
                    resultTarget = id
                    if let address = info["url"] as? String, let url = URL(string: address) {
                        var components = URLComponents()
                        components.scheme = "https"
                        components.host = "www.douyin.com"
                        components.path = url.path
                        components.queryItems = [URLQueryItem(name: "type", value: "video")]
                        resultURL = components.url
                    }
                    ownedTargets.insert(id)
                    if id != target { session = try attachedSession(browser, target: id) }
                }
            }
            if resultTarget != nil {
                if !selectedVideoTab {
                    selectedVideoTab = try evaluate(Self.selectVideoTab, browser: browser, session: session, pollingPage: true) as? Bool == true
                } else if let state = try evaluate(DouyinChromeSearchCards.expression, browser: browser, session: session, pollingPage: true) as? [String: Any] {
                    if state["verification"] as? Bool == true {
                        pendingVerificationURL = resultURL
                        throw DouyinChromeError.searchVerificationRequired
                    }
                    let videos = DouyinChromeSearchCards.videos(from: state["cards"] as? [[String: Any]] ?? [], limit: maxResults)
                    if !videos.isEmpty { return SearchResponse(videos: videos) }
                    if state["empty"] as? Bool == true { throw SearchServiceError.noResults }
                }
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw DouyinChromeError.searchUnavailable
    }

    private static func matchesSearchTarget(_ info: [String: Any], keyword: String) -> Bool {
        guard info["type"] as? String == "page", let address = info["url"] as? String,
              let url = URL(string: address), url.host == "www.douyin.com" else { return false }
        return ["/search/\(keyword)", "/jingxuan/search/\(keyword)"].contains(url.path)
    }

    private static let focusSearchInput = #"""
    (() => {
        const input = document.querySelector('#douyin-header input');
        if (document.readyState !== 'complete' || !input || !input.getClientRects().length) return false;
        input.focus(); input.select(); return true;
    })()
    """#

    private static let selectVideoTab = #"""
    (() => {
        const tab = document.querySelector('#search-content-area [data-key="video"]');
        if (!tab) return false;
        if (new URLSearchParams(location.search).get('type') === 'video') return true;
        tab.click();
        return new URLSearchParams(location.search).get('type') === 'video';
    })()
    """#
}

/// Converts only video cards into queue-compatible items, excluding live and image results.
enum DouyinChromeSearchCards {
    static func videos(from cards: [[String: Any]], limit: Int) -> [VideoItem] {
        var seen = Set<String>()
        return cards.compactMap { card -> VideoItem? in
            guard let id = card["id"] as? String, (8...25).contains(id.count),
                  id.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let title = card["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let duration = card["duration"] as? String,
                  duration.range(of: #"^\d{1,3}:\d{2}(:\d{2})?$"#, options: .regularExpression) != nil,
                  seen.insert(id).inserted else { return nil }
            let seconds = duration.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
            guard seconds > 0 else { return nil }
            return VideoItem(id: "douyin-\(id)", platform: .douyin, title: title,
                             url: URL(string: "https://www.douyin.com/video/\(id)")!,
                             channel: card["channel"] as? String ?? "",
                             thumbnailURL: (card["thumbnail"] as? String).flatMap(URL.init(string:)),
                             durationSeconds: seconds, publishedText: card["published"] as? String ?? "")
        }.prefix(max(0, limit)).map { $0 }
    }

    static let expression = #"""
    (() => {
        const area = document.querySelector('#search-content-area');
        if (!area) return null;
        const text = area.innerText || '';
        const leafText = root => [...root.querySelectorAll('div,span')]
            .filter(e => !e.children.length).map(e => e.textContent.trim()).filter(Boolean);
        const cards = [...area.querySelectorAll('.search-result-card')].flatMap(card => {
            if (!card.getClientRects().length) return [];
            const link = card.querySelector('a[href*="/video/"]');
            const address = link ? new URL(link.href, location.href) : null;
            const id = address?.hostname === 'www.douyin.com'
                ? address.pathname.match(/^\/video\/(\d+)$/)?.[1] : null;
            const image = card.querySelector('.videoImage');
            if (!image || !id) return [];
            const duration = leafText(image).find(t => /^\d{1,3}:\d{2}(:\d{2})?$/.test(t));
            if (!duration) return [];
            const parts = [...card.querySelectorAll('div,span')]
                .filter(e => !e.children.length && !e.closest('.videoImage'))
                .map(e => e.textContent.trim()).filter(Boolean);
            const author = parts.indexOf('@');
            if (author < 1) return [];
            return [{id, duration,
                     title:parts.slice(0,author).join(' '), channel:parts[author+1] || '',
                     published:(parts[author+2] || '').replace(/^\s*·\s*/, ''),
                     thumbnail:image.querySelector('img')?.src || ''}];
        });
        const verificationFrame = [...document.querySelectorAll('iframe')].some(frame => {
            const r = frame.getBoundingClientRect();
            return r.width > 100 && r.height > 100 && getComputedStyle(frame).visibility !== 'hidden'
                && (frame.closest('[id*="captcha"],[class*="captcha_verify"]') || /captcha/i.test(frame.id + ' ' + frame.src));
        });
        return {cards, empty:/暂无搜索结果|没有找到相关|暂无相关视频/.test(text),
                verification:verificationFrame || /请完成验证|拖动滑块|安全验证/.test(document.body.innerText)};
    })()
    """#
}
