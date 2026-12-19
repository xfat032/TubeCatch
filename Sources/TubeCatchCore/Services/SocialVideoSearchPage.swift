import Foundation

/// Reads video cards only from the requested official search page, excluding navigation, images and live streams.
enum SocialVideoSearchPage {
    struct State: Sendable {
        var loaded: Bool
        var authenticated: Bool
        var loginRequired: Bool
        var loginWall: Bool
        var searchFailed: Bool
        var verificationRequired: Bool
        var networkError: Bool
        var empty: Bool
        var videos: [VideoItem]
    }

    static func state(from value: [String: Any], platform: PlatformType) -> State {
        State(loaded: value["loaded"] as? Bool == true, authenticated: value["authenticated"] as? Bool == true,
              loginRequired: value["loginRequired"] as? Bool == true, loginWall: value["loginWall"] as? Bool == true,
              searchFailed: value["searchFailed"] as? Bool == true, verificationRequired: value["verificationRequired"] as? Bool == true,
              networkError: value["networkError"] as? Bool == true, empty: value["empty"] as? Bool == true,
              videos: videos(from: value["cards"] as? [[String: Any]] ?? [], platform: platform))
    }

    static func videos(from cards: [[String: Any]], platform: PlatformType) -> [VideoItem] {
        var seen = Set<String>()
        return cards.compactMap { card in
            guard card["isVideo"] as? Bool == true, card["isLive"] as? Bool != true,
                  let raw = card["url"] as? String, let source = URL(string: raw),
                  let url = SocialVideoLinkService.normalizedURL(source, platform: platform),
                  let identifier = url.path.split(separator: "/").last.map(String.init),
                  !["vm.tiktok.com", "vt.tiktok.com"].contains(url.host ?? ""),
                  !url.path.hasPrefix("/t/"), seen.insert(identifier).inserted else { return nil }
            let rawTitle = (card["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = rawTitle.isEmpty ? "\(platform.title) 视频 \(identifier)" : rawTitle
            let duration: Int
            if let seconds = card["durationSeconds"] as? Double, seconds.isFinite, seconds >= 0, seconds < 7 * 24 * 3600 {
                duration = Int(seconds)
            } else if let text = card["duration"] as? String,
                      text.range(of: #"^\d{1,3}:\d{2}(:\d{2})?$"#, options: .regularExpression) != nil {
                duration = text.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
            } else { duration = 0 }
            let timestamp = card["timestamp"] as? Double
            let date = timestamp.flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            let thumbnail = (card["thumbnail"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
            return VideoItem(id: "\(platform.rawValue)-\(identifier)", platform: platform, title: title, url: url,
                channel: card["channel"] as? String ?? "未知作者", publishedAt: date, thumbnailURL: thumbnail,
                durationSeconds: duration, publishedText: card["published"] as? String ?? "未知日期")
        }
    }

    static func expression(platform: PlatformType, expectedURL: URL?) -> String {
        let args = (try? JSONSerialization.data(withJSONObject: [platform.rawValue, expectedURL?.absoluteString ?? ""])) ?? Data("[]".utf8)
        return "(\(function))(...\(String(decoding: args, as: UTF8.self)))"
    }

    static let function = #"""
    (platform, expectedAddress, page = location) => {
        const visible = e => !!e && e.getClientRects().length > 0 && getComputedStyle(e).visibility !== 'hidden';
        const body = document.body?.innerText || '';
        const current = new URL(page.href);
        const expected = new URL(expectedAddress);
        const host = platform === 'instagram' ? 'instagram.com' : 'tiktok.com';
        const official = current.hostname === host || current.hostname === 'www.' + host;
        const loaded = document.readyState === 'complete';
        const samePath = official && current.pathname.replace(/\/$/, '') === expected.pathname.replace(/\/$/, '');
        const topic = platform === 'tiktok' && samePath && expected.pathname.startsWith('/discover/');
        const onSearchPage = samePath && (topic || (current.searchParams.get('q') === expected.searchParams.get('q')
            && !!expected.searchParams.get('q')));
        const networkError = current.protocol === 'chrome-error:' || /ERR_(PROXY|TUNNEL|CONNECTION|NAME_NOT_RESOLVED|INTERNET_DISCONNECTED)/.test(body);
        const challenge = [...document.querySelectorAll('iframe,[id*="captcha"],[class*="captcha"]')].some(e =>
            visible(e) && e.clientWidth > 100 && /captcha|verify|challenge/i.test(e.id + ' ' + e.className + ' ' + (e.src || '')));
        const verificationRequired = official && (challenge || /\/(challenge|checkpoint)\//.test(current.pathname)
            || /Verify to continue|Complete the puzzle|Drag the slider|安全验证|请完成验证|验证身份|安全驗證|請完成驗證|拖動滑塊|拖曳滑塊/i.test(body));
        let authenticated = false;
        let loginRequired = false;
        let loginWall = false;
        const cards = [];
        const jsonScripts = [...document.querySelectorAll('script[type="application/json"],script#__UNIVERSAL_DATA_FOR_REHYDRATION__')];
        if (official && platform === 'instagram') {
            authenticated = !!document.querySelector('a[href^="/direct/inbox"],a[href^="/accounts/edit"],a[href^="/accounts/activity"]');
            const viewer = jsonScripts.some(s => /"viewerId"\s*:\s*"[1-9]\d*"|"viewer"\s*:\s*\{\s*"id"\s*:\s*"[1-9]\d*"/.test(s.textContent || ''));
            authenticated ||= viewer;
            loginRequired = /\/accounts\/login/.test(current.pathname)
                || (loaded && !authenticated && !!document.querySelector('form input[name="username"],form input[name="password"]'));
        } else if (official) {
            let appContext = null;
            try { appContext = JSON.parse(document.querySelector('#__UNIVERSAL_DATA_FOR_REHYDRATION__')?.textContent || '{}').__DEFAULT_SCOPE__?.['webapp.app-context']; } catch {}
            const profileLinks = [...document.querySelectorAll('a[data-e2e="nav-profile"][href], [data-e2e="nav-profile"] a[href]')];
            const ownProfile = profileLinks.some(a => /^\/@[^/?#]+\/?$/.test(new URL(a.href, current.href).pathname));
            const loginButton = [...document.querySelectorAll('button,[role="button"]')].some(e =>
                visible(e) && /^(Log in|Login|登录|登入)$/i.test((e.innerText || '').trim()));
            authenticated = appContext?.user?.isLogin === true || appContext?.user?.isLoggedIn === true || ownProfile
                || (visible(document.querySelector('[data-e2e="profile-icon"]')) && !loginButton);
            // TikTok shows a navigation login button even on public result pages.
            const dialog = [...document.querySelectorAll('[role="dialog"],dialog')].find(e =>
                visible(e) && /Log in to TikTok|登入 TikTok|登录 TikTok|Use QR code|使用 QR 碼|使用二维码/i.test(e.innerText || ''));
            loginWall = /^\/login(?:\/|$)/.test(current.pathname) || !!dialog;
            loginRequired = loginWall
                || (loaded && !authenticated && (loginButton || visible(document.querySelector('[data-e2e="top-login-button"]'))));
        }
        if (onSearchPage) {
            const root = topic ? document.querySelector('[data-e2e="kep-page"] .grid-container')
                : platform === 'tiktok' ? document.querySelector('#main-content-search_video,#main-content-search,[data-e2e="search-video-container"],main')
                : document.querySelector('main,[role="main"]');
            for (const a of root?.querySelectorAll('a[href]') || []) {
                if (!visible(a) || a.closest('nav,footer,[role="complementary"]')) continue;
                if (topic && !a.closest('[data-e2e="channel-item"]')) continue;
                let url; try { url = new URL(a.href, current.href); } catch { continue; }
                if (!(url.hostname === host || url.hostname === 'www.' + host)) continue;
                const isTikTok = platform === 'tiktok' && /^\/@[^/]+\/video\/\d+\/?$/.test(url.pathname);
                const isReel = platform === 'instagram' && /^\/(?:[^/]+\/)?reels?\/[A-Za-z0-9_-]+\/?$/.test(url.pathname);
                const post = platform === 'instagram' && /^\/(?:[^/]+\/)?(?:p|tv)\/[A-Za-z0-9_-]+\/?$/.test(url.pathname);
                const videoIcon = a.querySelector('video') || [...a.querySelectorAll('svg[aria-label],svg title')].some(
                    e => /reel|clip|video|视频|短片|短视频/i.test(e.getAttribute('aria-label') || e.textContent));
                if (!isTikTok && !isReel && !(post && videoIcon)) continue;
                const card = topic ? a : isTikTok ? (a.closest('[data-e2e="search_top-item"],[data-e2e="search-card-video"],[data-e2e="search_video-item"],article') || a.parentElement) : a;
                if (!card || /^(LIVE|直播)$/.test(card.querySelector('[data-e2e*="live"]')?.textContent?.trim() || '')) continue;
                const image = card.querySelector('img');
                const caption = card.querySelector('[data-e2e="search-card-video-caption"],[data-e2e="search-video-desc"],[data-e2e="video-desc"],h1,h2,h3');
                const author = card.querySelector('[data-e2e="search-card-user-unique-id"],[data-e2e="search-video-user-unique-id"],a[href^="/@"]');
                const leaves = [...card.querySelectorAll('span,div')].filter(e => !e.children.length).map(e => e.textContent.trim());
                cards.push({url:url.href, isVideo:true, title:(caption?.innerText || image?.alt || a.getAttribute('aria-label') || '').slice(0,2000),
                    thumbnail:image?.currentSrc || image?.src || card.querySelector('video')?.poster || '', channel:author?.innerText || (isTikTok ? url.pathname.split('/')[1].slice(1) : ''),
                    duration:leaves.find(t => /^\d{1,3}:\d{2}(:\d{2})?$/.test(t)) || '',
                    published:card.querySelector('time')?.textContent?.trim() || ''});
                if (cards.length >= 80) break;
            }
            // Instagram may stream keyword results as JSON before rendering the grid.
            if (platform === 'instagram') {
                const visit = (v, depth = 0) => {
                    if (!v || typeof v !== 'object' || depth > 35 || cards.length >= 80) return;
                    if (v.media_type === 2 && /^[A-Za-z0-9_-]+$/.test(v.code || v.shortcode || '')) {
                        cards.push({url:'https://www.instagram.com/reel/' + (v.code || v.shortcode) + '/', isVideo:true,
                            title:v.caption?.text || '', channel:v.user?.username || v.owner?.username || '',
                            durationSeconds:v.video_duration, timestamp:v.taken_at,
                            thumbnail:v.image_versions2?.candidates?.[0]?.url || v.display_url || ''});
                    }
                    for (const value of Object.values(v)) visit(value, depth + 1);
                };
                for (const script of jsonScripts) {
                    if (!/PolarisKeywordSearch|keyword_search|reels_serp|top_serp/.test(script.textContent || '')) continue;
                    try { visit(JSON.parse(script.textContent)); } catch {}
                }
            }
        }
        const areaText = (document.querySelector('main,[role="main"]')?.innerText || '').trim();
        if (platform === 'tiktok' && onSearchPage && !cards.length) {
            loginWall ||= /Log in to (search|see search results|view results)|登录后(搜索|查看搜索结果)|登入後(搜尋|查看搜尋結果)/i.test(areaText);
            loginRequired ||= loginWall;
        }
        const searchFailed = onSearchPage && !cards.length && /Something went wrong|出了點問題|出了点问题|搜尋失敗|搜索失败/i.test(areaText);
        const empty = onSearchPage && (loaded || platform === 'tiktok') && /No results found|No results for|Couldn't find|没有找到|未找到结果|暂无相关|没有搜索结果|找不到任何結果|找不到結果|沒有搜尋結果/i.test(areaText);
        return {loaded, authenticated, loginRequired, loginWall, searchFailed, verificationRequired, networkError, empty, cards};
    }
    """#
}
