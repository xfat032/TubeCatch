const path = require('node:path');

const INVALID_FILENAME = /[<>:"/\\|?*\u0000-\u001f]/g;
const TERMINAL_STATUSES = new Set(['completed', 'completedWithWarning', 'failed', 'cancelled']);

function sanitizeFilename(value, maxLength = 120) {
  const normalized = String(value || '未命名视频')
    .normalize('NFKC')
    .replace(INVALID_FILENAME, ' ')
    .replace(/[. ]+$/g, '')
    .replace(/\s+/g, ' ')
    .trim();
  const safe = normalized || '未命名视频';
  return Array.from(safe).slice(0, maxLength).join('').replace(/[. ]+$/g, '') || '未命名视频';
}

function shortVideoId(id, url) {
  const raw = String(id || '').replace(/^(youtube|bilibili)-/i, '');
  if (raw) return sanitizeFilename(raw, 16);
  try {
    const parsed = new URL(url);
    return sanitizeFilename(parsed.searchParams.get('v') || path.basename(parsed.pathname), 16);
  } catch {
    return 'video';
  }
}

function taskFolderName(task) {
  return `${sanitizeFilename(task.title)}_${shortVideoId(task.videoId, task.url)}`;
}

function parseProgressLine(line) {
  const marker = 'TUBECATCH_PROGRESS:';
  const index = line.indexOf(marker);
  if (index < 0) return null;
  try {
    const payload = JSON.parse(line.slice(index + marker.length));
    const percent = Number.parseFloat(String(payload.percent || '').replace('%', '').trim());
    return {
      percent: Number.isFinite(percent) ? Math.max(0, Math.min(percent / 100, 1)) : 0,
      speed: String(payload.speed || '').trim() || '计算中',
      eta: String(payload.eta || '').trim() || '计算中',
      downloaded: Number(payload.downloaded) || 0,
      total: Number(payload.total) || Number(payload.totalEstimate) || 0,
      filename: String(payload.filename || '').trim()
    };
  } catch {
    return null;
  }
}

function classifyError(stderr, exitCode) {
  const value = String(stderr || '');
  const lower = value.toLowerCase();
  if (exitCode === null || lower.includes('user cancelled') || lower.includes('cancelled')) {
    return { category: 'cancelled', message: '用户已取消。' };
  }
  if (lower.includes('unable to rename file') || /\.part[^\n]*no such file/i.test(value)) {
    return { category: 'fragment', message: '下载临时文件丢失，视频分流未完成，导致合并失败。' };
  }
  if (lower.includes('sign in to confirm') || lower.includes('not a bot') || lower.includes('captcha') || lower.includes('http error 403') || lower.includes('http error 429') || lower.includes('geo-restricted') || lower.includes('login required')) {
    return { category: 'platform', message: '平台限制：可能需要登录、触发风控、地区限制或请求过于频繁。' };
  }
  if (lower.includes('requested format is not available') || lower.includes('only images are available')) {
    return { category: 'platform', message: '平台没有返回可下载的视频格式，请更新 yt-dlp、登录后重试或更换视频。' };
  }
  if (lower.includes('unable to connect to proxy') || lower.includes('tunnel connection failed')) {
    return { category: 'network', message: '网络代理连接失败，请检查 Windows 代理或 VPN 设置。' };
  }
  if (lower.includes('timed out') || lower.includes('name or service not known') || lower.includes('temporary failure in name resolution') || lower.includes('certificate verify failed') || lower.includes('connection reset') || lower.includes('network is unreachable')) {
    return { category: 'network', message: '网络错误：连接超时、DNS/TLS 失败或网络已断开。' };
  }
  if (lower.includes('permission denied') || lower.includes('access is denied') || lower.includes('read-only file system')) {
    return { category: 'permission', message: '文件权限错误：下载目录不可写或文件被其他程序占用。' };
  }
  if (lower.includes('ffmpeg') && (lower.includes('error') || lower.includes('failed'))) {
    return { category: 'ffmpeg', message: 'FFmpeg 后处理失败：音视频合并或 MP3 导出未完成。' };
  }
  if (lower.includes('yt-dlp') && lower.includes('not found')) {
    return { category: 'dependency', message: '依赖缺失：未找到 yt-dlp。' };
  }
  return { category: 'unknown', message: `下载失败（退出码 ${exitCode ?? '-'}），请展开日志查看原因。` };
}

function isTerminalStatus(status) {
  return TERMINAL_STATUSES.has(status);
}

module.exports = {
  classifyError,
  isTerminalStatus,
  parseProgressLine,
  sanitizeFilename,
  shortVideoId,
  taskFolderName
};
