import Foundation

/// Reads only the playable video's own official player source, including its non-DRM MSE fallback.
enum DouyinChromePlayerSource {
    static let function = #"""
    ((video, player, pageID) => {
        const allowed = address => {
            if (typeof address !== 'string') return false;
            try {
                const url = new URL(address);
                return url.protocol === 'https:' && !url.username && !url.password && !url.port &&
                    /(^|\.)douyinvod\.com$/.test(url.hostname);
            } catch { return false; }
        };
        if (!video || video.videoWidth <= 0 || video.mediaKeys) return '';
        if (allowed(video.currentSrc)) return video.currentSrc;
        // A blob belongs to MediaSource, not to a downloadable file. Bind its fallback to
        // this exact video and aweme ID; never select unrelated preloads or page resources.
        if (!video.currentSrc?.startsWith('blob:') || player?.video !== video || !pageID) return '';
        const info = player.config?.awemeInfo;
        if (String(info?.awemeId) !== pageID) return '';
        const sources = info.video?.playAddr;
        if (!Array.isArray(sources)) return '';
        return sources.map(item => item?.src).find(allowed) || '';
    })
    """#
}
