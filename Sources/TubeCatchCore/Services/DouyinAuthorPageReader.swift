import Foundation

/// Reads only public post cards; account menus, liked videos and recommendations are excluded.
enum DouyinAuthorPageReader {
    static var expression: String { "(\(function))(location.href)" }
    static let function = #"""
    (address => {
        const location = new URL(address);
        const profile = location.hostname === 'www.douyin.com' && /^\/user\/[\w-]+\/?$/.test(location.pathname);
        if (!profile) return {page: location.origin + location.pathname, ready: false};
        const area = document.querySelector('[data-e2e="user-post-list"]');
        const visible = e => !!e && !!e.getClientRects().length;
        const name = document.querySelector('[data-e2e="user-info"] h1')?.textContent.trim() || '';
        const tab = [...document.querySelectorAll('[role="tab"]')].find(e => /^作品/.test(e.textContent.trim()));
        const count = tab?.querySelector('[data-e2e="user-tab-count"]')?.textContent.trim();
        const verification = [...document.querySelectorAll('[id*="captcha"],[class*="captcha_verify"]')].some(visible);
        const loggedIn = [...document.querySelectorAll('#douyin-header a')].some(a => a.pathname === '/user/self');
        const cards = area ? [...area.querySelectorAll('li')].flatMap(card => {
            const link = card.querySelector('a[href*="/video/"],a[href*="/note/"]');
            if (!link || !visible(card)) return [];
            const url = new URL(link.href, location.href);
            const match = url.hostname === 'www.douyin.com' && url.pathname.match(/^\/(video|note)\/(\d+)\/?$/);
            if (!match) return [];
            // Only this card's own itemInfo is inspected, never arbitrary React or account data.
            let fiber = card[Object.keys(card).find(k => k.startsWith('__reactFiber'))];
            let info;
            for (let i = 0; fiber && i < 5; i++, fiber = fiber.return) {
                const candidate = fiber.memoizedProps?.itemInfo;
                if (String(candidate?.awemeId) === match[2]) { info = candidate; break; }
            }
            const image = match[1] === 'note' || [68,150].includes(info?.awemeType) || (info?.images?.length > 0);
            const restricted = info?.isPrivate === true || info?.isFriendLimit === true || info?.awemeType === 101;
            const title = info?.desc || card.querySelector('p')?.textContent.trim() || `抖音作品 ${match[2]}`;
            const duration = typeof info?.video?.duration === 'number' ? info.video.duration : 0;
            const cover = info?.video?.coverUrlList?.[0] || (typeof info?.video?.cover === 'string' ? info.video.cover : '') || card.querySelector('img')?.src || '';
            return [{id: match[2], kind: restricted ? 'restricted' : image ? 'image' : 'video', title, duration, thumbnail: cover}];
        }) : [];
        const leaves = area ? [...area.querySelectorAll('div,span,p')].filter(e => !e.children.length && visible(e)).map(e => e.textContent.trim()) : [];
        const end = leaves.some(t => /^(暂时没有更多了|没有更多了|暂无作品|还没有作品|暂时没有作品|TA还没有发布作品)[。！!\s]*$/.test(t));
        const restricted = leaves.some(t => /作品暂不可见|由于.*隐私设置|私密账号/.test(t));
        return {page: location.origin + location.pathname, name, ready: !!area && !!name,
            expected: count && /^\d+$/.test(count) ? Number(count) : null,
            cards, end: end && !restricted, restricted, verification, loggedIn};
    })
    """#

    static let scroll = #"""
    (() => {
        const area = document.querySelector('[data-e2e="user-post-list"]');
        if (!area) return false;
        let scroll = area.parentElement;
        while (scroll && !(scroll.scrollHeight > scroll.clientHeight + 10 && /auto|scroll/.test(getComputedStyle(scroll).overflowY))) scroll = scroll.parentElement;
        scroll ||= document.scrollingElement;
        scroll.scrollBy(0, Math.max(350, scroll.clientHeight * 0.8));
        return true;
    })()
    """#
}

/// Merges virtualized/pinned cards by ID, and never infers completeness from an idle scroll.
struct DouyinAuthorAccumulator {
    private(set) var page: DouyinAuthorPage
    private var seen = Set<String>()
    init(url: URL) { page = DouyinAuthorPage(url: url) }

    mutating func append(_ state: [String: Any]) throws -> Bool {
        guard let address = state["page"] as? String, let url = URL(string: address),
              let canonical = DouyinAuthorAddress.canonicalProfile(url) else { throw DouyinAuthorError.changedPage }
        if let original = DouyinAuthorAddress.canonicalProfile(page.url), original != canonical { throw DouyinAuthorError.changedPage }
        page.url = canonical
        page.name = state["name"] as? String ?? page.name
        page.expectedCount = state["expected"] as? Int
        let before = seen.count
        for card in state["cards"] as? [[String: Any]] ?? [] {
            guard let id = card["id"] as? String, (8...25).contains(id.count),
                  id.allSatisfy({ $0.isASCII && $0.isNumber }), seen.insert(id).inserted else { continue }
            guard card["kind"] as? String == "video" else { continue }
            let title = (card["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let duration = max(0, card["duration"] as? Double ?? 0)
            page.videos.append(VideoItem(id: "douyin-\(id)", platform: .douyin,
                title: title?.isEmpty == false ? title! : "抖音作品 \(id)", url: URL(string: "https://www.douyin.com/video/\(id)")!,
                channel: page.name, thumbnailURL: (card["thumbnail"] as? String).flatMap(URL.init(string:)),
                durationSeconds: Int(duration / 1000), publishedText: ""))
        }
        page.scannedCount = seen.count
        // A footer is necessary; an advertised count alone can omit inaccessible or still-loading posts.
        page.isComplete = state["end"] as? Bool == true && state["restricted"] as? Bool != true
            && (page.expectedCount.map { seen.count >= $0 } ?? true)
        return seen.count != before
    }
}
