const state = {
  appState: null,
  page: 'search',
  platform: 'bilibili',
  results: [],
  selectedVideos: new Set(),
  selectedTasks: new Set(),
  durationFilter: 'all',
  quality: 1080,
  requestId: null,
  searching: false
};

const $ = (selector) => document.querySelector(selector);
const $$ = (selector) => [...document.querySelectorAll(selector)];

function escapeHTML(value) {
  return String(value ?? '').replace(/[&<>'"]/g, (character) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', "'": '&#39;', '"': '&quot;' })[character]);
}

function formatDuration(seconds) {
  if (!seconds) return '未知时长';
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  const remain = seconds % 60;
  return hours ? `${hours}:${String(minutes).padStart(2, '0')}:${String(remain).padStart(2, '0')}` : `${minutes}:${String(remain).padStart(2, '0')}`;
}

function formatDate(value) {
  if (!value) return '未知日期';
  return new Intl.DateTimeFormat('zh-CN', { year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(value));
}

function formatBytes(bytes) {
  if (!bytes) return '计算中';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  let value = bytes;
  let index = 0;
  while (value >= 1024 && index < units.length - 1) { value /= 1024; index += 1; }
  return `${value.toFixed(index > 1 ? 1 : 0)} ${units[index]}`;
}

function visibleResults() {
  return state.results.filter((video) => {
    const value = video.duration || 0;
    if (state.durationFilter === 'all') return true;
    if (!value) return false;
    if (state.durationFilter === 'short') return value < 300;
    if (state.durationFilter === 'medium') return value >= 300 && value < 1200;
    if (state.durationFilter === 'long') return value >= 1200 && value < 3600;
    return value >= 3600;
  });
}

function setPage(page) {
  state.page = page;
  $$('.page').forEach((element) => element.classList.toggle('active', element.id === `${page}Page`));
  $$('.nav-button').forEach((element) => element.classList.toggle('active', element.dataset.page === page));
  if (page === 'downloads') renderDownloads();
}

function setPlatform(platform) {
  if (state.searching) cancelSearch();
  state.platform = platform;
  state.results = [];
  state.selectedVideos.clear();
  $$('.segment[data-platform]').forEach((button) => button.classList.toggle('active', button.dataset.platform === platform));
  $('#subtitleOptionLabel').classList.toggle('hidden', platform !== 'youtube');
  if (platform !== 'youtube') $('#subtitleOption').checked = false;
  $('#linkSectionTitle').textContent = platform === 'bilibili' ? 'B站链接' : 'YouTube 链接';
  $('#keywordInput').value = platform === 'bilibili' ? 'Blender 开源动画' : 'Blender Foundation open movie';
  $('#linksInput').placeholder = platform === 'bilibili' ? '每行粘贴一个 B站视频链接' : '每行粘贴一个 YouTube 视频链接';
  $('#searchStatus').textContent = `已切换到 ${platform === 'bilibili' ? 'Bilibili' : 'YouTube'}。`;
  $('#searchError').classList.add('hidden');
  renderResults();
  renderAuth();
}

async function startSearch() {
  const keyword = $('#keywordInput').value.trim();
  if (!keyword) return showSearchError('请输入搜索关键词。');
  if (state.searching) await cancelSearch();
  const requestId = crypto.randomUUID();
  state.requestId = requestId;
  state.searching = true;
  state.results = [];
  state.selectedVideos.clear();
  $('#searchButton').textContent = '取消搜索';
  $('#searchProgress').removeAttribute('value');
  $('#searchStatus').textContent = `正在搜索 ${state.platform === 'bilibili' ? 'Bilibili' : 'YouTube'}...`;
  $('#searchError').classList.add('hidden');
  renderResults();
  try {
    const response = await window.tubeCatch.search({ requestId, platform: state.platform, keyword, limit: state.platform === 'bilibili' ? 20 : 50 });
    if (state.requestId !== requestId) return;
    if (!response?.ok) throw new Error(response?.error || '搜索失败，请稍后重试。');
    state.results = response.data;
    state.selectedVideos = new Set(response.data.map((video) => video.id));
    $('#searchStatus').textContent = `已载入 ${response.data.length} 条真实${state.platform === 'bilibili' ? ' Bilibili' : ' YouTube'} 视频结果。`;
  } catch (error) {
    if (state.requestId === requestId) showSearchError(error.message || '搜索失败。');
  } finally {
    if (state.requestId === requestId) {
      state.searching = false;
      $('#searchButton').textContent = '⌕ 搜索';
      $('#searchProgress').value = 0;
      renderResults();
    }
  }
}

async function cancelSearch() {
  if (!state.requestId) return;
  const previous = state.requestId;
  state.requestId = crypto.randomUUID();
  state.searching = false;
  await window.tubeCatch.cancelSearch(previous);
  $('#searchButton').textContent = '⌕ 搜索';
  $('#searchProgress').value = 0;
  $('#searchStatus').textContent = '搜索已取消。';
}

async function resolveLinks() {
  const links = $('#linksInput').value.trim();
  if (!links) return showSearchError('请先粘贴视频链接。');
  const requestId = crypto.randomUUID();
  state.requestId = requestId;
  state.searching = true;
  $('#resolveLinksButton').disabled = true;
  $('#searchProgress').removeAttribute('value');
  $('#searchStatus').textContent = '正在解析视频链接...';
  $('#searchError').classList.add('hidden');
  try {
    const response = await window.tubeCatch.resolveLinks({ requestId, platform: state.platform, links });
    if (state.requestId !== requestId) return;
    if (!response?.ok) throw new Error(response?.error || '链接解析失败。');
    state.results = response.data;
    state.selectedVideos = new Set(response.data.map((video) => video.id));
    $('#searchStatus').textContent = `已解析 ${response.data.length} 个视频。`;
    renderResults();
  } catch (error) {
    if (state.requestId === requestId) showSearchError(error.message || '链接解析失败。');
  } finally {
    if (state.requestId === requestId) {
      state.searching = false;
      $('#resolveLinksButton').disabled = false;
      $('#searchProgress').value = 0;
    }
  }
}

function showSearchError(message) {
  $('#searchError').textContent = message;
  $('#searchError').classList.remove('hidden');
  $('#searchStatus').textContent = '操作未完成。';
}

function renderResults() {
  const results = visibleResults();
  const list = $('#resultsList');
  if (!results.length) {
    list.className = 'results-list empty-state';
    list.textContent = state.searching ? '正在获取真实视频结果...' : '搜索结果会显示在这里。';
  } else {
    list.className = 'results-list';
    list.innerHTML = results.map((video) => `
      <article class="result-item">
        <input class="video-checkbox" type="checkbox" data-video-id="${escapeHTML(video.id)}" ${state.selectedVideos.has(video.id) ? 'checked' : ''}>
        ${video.thumbnail ? `<img class="thumbnail" src="${escapeHTML(video.thumbnail)}" alt="">` : '<div class="thumbnail"></div>'}
        <div class="result-info">
          <div class="result-title">${escapeHTML(video.title)}</div>
          <div class="result-meta"><span>${video.platform === 'bilibili' ? 'Bilibili' : 'YouTube'}</span><span>${escapeHTML(video.channel)}</span><span>${formatDuration(video.duration)}</span><span>${formatDate(video.publishedAt)}</span></div>
          <div class="result-url">${escapeHTML(video.url)}</div>
        </div>
      </article>`).join('');
  }
  const selectedVisible = results.filter((video) => state.selectedVideos.has(video.id)).length;
  $('#selectionSummary').textContent = `已选 ${selectedVisible} / 可选 ${results.length} / 当前显示 ${results.length}`;
  $('#downloadSelectedButton').disabled = selectedVisible === 0;
}

async function enqueueSelected() {
  const videos = state.results.filter((video) => state.selectedVideos.has(video.id));
  if (!videos.length) return;
  try {
    await window.tubeCatch.enqueue({
      videos,
      keyword: $('#keywordInput').value.trim() || 'Links',
      options: {
        exportMP4: true,
        exportMP3: $('#mp3Option').checked,
        quality: String(state.quality),
        subtitles: state.platform === 'youtube' && $('#subtitleOption').checked
      }
    });
    setPage('downloads');
  } catch (error) {
    showSearchError(error.message || '无法加入下载队列。');
  }
}

const STATUS_LABELS = {
  queued: '等待中', preparing: '准备中', downloading: '下载中', postProcessing: '处理中',
  verifyingFinalFile: '验证中', cleaningTempFiles: '清理中', completed: '已完成',
  completedWithWarning: '已完成（警告）', failed: '失败', cancelled: '已取消'
};

function renderDownloads() {
  if (!state.appState) return;
  const tasks = [...state.appState.tasks].sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
  const completed = tasks.filter((task) => task.status === 'completed' || task.status === 'completedWithWarning').length;
  const overall = tasks.length ? tasks.reduce((sum, task) => sum + (task.progress || 0), 0) / tasks.length : 0;
  $('#overallProgress').value = overall;
  $('#overallSummary').textContent = `已完成 ${completed} / ${tasks.length}`;
  $('#taskCount').textContent = tasks.length || '';
  $('#cancelAllButton').disabled = !tasks.some((task) => ['queued', 'preparing', 'downloading', 'postProcessing', 'verifyingFinalFile', 'cleaningTempFiles'].includes(task.status));
  $('#deleteAllButton').disabled = tasks.length === 0;
  const list = $('#downloadsList');
  if (!tasks.length) {
    list.className = 'downloads-list empty-state';
    list.textContent = '还没有下载任务。';
  } else {
    list.className = 'downloads-list';
    list.innerHTML = tasks.map(taskCard).join('');
  }
  state.selectedTasks = new Set([...state.selectedTasks].filter((id) => tasks.some((task) => task.id === id)));
  updateTaskSelectionControls(tasks);
}

function taskCard(task) {
  const active = ['queued', 'preparing', 'downloading', 'postProcessing', 'verifyingFinalFile', 'cleaningTempFiles'].includes(task.status);
  const showProgress = task.status === 'downloading';
  const canRetry = ['failed', 'cancelled', 'completedWithWarning'].includes(task.status);
  const messageClass = task.errorMessage ? 'error' : task.warningMessage ? 'warning' : '';
  const message = task.errorMessage || task.warningMessage || task.statusMessage || '';
  return `<article class="task-card">
    <div class="task-heading">
      <input class="task-checkbox" type="checkbox" data-task-id="${task.id}" ${state.selectedTasks.has(task.id) ? 'checked' : ''}>
      <div><div class="task-title">${escapeHTML(task.title)}</div><div class="task-platform">${task.platform === 'bilibili' ? 'Bilibili' : 'YouTube'}</div></div>
      <span class="status-badge ${task.status}">${STATUS_LABELS[task.status] || task.status}</span>
    </div>
    <div class="task-body">
      <div class="task-message ${messageClass}">${escapeHTML(message)}</div>
      ${showProgress ? `<progress class="task-progress" max="1" value="${task.progress || 0}"></progress>
        <div class="metric-grid"><span>进度：<strong>${Math.round((task.progress || 0) * 100)}%</strong></span><span>速度：<strong>${escapeHTML(task.speed || '计算中')}</strong></span><span>ETA：<strong>${escapeHTML(task.eta || '计算中')}</strong></span><span>大小：<strong>${formatBytes(task.downloadedBytes)} / ${formatBytes(task.totalBytes)}</strong></span></div>` : ''}
      <div class="task-path">□ ${escapeHTML(task.outputFolder)}</div>
      ${task.commandLog ? `<details class="log-details"><summary>下载日志</summary><pre class="log-output">${escapeHTML(task.commandLog.split(/\r?\n/).slice(-80).join('\n'))}</pre></details>` : ''}
      <div class="task-actions">
        <button class="secondary-button open-folder" data-folder="${escapeHTML(task.outputFolder)}">□ 打开文件夹</button>
        ${active ? `<button class="secondary-button cancel-task" data-task-id="${task.id}">⊗ 取消</button>` : ''}
        ${canRetry ? `<button class="secondary-button retry-task" data-task-id="${task.id}">↻ 失败重试</button>` : ''}
        <button class="danger-button delete-task" data-task-id="${task.id}">⌫ 删除记录</button>
      </div>
    </div>
  </article>`;
}

function updateTaskSelectionControls(tasks = state.appState?.tasks || []) {
  const count = state.selectedTasks.size;
  $('#taskSelectionSummary').textContent = `已选 ${count} / ${tasks.length}`;
  $('#clearTaskSelectionButton').disabled = count === 0;
  $('#deleteSelectedButton').disabled = count === 0;
  $('#cancelSelectedButton').disabled = !tasks.some((task) => state.selectedTasks.has(task.id) && ['queued', 'preparing', 'downloading', 'postProcessing', 'verifyingFinalFile', 'cleaningTempFiles'].includes(task.status));
}

function renderHealth() {
  if (!state.appState) return;
  const { health, settings, app } = state.appState;
  $('#appVersion').textContent = `v${app.version} · ${app.architecture}`;
  $('#downloadRoot').textContent = settings.downloadRoot;
  if (!health) {
    $('#sidebarToolState').textContent = '正在检测工具...';
    $('#toolHealth').innerHTML = '<p class="tool-detail">正在检测内置工具...</p>';
    return;
  }
  const tools = [
    { name: 'yt-dlp', value: health.ytdlp },
    { name: 'FFmpeg', value: health.ffmpeg },
    { name: 'Deno runtime', value: health.deno }
  ];
  const allAvailable = tools.every((tool) => tool.value?.available);
  $('#sidebarToolState').textContent = allAvailable ? '内置工具可用' : '工具缺失';
  $('#toolHealth').innerHTML = tools.map((tool) => `
    <div class="tool-item"><span class="tool-dot ${tool.value?.available ? 'ok' : 'bad'}">${tool.value?.available ? '●' : '×'}</span><div><div class="tool-name">${tool.name}：${tool.value?.available ? '内置版本可用' : '未找到'}</div><div class="tool-detail">${escapeHTML(tool.value?.path || '-')}<br>${escapeHTML(tool.value?.version || tool.value?.error || '未找到')}</div></div></div>`).join('');
}

function renderAuth() {
  if (!state.appState) return;
  const isBilibili = state.platform === 'bilibili';
  const loggedIn = isBilibili ? state.appState.settings.bilibiliLoggedIn : state.appState.settings.youtubeLoggedIn;
  const browser = isBilibili ? state.appState.settings.bilibiliCookiesBrowser : state.appState.settings.youtubeCookiesBrowser;
  const platformName = isBilibili ? 'B站' : 'YouTube';
  $('#authTitle').textContent = loggedIn ? `${platformName} 已登录` : isBilibili ? 'B站匿名稳定会话' : 'YouTube 匿名模式';
  $('#authDescription').textContent = loggedIn
    ? `已从 ${browser || '浏览器'} 导入本机登录状态。`
    : isBilibili
      ? '已使用持久匿名设备会话；登录可进一步改善部分受限请求。'
      : '遇到人机验证时，可从本机已登录浏览器导入登录状态。';
  $('#loginPlatformButton').textContent = loggedIn ? '更新登录' : `登录 ${platformName}`;
  $('#logoutPlatformButton').classList.toggle('hidden', !loggedIn);
}

function applyState(nextState) {
  state.appState = nextState;
  renderHealth();
  renderAuth();
  renderDownloads();
}

function bindEvents() {
  $$('.nav-button').forEach((button) => button.addEventListener('click', () => setPage(button.dataset.page)));
  $$('.segment[data-platform]').forEach((button) => button.addEventListener('click', () => setPlatform(button.dataset.platform)));
  $('#showDownloadsButton').addEventListener('click', () => setPage('downloads'));
  $('#searchButton').addEventListener('click', () => state.searching ? cancelSearch() : startSearch());
  $('#keywordInput').addEventListener('keydown', (event) => { if (event.key === 'Enter') startSearch(); });
  $('#toggleLinksButton').addEventListener('click', () => $('#linksPanel').classList.toggle('hidden'));
  $('#resolveLinksButton').addEventListener('click', resolveLinks);
  $$('.filter-button').forEach((button) => button.addEventListener('click', () => {
    state.durationFilter = button.dataset.filter;
    $$('.filter-button').forEach((item) => item.classList.toggle('active', item === button));
    renderResults();
  }));
  $$('.quality-button').forEach((button) => button.addEventListener('click', () => {
    state.quality = Number(button.dataset.quality);
    $$('.quality-button').forEach((item) => item.classList.toggle('active', item === button));
  }));
  $('#selectAllButton').addEventListener('click', () => { visibleResults().forEach((video) => state.selectedVideos.add(video.id)); renderResults(); });
  $('#invertSelectionButton').addEventListener('click', () => { visibleResults().forEach((video) => state.selectedVideos.has(video.id) ? state.selectedVideos.delete(video.id) : state.selectedVideos.add(video.id)); renderResults(); });
  $('#downloadSelectedButton').addEventListener('click', enqueueSelected);
  $('#resultsList').addEventListener('change', (event) => {
    if (!event.target.classList.contains('video-checkbox')) return;
    event.target.checked ? state.selectedVideos.add(event.target.dataset.videoId) : state.selectedVideos.delete(event.target.dataset.videoId);
    renderResults();
  });

  $('#downloadsList').addEventListener('change', (event) => {
    if (!event.target.classList.contains('task-checkbox')) return;
    event.target.checked ? state.selectedTasks.add(event.target.dataset.taskId) : state.selectedTasks.delete(event.target.dataset.taskId);
    updateTaskSelectionControls();
  });
  $('#downloadsList').addEventListener('click', async (event) => {
    const button = event.target.closest('button');
    if (!button) return;
    if (button.classList.contains('open-folder')) await window.tubeCatch.openFolder(button.dataset.folder);
    if (button.classList.contains('cancel-task')) await window.tubeCatch.cancelTask(button.dataset.taskId);
    if (button.classList.contains('retry-task')) await window.tubeCatch.retryTask(button.dataset.taskId);
    if (button.classList.contains('delete-task') && confirm('只删除这条下载记录，不删除本地文件。继续吗？')) await window.tubeCatch.deleteTasks([button.dataset.taskId]);
  });
  $('#cancelAllButton').addEventListener('click', () => window.tubeCatch.cancelAll());
  $('#deleteAllButton').addEventListener('click', () => { if (confirm('删除全部下载记录？本地文件不会被删除。')) window.tubeCatch.deleteTasks(state.appState.tasks.map((task) => task.id)); });
  $('#selectAllTasksButton').addEventListener('click', () => { state.appState.tasks.forEach((task) => state.selectedTasks.add(task.id)); renderDownloads(); });
  $('#clearTaskSelectionButton').addEventListener('click', () => { state.selectedTasks.clear(); renderDownloads(); });
  $('#cancelSelectedButton').addEventListener('click', () => state.selectedTasks.forEach((id) => window.tubeCatch.cancelTask(id)));
  $('#deleteSelectedButton').addEventListener('click', () => { if (confirm('删除选中的下载记录？本地文件不会被删除。')) window.tubeCatch.deleteTasks([...state.selectedTasks]); });
  $('#refreshToolsButton').addEventListener('click', () => window.tubeCatch.refreshHealth());
  $('#changeRootButton').addEventListener('click', () => window.tubeCatch.chooseDownloadRoot());
  $('#resetRootButton').addEventListener('click', () => window.tubeCatch.resetDownloadRoot());

  const openLogin = () => {
    const platformName = state.platform === 'bilibili' ? 'B站' : 'YouTube';
    $('#loginModalTitle').textContent = `登录 ${platformName}`;
    $('#loginModalDescription').textContent = `从本机已登录的浏览器读取 ${platformName} 登录状态。`;
    $('#browserSelectLabel').textContent = `选择已登录 ${platformName} 的浏览器`;
    $('#loginPrivacyNote').textContent = `TubeCatch 不接收账号密码。只保留 ${platformName} 相关 Cookie，且仅保存在这台电脑。`;
    $('#loginModal').classList.remove('hidden');
    $('#loginStatus').className = 'modal-status';
    $('#loginStatus').textContent = '导入前请保存工作并完全退出所选浏览器。';
  };
  const closeLogin = () => $('#loginModal').classList.add('hidden');
  $('#loginPlatformButton').addEventListener('click', openLogin);
  $('#closeLoginModal').addEventListener('click', closeLogin);
  $('#cancelLoginButton').addEventListener('click', closeLogin);
  $('#logoutPlatformButton').addEventListener('click', () => state.platform === 'bilibili' ? window.tubeCatch.clearBilibiliCookies() : window.tubeCatch.clearCookies());
  $('#importCookiesButton').addEventListener('click', async () => {
    const button = $('#importCookiesButton');
    button.disabled = true;
    $('#loginStatus').className = 'modal-status';
    $('#loginStatus').textContent = '正在读取浏览器登录状态...';
    try {
      if (state.platform === 'bilibili') {
        await window.tubeCatch.importBilibiliBrowserCookies($('#browserSelect').value);
      } else {
        await window.tubeCatch.importBrowserCookies($('#browserSelect').value);
      }
      $('#loginStatus').className = 'modal-status success';
      $('#loginStatus').textContent = '登录状态已导入，只保存在本机。';
      setTimeout(closeLogin, 700);
    } catch (error) {
      $('#loginStatus').className = 'modal-status error';
      $('#loginStatus').textContent = error.message || '导入失败。';
    } finally { button.disabled = false; }
  });
}

document.addEventListener('DOMContentLoaded', async () => {
  bindEvents();
  window.tubeCatch.onState(applyState);
  applyState(await window.tubeCatch.getInitialState());
  setPlatform('bilibili');
});
