const fs = require('node:fs');
const path = require('node:path');
const { randomUUID } = require('node:crypto');

const NETSCAPE_HEADER = '# Netscape HTTP Cookie File';

function parseCookieRows(content) {
  return String(content || '')
    .split(/\r?\n/)
    .map((line) => line.startsWith('#HttpOnly_') ? line.slice('#HttpOnly_'.length) : line)
    .filter((line) => line && !line.startsWith('#'))
    .map((line) => line.split('\t'))
    .filter((parts) => parts.length >= 7)
    .map((parts) => ({
      domain: parts[0],
      includeSubdomains: parts[1],
      cookiePath: parts[2],
      secure: parts[3],
      expires: Number(parts[4]) || 0,
      name: parts[5],
      value: parts.slice(6).join('\t')
    }));
}

function isBilibiliDomain(domain) {
  const value = String(domain || '').replace(/^\./, '').toLowerCase();
  return value === 'bilibili.com' || value.endsWith('.bilibili.com');
}

function serializeRows(rows) {
  return `${NETSCAPE_HEADER}\n# Generated locally by TubeCatch. Do not share this file.\n${rows.map((row) => [
    row.domain,
    row.includeSubdomains || 'TRUE',
    row.cookiePath || '/',
    row.secure || 'FALSE',
    String(row.expires || 0),
    row.name,
    row.value
  ].join('\t')).join('\n')}\n`;
}

class BilibiliSession {
  constructor({ userDataPath, store, logger }) {
    this.store = store;
    this.logger = logger;
    this.cookiesPath = path.join(userDataPath, 'bilibili-cookies.txt');
    this.ensurePersistentSession();
  }

  ensurePersistentSession() {
    const existingRows = this.readRows();
    if (existingRows.some((row) => row.name === 'buvid3' && row.value)) {
      this.store.state.settings.bilibiliCookiesPath = this.cookiesPath;
      this.store.save();
      return;
    }
    this.writeAnonymousSession();
  }

  writeAnonymousSession() {
    const expires = Math.floor(Date.now() / 1000) + (365 * 24 * 60 * 60);
    const rows = [{
      domain: '.bilibili.com',
      includeSubdomains: 'TRUE',
      cookiePath: '/',
      secure: 'FALSE',
      expires,
      name: 'buvid3',
      value: `${randomUUID().toUpperCase()}infoc`
    }];
    this.writeRows(rows);
    this.store.state.settings.bilibiliCookiesPath = this.cookiesPath;
    this.store.state.settings.bilibiliCookiesBrowser = null;
    this.store.save();
    this.logger.write('[BilibiliSession] anonymous-session-created cookie=buvid3');
  }

  readRows(filePath = this.cookiesPath) {
    try {
      return parseCookieRows(fs.readFileSync(filePath, 'utf8')).filter((row) => isBilibiliDomain(row.domain));
    } catch {
      return [];
    }
  }

  writeRows(rows) {
    fs.mkdirSync(path.dirname(this.cookiesPath), { recursive: true });
    const temporary = `${this.cookiesPath}.tmp`;
    fs.writeFileSync(temporary, serializeRows(rows), { mode: 0o600 });
    fs.renameSync(temporary, this.cookiesPath);
    try { fs.chmodSync(this.cookiesPath, 0o600); } catch {}
  }

  cookieHeader() {
    const now = Math.floor(Date.now() / 1000);
    return this.readRows()
      .filter((row) => !row.expires || row.expires > now)
      .map((row) => `${row.name}=${row.value}`)
      .join('; ');
  }

  isLoggedIn() {
    return this.readRows().some((row) => row.name === 'SESSDATA' && row.value);
  }

  importFilteredCookies(sourcePath, browser) {
    const rows = this.readRows(sourcePath);
    if (!rows.length) throw new Error('没有从浏览器读取到 B站 Cookie。');
    if (!rows.some((row) => row.name === 'SESSDATA' && row.value)) {
      throw new Error('浏览器中没有有效的 B站登录状态，请先登录 B站并完全退出浏览器。');
    }
    if (!rows.some((row) => row.name === 'buvid3' && row.value)) {
      rows.push(...this.readRows().filter((row) => row.name === 'buvid3'));
    }
    this.writeRows(rows);
    this.store.state.settings.bilibiliCookiesPath = this.cookiesPath;
    this.store.state.settings.bilibiliCookiesBrowser = browser;
    this.store.save();
    this.logger.write(`[BilibiliSession] login-import-success browser=${browser} cookies=${rows.length}`);
  }

  clearLogin() {
    this.writeAnonymousSession();
    this.logger.write('[BilibiliSession] login-cleared anonymous-session-restored');
  }
}

module.exports = { BilibiliSession, isBilibiliDomain, parseCookieRows, serializeRows };
