const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { BilibiliSession, parseCookieRows, serializeRows } = require('../src/main/bilibili-session');

function testContext() {
  const userDataPath = fs.mkdtempSync(path.join(os.tmpdir(), 'tubecatch-bilibili-'));
  const store = { state: { settings: {} }, save() {} };
  const logger = { write() {} };
  return { userDataPath, store, logger };
}

test('Netscape parser retains HttpOnly Bilibili cookies', () => {
  const rows = parseCookieRows([
    '# Netscape HTTP Cookie File',
    '#HttpOnly_.bilibili.com\tTRUE\t/\tTRUE\t0\tSESSDATA\tsecret',
    '.bilibili.com\tTRUE\t/\tFALSE\t0\tbuvid3\tdevice'
  ].join('\n'));

  assert.deepEqual(rows.map((row) => row.name), ['SESSDATA', 'buvid3']);
});

test('anonymous Bilibili session persists the same device cookie', (t) => {
  const context = testContext();
  t.after(() => fs.rmSync(context.userDataPath, { recursive: true, force: true }));

  const first = new BilibiliSession(context);
  const firstHeader = first.cookieHeader();
  const second = new BilibiliSession(context);

  assert.match(firstHeader, /buvid3=/);
  assert.equal(second.cookieHeader(), firstHeader);
  assert.equal(second.isLoggedIn(), false);
});

test('browser import stores only Bilibili cookies and requires SESSDATA', (t) => {
  const context = testContext();
  t.after(() => fs.rmSync(context.userDataPath, { recursive: true, force: true }));
  const session = new BilibiliSession(context);
  const sourcePath = path.join(context.userDataPath, 'browser.txt');
  fs.writeFileSync(sourcePath, serializeRows([
    { domain: '.google.com', includeSubdomains: 'TRUE', cookiePath: '/', secure: 'TRUE', expires: 0, name: 'SID', value: 'google-secret' },
    { domain: '.bilibili.com', includeSubdomains: 'TRUE', cookiePath: '/', secure: 'TRUE', expires: 0, name: 'SESSDATA', value: 'bili-secret' },
    { domain: '.bilibili.com', includeSubdomains: 'TRUE', cookiePath: '/', secure: 'FALSE', expires: 0, name: 'buvid3', value: 'device' }
  ]));

  session.importFilteredCookies(sourcePath, 'chrome');
  const stored = fs.readFileSync(session.cookiesPath, 'utf8');
  assert.match(stored, /SESSDATA/);
  assert.match(stored, /buvid3/);
  assert.doesNotMatch(stored, /google-secret/);
  assert.equal(session.isLoggedIn(), true);

  fs.writeFileSync(sourcePath, serializeRows([
    { domain: '.bilibili.com', includeSubdomains: 'TRUE', cookiePath: '/', secure: 'FALSE', expires: 0, name: 'buvid3', value: 'device' }
  ]));
  assert.throws(() => session.importFilteredCookies(sourcePath, 'chrome'), /没有有效的 B站登录状态/);
});
