class BilibiliSearchPolicy {
  constructor({
    now = () => Date.now(),
    sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds)),
    cacheTTL = 10 * 60 * 1000,
    minimumInterval = 2500,
    cooldownDurations = [5, 15, 30].map((minutes) => minutes * 60 * 1000),
    persistedState = {},
    onStateChange = () => {}
  } = {}) {
    this.now = now;
    this.sleep = sleep;
    this.cacheTTL = cacheTTL;
    this.minimumInterval = minimumInterval;
    this.cooldownDurations = cooldownDurations;
    this.cooldownUntil = Number(persistedState.cooldownUntil) || 0;
    this.blockCount = Number(persistedState.blockCount) || 0;
    this.onStateChange = onStateChange;
    this.lastRequestAt = 0;
    this.cache = new Map();
    this.queue = Promise.resolve();
  }

  cacheKey(keyword) {
    return String(keyword || '').trim().toLocaleLowerCase('zh-CN');
  }

  cached(keyword) {
    const key = this.cacheKey(keyword);
    const entry = this.cache.get(key);
    if (!entry) return null;
    if (this.now() - entry.createdAt >= this.cacheTTL) {
      this.cache.delete(key);
      return null;
    }
    return entry.results;
  }

  remember(keyword, results) {
    this.cache.set(this.cacheKey(keyword), { createdAt: this.now(), results });
  }

  remainingCooldownMilliseconds() {
    return Math.max(0, this.cooldownUntil - this.now());
  }

  assertAvailable() {
    const remaining = this.remainingCooldownMilliseconds();
    if (remaining <= 0) return;
    const minutes = Math.max(1, Math.ceil(remaining / 60000));
    const error = new Error(`B站暂时限制搜索请求，已暂停搜索约 ${minutes} 分钟。已有视频链接仍可尝试解析。`);
    error.code = 'BILIBILI_COOLDOWN';
    error.cooldownUntil = this.cooldownUntil;
    throw error;
  }

  runSerialized(work) {
    const run = this.queue.then(async () => {
      this.assertAvailable();
      const wait = Math.max(0, this.minimumInterval - (this.now() - this.lastRequestAt));
      if (wait > 0) await this.sleep(wait);
      this.assertAvailable();
      this.lastRequestAt = this.now();
      return work();
    });
    this.queue = run.catch(() => {});
    return run;
  }

  markBlocked() {
    this.blockCount = Math.min(this.blockCount + 1, this.cooldownDurations.length);
    const duration = this.cooldownDurations[Math.max(0, this.blockCount - 1)];
    this.cooldownUntil = this.now() + duration;
    this.onStateChange(this.snapshot());
    return duration;
  }

  markSuccess() {
    if (!this.blockCount && !this.cooldownUntil) return;
    this.blockCount = 0;
    this.cooldownUntil = 0;
    this.onStateChange(this.snapshot());
  }

  snapshot() {
    return { cooldownUntil: this.cooldownUntil, blockCount: this.blockCount };
  }
}

module.exports = { BilibiliSearchPolicy };
