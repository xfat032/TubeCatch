const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { app, BrowserWindow, dialog, ipcMain, shell } = require('electron');
const { Logger } = require('./logger');
const { StateStore } = require('./state-store');
const { Toolchain } = require('./toolchain');
const { ProcessRunner } = require('./process-runner');
const { SearchService } = require('./search-service');
const { DownloadManager, ensureWritable, statNonEmpty } = require('./download-manager');
const { BilibiliSession } = require('./bilibili-session');

let mainWindow;
let logger;
let store;
let runner;
let toolchain;
let searchService;
let downloadManager;
let bilibiliSession;
let health = null;

function stateSnapshot() {
  let downloadRootWritable = false;
  try {
    ensureWritable(store.state.settings.downloadRoot);
    downloadRootWritable = true;
  } catch {}
  return {
    app: {
      version: app.getVersion(),
      platform: `${os.type()} ${os.release()}`,
      architecture: os.arch()
    },
    health,
    settings: {
      ...store.state.settings,
      downloadRootWritable,
      youtubeLoggedIn: Boolean(store.state.settings.youtubeCookiesPath && statNonEmpty(store.state.settings.youtubeCookiesPath)),
      bilibiliLoggedIn: bilibiliSession?.isLoggedIn() || false
    },
    tasks: store.state.tasks
  };
}

function broadcast() {
  if (mainWindow && !mainWindow.isDestroyed()) mainWindow.webContents.send('state:changed', stateSnapshot());
}

async function refreshHealth() {
  health = await toolchain.health();
  broadcast();
  return health;
}

function createWindow() {
  mainWindow = new BrowserWindow({
    title: 'TubeCatch',
    width: 1360,
    height: 900,
    minWidth: 1020,
    minHeight: 680,
    backgroundColor: '#171d20',
    show: false,
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true
    }
  });
  mainWindow.loadFile(path.join(__dirname, '..', 'renderer', 'index.html'));
  mainWindow.once('ready-to-show', () => mainWindow.show());
}

function registerIPC() {
  ipcMain.handle('app:get-initial-state', async () => stateSnapshot());
  ipcMain.handle('tools:refresh', refreshHealth);
  ipcMain.handle('search:start', async (_event, request) => {
    try {
      return { ok: true, data: await searchService.search(request) };
    } catch (error) {
      logger.write(`[Search] user-facing-error requestId=${request?.requestId || '-'} code=${error.code || '-'} message=${error.message}`);
      return { ok: false, error: error.message || '搜索失败，请稍后重试。', code: error.code || 'SEARCH_FAILED' };
    }
  });
  ipcMain.handle('search:cancel', (_event, requestId) => searchService.cancel(requestId));
  ipcMain.handle('search:resolve-links', async (_event, request) => {
    try {
      return { ok: true, data: await searchService.resolveLinks(request) };
    } catch (error) {
      logger.write(`[Resolve] user-facing-error requestId=${request?.requestId || '-'} message=${error.message}`);
      return { ok: false, error: '链接解析失败，请确认链接有效且内容可以公开访问。', code: 'RESOLVE_FAILED' };
    }
  });
  ipcMain.handle('downloads:enqueue', (_event, payload) => downloadManager.enqueue(payload));
  ipcMain.handle('downloads:cancel', (_event, taskId) => downloadManager.cancel(taskId));
  ipcMain.handle('downloads:cancel-all', () => downloadManager.cancelAll());
  ipcMain.handle('downloads:delete', (_event, taskIds) => downloadManager.deleteTasks(taskIds));
  ipcMain.handle('downloads:retry', (_event, taskId) => downloadManager.retry(taskId));

  ipcMain.handle('settings:choose-download-root', async () => {
    const result = await dialog.showOpenDialog(mainWindow, {
      title: '选择默认下载文件夹',
      defaultPath: store.state.settings.downloadRoot,
      properties: ['openDirectory', 'createDirectory']
    });
    if (result.canceled || !result.filePaths[0]) return null;
    ensureWritable(result.filePaths[0]);
    store.state.settings.downloadRoot = result.filePaths[0];
    store.save();
    broadcast();
    return result.filePaths[0];
  });

  ipcMain.handle('settings:reset-download-root', () => {
    store.state.settings.downloadRoot = path.join(os.homedir(), 'Downloads', 'TubeCatchDownloads');
    ensureWritable(store.state.settings.downloadRoot);
    store.save();
    broadcast();
    return store.state.settings.downloadRoot;
  });

  ipcMain.handle('shell:open-folder', async (_event, folderPath) => {
    const target = folderPath || store.state.settings.downloadRoot;
    ensureWritable(target);
    const error = await shell.openPath(target);
    return error || null;
  });

  ipcMain.handle('auth:import-browser-cookies', async (_event, browser) => {
    const supported = new Set(['chrome', 'edge', 'brave', 'firefox']);
    if (!supported.has(browser)) throw new Error('不支持这个浏览器。');
    const cookiesPath = path.join(app.getPath('userData'), 'youtube-cookies.txt');
    const args = [
      '--no-update', '--cookies-from-browser', browser, '--cookies', cookiesPath,
      '--skip-download', '--no-playlist', '--no-warnings', ...toolchain.youtubeJavaScriptRuntimeArgs(),
      'https://www.youtube.com/watch?v=jNQXAC9IVRw'
    ];
    logger.write(`[YouTubeAuth] import-start browser=${browser}`);
    const result = await runner.run({
      id: 'auth:browser-cookies',
      executable: toolchain.ytdlpPath,
      args
    });
    let valid = false;
    if (statNonEmpty(cookiesPath)) {
      const sample = fs.readFileSync(cookiesPath, 'utf8');
      valid = /(^|\n)[^#\n]*\.?youtube\.com\s/im.test(sample) || sample.includes('.google.com');
    }
    if (!valid) {
      logger.write(`[YouTubeAuth] import-failed browser=${browser} exitCode=${result.code}`);
      throw new Error(`未能读取 ${browser} 的 YouTube 登录状态。请先在该浏览器登录 YouTube，完全退出浏览器后重试。`);
    }
    store.state.settings.youtubeCookiesPath = cookiesPath;
    store.state.settings.youtubeCookiesBrowser = browser;
    store.save();
    logger.write(`[YouTubeAuth] import-success browser=${browser} cookiePath=[redacted]`);
    broadcast();
    return true;
  });

  ipcMain.handle('auth:clear-cookies', () => {
    const cookiesPath = store.state.settings.youtubeCookiesPath;
    if (cookiesPath) fs.rmSync(cookiesPath, { force: true });
    store.state.settings.youtubeCookiesPath = null;
    store.state.settings.youtubeCookiesBrowser = null;
    store.save();
    logger.write('[YouTubeAuth] cleared');
    broadcast();
    return true;
  });

  ipcMain.handle('auth:import-bilibili-cookies', async (_event, browser) => {
    const supported = new Set(['chrome', 'edge', 'brave', 'firefox']);
    if (!supported.has(browser)) throw new Error('不支持这个浏览器。');
    const temporaryPath = path.join(app.getPath('userData'), 'bilibili-browser-cookies.tmp.txt');
    fs.rmSync(temporaryPath, { force: true });
    const args = [
      '--no-update', '--cookies-from-browser', browser, '--cookies', temporaryPath,
      '--skip-download', '--no-playlist', '--no-warnings',
      'https://www.bilibili.com/video/BV1xx411c7mD'
    ];
    logger.write(`[BilibiliAuth] import-start browser=${browser}`);
    try {
      const result = await runner.run({
        id: 'auth:bilibili-browser-cookies',
        executable: toolchain.ytdlpPath,
        args
      });
      bilibiliSession.importFilteredCookies(temporaryPath, browser);
      logger.write(`[BilibiliAuth] import-success browser=${browser} exitCode=${result.code} cookiePath=[redacted]`);
      broadcast();
      return true;
    } catch (error) {
      logger.write(`[BilibiliAuth] import-failed browser=${browser} error=${error.message}`);
      throw new Error(`未能读取 ${browser} 的 B站登录状态。请先登录 B站，完全退出浏览器后重试。`);
    } finally {
      fs.rmSync(temporaryPath, { force: true });
    }
  });

  ipcMain.handle('auth:clear-bilibili-cookies', () => {
    bilibiliSession.clearLogin();
    broadcast();
    return true;
  });
}

const singleInstance = app.requestSingleInstanceLock();
if (!singleInstance) {
  app.quit();
} else {
  app.on('second-instance', () => {
    if (!mainWindow) return;
    if (mainWindow.isMinimized()) mainWindow.restore();
    mainWindow.focus();
  });

  app.whenReady().then(async () => {
    const userDataPath = app.getPath('userData');
    logger = new Logger(path.join(userDataPath, 'Logs'));
    store = new StateStore(path.join(userDataPath, 'state.json'));
    runner = new ProcessRunner(logger);
    toolchain = new Toolchain({ app, logger });
    bilibiliSession = new BilibiliSession({ userDataPath, store, logger });
    searchService = new SearchService({ toolchain, runner, logger, store, bilibiliSession });
    downloadManager = new DownloadManager({ store, toolchain, runner, logger, userDataPath, broadcast });
    logger.write(`[App] start version=${app.getVersion()} windows=${os.release()} arch=${os.arch()} downloadRoot=${store.state.settings.downloadRoot}`);
    registerIPC();
    createWindow();
    await refreshHealth();
  });
}

app.on('before-quit', () => {
  logger?.write('[App] before-quit cleanup-running-processes');
  runner?.cancelAll();
});

app.on('window-all-closed', () => app.quit());
