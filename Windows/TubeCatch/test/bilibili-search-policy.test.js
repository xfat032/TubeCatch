const test = require('node:test');
const assert = require('node:assert/strict');
const { BilibiliSearchPolicy } = require('../src/main/bilibili-search-policy');

test('Bilibili search cache expires after its TTL', () => {
  let now = 10_000;
  const policy = new BilibiliSearchPolicy({ now: () => now, cacheTTL: 1_000 });
  const results = [{ id: 'BV1' }];

  policy.remember(' 测试 ', results);
  assert.equal(policy.cached('测试'), results);
  now += 1_000;
  assert.equal(policy.cached('测试'), null);
});

test('Bilibili searches are serialized with a minimum request interval', async () => {
  let now = 10_000;
  const waits = [];
  const policy = new BilibiliSearchPolicy({
    now: () => now,
    minimumInterval: 2_500,
    sleep: async (milliseconds) => {
      waits.push(milliseconds);
      now += milliseconds;
    }
  });

  const order = [];
  await Promise.all([
    policy.runSerialized(async () => order.push('first')),
    policy.runSerialized(async () => order.push('second'))
  ]);

  assert.deepEqual(order, ['first', 'second']);
  assert.deepEqual(waits, [2_500]);
});

test('Bilibili 412 cooldown escalates from 5 to 15 to 30 minutes', () => {
  let now = 1_000;
  const snapshots = [];
  const policy = new BilibiliSearchPolicy({
    now: () => now,
    onStateChange: (state) => snapshots.push(state)
  });

  assert.equal(policy.markBlocked(), 5 * 60 * 1_000);
  assert.throws(() => policy.assertAvailable(), /暂停搜索约 5 分钟/);
  now = policy.cooldownUntil + 1;
  assert.equal(policy.markBlocked(), 15 * 60 * 1_000);
  now = policy.cooldownUntil + 1;
  assert.equal(policy.markBlocked(), 30 * 60 * 1_000);
  now = policy.cooldownUntil + 1;
  assert.equal(policy.markBlocked(), 30 * 60 * 1_000);
  assert.equal(snapshots.at(-1).blockCount, 3);

  policy.markSuccess();
  assert.deepEqual(policy.snapshot(), { cooldownUntil: 0, blockCount: 0 });
});
