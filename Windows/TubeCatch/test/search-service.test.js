const test = require('node:test');
const assert = require('node:assert/strict');
const { SearchService } = require('../src/main/search-service');

function createService() {
  const calls = { runner: 0, fetch: 0 };
  const store = {
    state: { settings: { bilibiliSearchCooldownUntil: 0, bilibiliSearchBlockCount: 0 } },
    save() {}
  };
  const service = new SearchService({
    toolchain: { ytdlpPath: 'yt-dlp', youtubeJavaScriptRuntimeArgs: () => [] },
    runner: {
      async run() { calls.runner += 1; return { code: 0, stdout: '', stderr: '' }; },
      cancel() { return false; }
    },
    logger: { write() {} },
    store,
    bilibiliSession: { cookiesPath: '/tmp/bilibili-cookies.txt', cookieHeader: () => 'buvid3=device' }
  });
  service.bilibiliPolicy.minimumInterval = 0;
  return { calls, service, store };
}

test('HTTP 412 opens the circuit and never invokes yt-dlp fallback', async (t) => {
  const originalFetch = global.fetch;
  t.after(() => { global.fetch = originalFetch; });
  const { calls, service, store } = createService();
  global.fetch = async () => {
    calls.fetch += 1;
    return { status: 412, ok: false };
  };

  await assert.rejects(
    service.search({ requestId: 'blocked-1', platform: 'bilibili', keyword: '测试', limit: 20 }),
    (error) => error.code === 'BILIBILI_COOLDOWN'
  );
  await assert.rejects(
    service.search({ requestId: 'blocked-2', platform: 'bilibili', keyword: '另一个词', limit: 20 }),
    (error) => error.code === 'BILIBILI_COOLDOWN'
  );

  assert.equal(calls.fetch, 1);
  assert.equal(calls.runner, 0);
  assert.ok(store.state.settings.bilibiliSearchCooldownUntil > Date.now());
});

test('same Bilibili keyword is served from the ten-minute cache', async (t) => {
  const originalFetch = global.fetch;
  t.after(() => { global.fetch = originalFetch; });
  const { calls, service } = createService();
  global.fetch = async () => {
    calls.fetch += 1;
    return {
      status: 200,
      ok: true,
      async json() {
        return { code: 0, data: { result: [{ bvid: 'BV1TEST', title: '测试视频' }] } };
      }
    };
  };

  const first = await service.search({ requestId: 'cache-1', platform: 'bilibili', keyword: '缓存测试', limit: 20 });
  const second = await service.search({ requestId: 'cache-2', platform: 'bilibili', keyword: '缓存测试', limit: 20 });

  assert.equal(calls.fetch, 1);
  assert.deepEqual(second, first);
});
