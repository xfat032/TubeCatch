const { randomUUID } = require('node:crypto');
const { BilibiliSearchPolicy } = require('./bilibili-search-policy');

class BilibiliSearchError extends Error {
  constructor(message, code) {
    super(message);
    this.code = code;
  }
}

function isBilibiliBlockedText(value) {
  const text = String(value || '').toLowerCase();
  return text.includes('http error 412')
    || text.includes('precondition failed')
    || text.includes('blocked by server (412)')
    || text.includes('request is rejected by server (352)');
}

function cleanHtml(value) {
  return String(value || '')
    .replace(/<[^>]+>/g, '')
    .replace(/&quot;/g, '"')
    .replace(/&amp;/g, '&')
    .replace(/&#39;/g, "'")
    .trim();
}

function durationSeconds(value) {
  if (Number.isFinite(value)) return Math.max(0, Math.round(value));
  const parts = String(value || '').split(':').map(Number);
  return parts.every(Number.isFinite) ? parts.reduce((total, part) => total * 60 + part, 0) : 0;
}

function normalizeVideo(raw, platform) {
  const id = raw.bvid || raw.id || (raw.aid ? `av${raw.aid}` : '');
  if (!id) return null;
  const pageURL = platform === 'bilibili'
    ? (raw.arcurl || raw.webpage_url || `https://www.bilibili.com/video/${id}`)
    : (raw.webpage_url || raw.url || `https://www.youtube.com/watch?v=${id}`);
  const thumbnail = raw.pic || raw.thumbnail || raw.thumbnails?.at(-1)?.url || '';
  const uploadTimestamp = raw.pubdate || raw.timestamp || raw.release_timestamp;
  const resolvedURL = pageURL.startsWith('http')
    ? pageURL
    : platform === 'bilibili'
      ? `https://www.bilibili.com/video/${id}`
      : `https://www.youtube.com/watch?v=${id}`;
  return {
    id: `${platform}-${id}`,
    videoId: id,
    platform,
    title: cleanHtml(raw.title) || '未命名视频',
    url: resolvedURL,
    channel: cleanHtml(raw.author || raw.uploader || raw.channel) || '未知作者',
    duration: durationSeconds(raw.duration),
    publishedAt: uploadTimestamp ? new Date(uploadTimestamp * 1000).toISOString() : null,
    thumbnail: thumbnail.startsWith('//') ? `https:${thumbnail}` : thumbnail.replace(/^http:/, 'https:'),
    isLive: raw.live_status === 1 || raw.live_status === 'is_live'
  };
}

function parseJsonLines(output, platform) {
  return output
    .split(/\r?\n/)
    .filter(Boolean)
    .flatMap((line) => {
      try {
        const raw = JSON.parse(line);
        const entries = Array.isArray(raw.entries) ? raw.entries : [raw];
        return entries.map((item) => normalizeVideo(item, platform)).filter(Boolean);
      } catch {
        return [];
      }
    });
}

class SearchService {
  constructor({ toolchain, runner, logger, store, bilibiliSession }) {
    this.toolchain = toolchain;
    this.runner = runner;
    this.logger = logger;
    this.store = store;
    this.bilibiliSession = bilibiliSession;
    this.bilibiliControllers = new Map();
    this.cancelledRequests = new Set();
    this.bilibiliInflight = new Map();
    this.bilibiliPolicy = new BilibiliSearchPolicy({
      persistedState: {
        cooldownUntil: store.state.settings.bilibiliSearchCooldownUntil,
        blockCount: store.state.settings.bilibiliSearchBlockCount
      },
      onStateChange: (policyState) => {
        store.state.settings.bilibiliSearchCooldownUntil = policyState.cooldownUntil;
        store.state.settings.bilibiliSearchBlockCount = policyState.blockCount;
        store.save();
      }
    });
  }

  async search({ requestId, platform, keyword, limit = 50 }) {
    const cleanKeyword = String(keyword || '').trim();
    if (!cleanKeyword) throw new Error('请输入搜索关键词。');
    this.logger.write(`[Search] start requestId=${requestId} platform=${platform} keyword=${JSON.stringify(cleanKeyword)}`);
    const results = platform === 'bilibili'
      ? await this.searchBilibili(requestId, cleanKeyword, Math.min(limit, 20))
      : await this.searchYTDLP(requestId, platform, `ytsearch${Math.min(limit, 50)}:${cleanKeyword}`);
    if (!results.length) throw new Error('没有找到可用视频，请更换关键词或使用链接解析。');
    this.logger.write(`[Search] end requestId=${requestId} count=${results.length}`);
    return results;
  }

  async searchBilibili(requestId, keyword, limit) {
    const cached = this.bilibiliPolicy.cached(keyword);
    if (cached) {
      this.logger.write(`[Search] cache-hit requestId=${requestId} platform=bilibili keyword=${JSON.stringify(keyword)} count=${cached.length}`);
      return cached;
    }

    const key = this.bilibiliPolicy.cacheKey(keyword);
    if (this.bilibiliInflight.has(key)) {
      this.logger.write(`[Search] coalesced requestId=${requestId} platform=bilibili keyword=${JSON.stringify(keyword)}`);
      return this.bilibiliInflight.get(key);
    }

    const promise = this.bilibiliPolicy.runSerialized(async () => {
      if (this.cancelledRequests.has(requestId)) throw new BilibiliSearchError('搜索已取消。', 'SEARCH_CANCELLED');
      let results;
      try {
        results = await this.searchBilibiliAPI(requestId, keyword, limit);
      } catch (error) {
        this.logger.write(`[Search] bilibili-api-error requestId=${requestId} code=${error.code || '-'} error=${error.message}`);
        if (error.code === 'SEARCH_CANCELLED') throw error;
        if (error.code === 'BILIBILI_BLOCKED' || isBilibiliBlockedText(error.message)) {
          const duration = this.bilibiliPolicy.markBlocked();
          this.logger.write(`[Search] circuit-open platform=bilibili requestId=${requestId} cooldownSeconds=${Math.round(duration / 1000)} fallback=false`);
          this.bilibiliPolicy.assertAvailable();
        }
        if (error.code !== 'BILIBILI_RETRYABLE') {
          throw new BilibiliSearchError('B站搜索请求未完成，请稍后重试或使用链接解析。', 'BILIBILI_SEARCH_FAILED');
        }
        this.logger.write(`[Search] fallback-start requestId=${requestId} reason=${error.message}`);
        results = await this.searchBilibiliYTDLP(requestId, keyword, limit);
      }
      this.bilibiliPolicy.markSuccess();
      this.bilibiliPolicy.remember(keyword, results);
      return results;
    });

    this.bilibiliInflight.set(key, promise);
    try {
      return await promise;
    } finally {
      this.bilibiliInflight.delete(key);
      this.cancelledRequests.delete(requestId);
    }
  }

  async searchBilibiliAPI(requestId, keyword, limit) {
    const url = new URL('https://api.bilibili.com/x/web-interface/search/type');
    url.searchParams.set('Search_key', keyword);
    url.searchParams.set('search_type', 'video');
    url.searchParams.set('keyword', keyword);
    url.searchParams.set('page', '1');
    url.searchParams.set('context', '');
    url.searchParams.set('duration', '0');
    url.searchParams.set('tids_2', '');
    url.searchParams.set('__refresh__', 'true');
    url.searchParams.set('tids', '0');
    url.searchParams.set('highlight', '1');
    const controller = new AbortController();
    this.bilibiliControllers.set(requestId, controller);
    const timeout = setTimeout(() => controller.abort(), 30000);
    try {
      const response = await fetch(url, {
        signal: controller.signal,
        headers: {
          'User-Agent': this.bilibiliUserAgent(),
          Referer: `https://search.bilibili.com/all?keyword=${encodeURIComponent(keyword)}`,
          Accept: 'application/json, text/plain, */*',
          'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.7',
          Cookie: this.bilibiliSession.cookieHeader()
        }
      });
      if (response.status === 412) throw new BilibiliSearchError('B站返回 HTTP 412 Precondition Failed。', 'BILIBILI_BLOCKED');
      if (response.status >= 500) throw new BilibiliSearchError(`B站服务暂时不可用（HTTP ${response.status}）。`, 'BILIBILI_RETRYABLE');
      if (!response.ok) throw new BilibiliSearchError(`B站搜索返回 HTTP ${response.status}。`, 'BILIBILI_SEARCH_FAILED');
      const json = await response.json();
      if ([-412, -352, -401].includes(json.code)) {
        throw new BilibiliSearchError(`B站风控拒绝请求（code ${json.code}）。`, 'BILIBILI_BLOCKED');
      }
      if (json.code !== 0) throw new BilibiliSearchError(json.message || `B站 API code ${json.code}`, 'BILIBILI_SEARCH_FAILED');
      return (json.data?.result || [])
        .map((item) => normalizeVideo(item, 'bilibili'))
        .filter(Boolean)
        .slice(0, limit);
    } catch (error) {
      if (error.name === 'AbortError') {
        if (this.cancelledRequests.has(requestId)) throw new BilibiliSearchError('搜索已取消。', 'SEARCH_CANCELLED');
        throw new BilibiliSearchError('B站搜索连接超时。', 'BILIBILI_RETRYABLE');
      }
      if (error instanceof BilibiliSearchError) throw error;
      throw new BilibiliSearchError(`B站搜索网络错误：${error.message}`, 'BILIBILI_RETRYABLE');
    } finally {
      clearTimeout(timeout);
      this.bilibiliControllers.delete(requestId);
    }
  }

  async searchBilibiliYTDLP(requestId, keyword, limit) {
    const args = [
      '--dump-json', '--flat-playlist', '--ignore-errors', '--no-warnings', '--no-playlist',
      '--cookies', this.bilibiliSession.cookiesPath,
      `bilisearch${Math.min(limit, 20)}:${keyword}`
    ];
    const result = await this.runner.run({
      id: `search:${requestId}`,
      executable: this.toolchain.ytdlpPath,
      args
    });
    if (isBilibiliBlockedText(result.stderr)) {
      const duration = this.bilibiliPolicy.markBlocked();
      this.logger.write(`[Search] circuit-open platform=bilibili requestId=${requestId} source=ytdlp cooldownSeconds=${Math.round(duration / 1000)}`);
      this.bilibiliPolicy.assertAvailable();
    }
    const videos = parseJsonLines(result.stdout, 'bilibili');
    if (result.code !== 0 && !videos.length) {
      throw new BilibiliSearchError('B站搜索暂时不可用，请稍后重试或使用链接解析。', 'BILIBILI_SEARCH_FAILED');
    }
    return videos.slice(0, limit);
  }

  bilibiliUserAgent() {
    const chromeMajor = String(process.versions.chrome || '126').split('.')[0];
    return `Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${chromeMajor}.0.0.0 Safari/537.36`;
  }

  async searchYTDLP(requestId, platform, query) {
    const runtimeArgs = platform === 'youtube' ? this.toolchain.youtubeJavaScriptRuntimeArgs() : [];
    const result = await this.runner.run({
      id: `search:${requestId}`,
      executable: this.toolchain.ytdlpPath,
      args: ['--dump-json', '--flat-playlist', '--ignore-errors', '--no-warnings', '--no-playlist', ...runtimeArgs, query]
    });
    if (result.code !== 0 && !result.stdout.trim()) {
      throw new Error(result.stderr.trim().split(/\r?\n/).slice(-5).join('\n') || `搜索失败（${result.code}）`);
    }
    return parseJsonLines(result.stdout, platform);
  }

  async resolveLinks({ requestId, platform, links }) {
    const values = String(links || '').split(/\r?\n/).map((value) => value.trim()).filter(Boolean);
    if (!values.length) throw new Error('请粘贴至少一个视频链接。');
    const videos = [];
    for (const link of values.slice(0, 50)) {
      const processId = `resolve:${requestId}:${randomUUID()}`;
      const runtimeArgs = platform === 'youtube' ? this.toolchain.youtubeJavaScriptRuntimeArgs() : [];
      const cookieArgs = platform === 'bilibili' ? ['--cookies', this.bilibiliSession.cookiesPath] : [];
      const result = await this.runner.run({
        id: processId,
        executable: this.toolchain.ytdlpPath,
        args: ['--dump-single-json', '--skip-download', '--no-playlist', '--no-warnings', ...runtimeArgs, ...cookieArgs, link]
      });
      if (result.code === 0) videos.push(...parseJsonLines(result.stdout, platform));
    }
    if (!videos.length) throw new Error('链接解析失败，请确认链接有效且内容可公开访问。');
    return videos;
  }

  cancel(requestId) {
    this.cancelledRequests.add(requestId);
    this.bilibiliControllers.get(requestId)?.abort();
    return this.runner.cancel(`search:${requestId}`) || this.bilibiliControllers.has(requestId);
  }
}

module.exports = { BilibiliSearchError, SearchService, isBilibiliBlockedText, normalizeVideo, parseJsonLines };
