const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { classifyError, parseProgressLine, sanitizeFilename, taskFolderName } = require('./core');

const ACTIVE_STATUSES = new Set(['preparing', 'downloading', 'postProcessing', 'verifyingFinalFile', 'cleaningTempFiles']);

function ensureWritable(directory) {
  fs.mkdirSync(directory, { recursive: true });
  fs.accessSync(directory, fs.constants.W_OK);
}

function statNonEmpty(filePath) {
  try {
    return fs.statSync(filePath).isFile() && fs.statSync(filePath).size > 0;
  } catch {
    return false;
  }
}

function tailLines(value, count = 50) {
  return String(value || '').split(/\r?\n/).filter(Boolean).slice(-count).join('\n');
}

class DownloadManager {
  constructor({ store, toolchain, runner, logger, userDataPath, broadcast }) {
    this.store = store;
    this.toolchain = toolchain;
    this.runner = runner;
    this.logger = logger;
    this.broadcast = broadcast;
    this.tempRoot = path.join(userDataPath, 'Temp');
    this.active = new Set();
    this.cancelled = new Set();
    this.maxConcurrent = 3;
    this.normalizeRestoredTasks();
  }

  normalizeRestoredTasks() {
    const now = new Date().toISOString();
    for (const task of this.store.state.tasks) {
      if (ACTIVE_STATUSES.has(task.status) || task.status === 'queued') {
        task.status = 'cancelled';
        task.statusMessage = '上次退出时任务尚未结束，已停止。';
        task.completedAt = now;
      }
    }
    this.sortAndSave();
  }

  enqueue({ videos, keyword, options }) {
    const root = this.store.state.settings.downloadRoot;
    ensureWritable(root);
    const created = [];
    for (const video of videos) {
      const task = {
        id: randomUUID(),
        videoId: video.videoId,
        platform: video.platform,
        title: video.title,
        url: video.url,
        keyword: String(keyword || 'Links'),
        options: {
          exportMP4: options?.exportMP4 !== false,
          exportMP3: Boolean(options?.exportMP3),
          quality: options?.quality === '720' ? 720 : 1080,
          subtitles: video.platform === 'youtube' && Boolean(options?.subtitles)
        },
        status: 'queued',
        progress: 0,
        speed: '',
        eta: '',
        downloadedBytes: 0,
        totalBytes: 0,
        statusMessage: '等待下载...',
        errorMessage: null,
        warningMessage: null,
        commandLog: '',
        createdAt: new Date().toISOString(),
        startedAt: null,
        completedAt: null,
        lastOutputAt: null
      };
      const platformFolder = video.platform === 'bilibili' ? 'Bilibili' : 'YouTube';
      task.outputFolder = path.join(root, platformFolder, sanitizeFilename(task.keyword, 80), taskFolderName(task));
      task.baseFileName = sanitizeFilename(task.title);
      created.push(task);
      this.store.state.tasks.push(task);
    }
    this.sortAndSave();
    this.schedule();
    return created.map((task) => task.id);
  }

  schedule() {
    while (this.active.size < this.maxConcurrent) {
      const next = [...this.store.state.tasks]
        .sort((a, b) => new Date(a.createdAt) - new Date(b.createdAt))
        .find((task) => task.status === 'queued' && !this.active.has(task.id));
      if (!next) break;
      this.active.add(next.id);
      this.runTask(next).finally(() => {
        this.active.delete(next.id);
        this.sortAndSave();
        this.schedule();
      });
    }
  }

  async runTask(task) {
    const tempPath = path.join(this.tempRoot, task.id);
    try {
      ensureWritable(task.outputFolder);
      ensureWritable(tempPath);
    } catch (error) {
      return this.fail(task, { category: 'permission', message: `文件权限错误：无法创建或写入下载目录。${error.message}` }, error.message);
    }

    task.status = 'preparing';
    task.startedAt ||= new Date().toISOString();
    task.statusMessage = '正在获取视频信息...';
    task.errorMessage = null;
    task.warningMessage = null;
    task.progress = 0;
    this.persist();

    const args = this.videoArguments(task, tempPath);
    task.commandLog = `${this.toolchain.ytdlpPath} ${this.runner.redactedArgs(args).map((value) => JSON.stringify(value)).join(' ')}\n`;
    this.logger.write(`[Download] start taskId=${task.id} platform=${task.platform} outputFolder=${task.outputFolder}`);
    this.logger.write(`[Path] outputHome=${task.outputFolder}`);
    this.logger.write(`[Path] outputTemplate=${task.baseFileName}.%(ext)s`);
    this.logger.write(`[Path] tempPath=${tempPath}`);
    this.logger.write('[Path] usingAbsoluteOutputTemplate=false');

    let lineBuffer = '';
    let stderr = '';
    let lastOutputTime = Date.now();
    const watchdog = setInterval(() => {
      const quietSeconds = Math.floor((Date.now() - lastOutputTime) / 1000);
      if (quietSeconds >= 60 && ACTIVE_STATUSES.has(task.status)) {
        task.warningMessage = '60 秒没有收到下载工具输出，网络、VPN 或平台可能暂时卡住。';
        this.logger.write(`[Download] stalled taskId=${task.id} quietSeconds=${quietSeconds}`);
        this.persist();
      } else if (task.status === 'preparing' && Date.now() - new Date(task.startedAt).getTime() >= 15000) {
        task.statusMessage = '仍在获取下载信息，可能受网络或平台限制影响。';
        this.persist();
      }
    }, 5000);

    try {
      const result = await this.runner.run({
        id: `download:${task.id}`,
        executable: this.toolchain.ytdlpPath,
        args,
        cwd: task.outputFolder,
        onStdout: (chunk) => {
          lastOutputTime = Date.now();
          task.lastOutputAt = new Date().toISOString();
          lineBuffer += chunk;
          const lines = lineBuffer.split(/\r?\n/);
          lineBuffer = lines.pop() || '';
          for (const line of lines) this.consumeDownloadLine(task, line);
          task.commandLog += chunk;
          this.persist(false);
        },
        onStderr: (chunk) => {
          lastOutputTime = Date.now();
          task.lastOutputAt = new Date().toISOString();
          stderr += chunk;
          task.commandLog += chunk;
          this.persist(false);
        }
      });
      if (lineBuffer) this.consumeDownloadLine(task, lineBuffer);
      task.commandLog += `\n[Process] exitCode=${result.code}\n`;
      this.logger.write(`[Download] process-exit taskId=${task.id} exitCode=${result.code} stderrLast50=${JSON.stringify(tailLines(stderr))}`);

      if (this.cancelled.has(task.id)) {
        this.cancelled.delete(task.id);
        return this.markCancelled(task);
      }
      if (result.code !== 0) return this.fail(task, classifyError(stderr, result.code), stderr);

      const finalMP4 = path.join(task.outputFolder, `${task.baseFileName}.mp4`);
      task.status = 'verifyingFinalFile';
      task.statusMessage = '正在验证最终文件...';
      this.persist();
      if (task.options.exportMP4 && !statNonEmpty(finalMP4)) {
        this.logger.write(`[FailureRootCause] final_file_missing taskId=${task.id}`);
        return this.fail(task, { category: 'fragment', message: '下载未完成：没有找到有效的最终 MP4 文件。' }, stderr);
      }

      let warning = await this.probeCompatibility(task, finalMP4);
      if (task.options.exportMP3) {
        task.status = 'postProcessing';
        task.statusMessage = '正在导出 MP3...';
        this.persist();
        const mp3Result = await this.exportMP3(task, finalMP4);
        if (!mp3Result.ok) warning = warning || mp3Result.message;
      }

      if (task.options.subtitles) {
        task.status = 'postProcessing';
        task.statusMessage = '正在下载字幕...';
        this.persist();
        const subtitleResult = await this.downloadSubtitles(task, tempPath);
        if (!subtitleResult.ok) warning = warning || subtitleResult.message;
      }

      task.status = 'cleaningTempFiles';
      task.statusMessage = '正在清理临时文件...';
      this.persist();
      const cleanupWarning = this.cleanup(task, tempPath, finalMP4);
      warning = warning || cleanupWarning;

      task.status = warning ? 'completedWithWarning' : 'completed';
      task.progress = 1;
      task.statusMessage = warning ? '下载完成，但有需要注意的项目。' : '下载完成，文件已保存。';
      task.warningMessage = warning;
      task.completedAt = new Date().toISOString();
      this.logger.write(`[Download] end taskId=${task.id} status=${task.status}`);
      this.persist();
    } catch (error) {
      if (this.cancelled.has(task.id)) {
        this.cancelled.delete(task.id);
        this.markCancelled(task);
      } else {
        this.fail(task, classifyError(error.message, 1), error.message);
      }
    } finally {
      clearInterval(watchdog);
    }
  }

  videoArguments(task, tempPath) {
    const maxHeight = task.options.quality;
    const format = `bv*[height<=${maxHeight}][vcodec^=avc1][ext=mp4]+ba[acodec^=mp4a][ext=m4a]/b[height<=${maxHeight}][vcodec^=avc1][ext=mp4]/b[height<=${maxHeight}][ext=mp4]/b`;
    const template = 'download:TUBECATCH_PROGRESS:{"percent":"%(progress._percent_str)s","downloaded":"%(progress.downloaded_bytes)s","total":"%(progress.total_bytes)s","totalEstimate":"%(progress.total_bytes_estimate)s","speed":"%(progress._speed_str)s","eta":"%(progress._eta_str)s"}';
    const args = [
      '--no-playlist', '--no-update', '--newline', '--progress', '--progress-template', template,
      '--retries', '3', '--fragment-retries', '3', '--file-access-retries', '3',
      '--retry-sleep', 'fragment:1:5', '-N', '4', '--continue', '--part', '--socket-timeout', '30',
      '--windows-filenames', '--trim-filenames', '180',
      '--paths', `home:${task.outputFolder}`, '--paths', `temp:${tempPath}`,
      '--ffmpeg-location', this.toolchain.binDirectory,
      '-f', format, '--merge-output-format', 'mp4', '--remux-video', 'mp4',
      '--postprocessor-args', 'ffmpeg:-movflags +faststart',
      '--write-thumbnail', '--convert-thumbnails', 'jpg',
      '-o', `${task.baseFileName}.%(ext)s`
    ];
    if (task.platform === 'youtube') args.push(...this.toolchain.youtubeJavaScriptRuntimeArgs());
    this.appendCookies(args, task);
    args.push(task.url);
    return args;
  }

  appendCookies(args, task) {
    const youtubeCookiesPath = this.store.state.settings.youtubeCookiesPath;
    if (task.platform === 'youtube' && youtubeCookiesPath && statNonEmpty(youtubeCookiesPath)) {
      args.push('--cookies', youtubeCookiesPath);
    }
    const bilibiliCookiesPath = this.store.state.settings.bilibiliCookiesPath;
    if (task.platform === 'bilibili' && bilibiliCookiesPath && statNonEmpty(bilibiliCookiesPath)) {
      args.push('--cookies', bilibiliCookiesPath);
    }
  }

  consumeDownloadLine(task, line) {
    const progress = parseProgressLine(line);
    if (!progress) return;
    if (task.status === 'preparing') task.status = 'downloading';
    task.statusMessage = '正在下载...';
    task.progress = progress.percent;
    task.speed = progress.speed;
    task.eta = progress.eta;
    task.downloadedBytes = progress.downloaded;
    task.totalBytes = progress.total;
  }

  async exportMP3(task, finalMP4) {
    const output = path.join(task.outputFolder, `${task.baseFileName}.mp3`);
    const result = await this.runner.run({
      id: `mp3:${task.id}`,
      executable: this.toolchain.ffmpegPath,
      args: ['-y', '-i', finalMP4, '-vn', '-c:a', 'libmp3lame', '-q:a', '2', output],
      cwd: task.outputFolder,
      onStderr: (chunk) => { task.commandLog += chunk; this.persist(false); }
    });
    if (result.code === 0 && statNonEmpty(output)) return { ok: true };
    this.logger.write(`[Download] mp3-error taskId=${task.id} stderrLast50=${JSON.stringify(tailLines(result.stderr))}`);
    return { ok: false, message: '视频已完成，但 MP3 导出失败。' };
  }

  async downloadSubtitles(task, tempPath) {
    const args = [
      '--no-playlist', '--no-update', '--skip-download', '--write-subs', '--write-auto-subs',
      '--sub-langs', 'zh-Hans,zh-Hant,zh,en,en-US,en-GB,-live_chat', '--sub-format', 'srt/best',
      '--convert-subs', 'srt', '--windows-filenames', '--trim-filenames', '180',
      '--paths', `home:${task.outputFolder}`, '--paths', `temp:${tempPath}`,
      '--ffmpeg-location', this.toolchain.binDirectory, '-o', `${task.baseFileName}.%(ext)s`
    ];
    args.push(...this.toolchain.youtubeJavaScriptRuntimeArgs());
    this.appendCookies(args, task);
    args.push(task.url);
    const result = await this.runner.run({
      id: `subtitle:${task.id}`,
      executable: this.toolchain.ytdlpPath,
      args,
      cwd: task.outputFolder,
      onStdout: (chunk) => { task.commandLog += chunk; this.persist(false); },
      onStderr: (chunk) => { task.commandLog += chunk; this.persist(false); }
    });
    const subtitleExists = fs.readdirSync(task.outputFolder).some((name) => /\.(srt|vtt|ass)$/i.test(name));
    if (result.code === 0 && subtitleExists) return { ok: true };
    this.logger.write(`[Subtitle] error taskId=${task.id} stderrLast50=${JSON.stringify(tailLines(result.stderr))}`);
    return { ok: false, message: '视频已完成，但字幕未能下载。' };
  }

  async probeCompatibility(task, finalMP4) {
    if (!task.options.exportMP4 || !statNonEmpty(finalMP4) || !fs.existsSync(this.toolchain.ffprobePath)) return null;
    const result = await this.runner.run({
      id: `probe:${task.id}`,
      executable: this.toolchain.ffprobePath,
      args: ['-v', 'error', '-show_entries', 'format=format_name,duration,size', '-show_entries', 'stream=codec_type,codec_name', '-of', 'json', finalMP4]
    });
    if (result.code !== 0) return '文件已下载，但基础格式检查失败。';
    try {
      const data = JSON.parse(result.stdout);
      const videoCodec = data.streams?.find((stream) => stream.codec_type === 'video')?.codec_name || 'unknown';
      const audioCodec = data.streams?.find((stream) => stream.codec_type === 'audio')?.codec_name || 'none';
      const container = data.format?.format_name || 'unknown';
      const compatible = /mp4|mov|m4v/.test(container) && videoCodec === 'h264' && (audioCodec === 'aac' || audioCodec === 'none');
      this.logger.write(`[Verify] taskId=${task.id} container=${container} videoCodec=${videoCodec} audioCodec=${audioCodec} duration=${data.format?.duration || '-'} size=${data.format?.size || '-'} appleCompatible=${compatible}`);
      return compatible ? null : '文件已下载，但编码可能不兼容系统自带播放器。';
    } catch {
      return '文件已下载，但无法读取格式验证结果。';
    }
  }

  cleanup(task, tempPath, finalMP4) {
    const finalValid = !task.options.exportMP4 || statNonEmpty(finalMP4);
    let partFiles = [];
    let outputOrphans = [];
    try {
      if (fs.existsSync(tempPath)) partFiles = fs.readdirSync(tempPath).filter((name) => /\.(part|ytdl|temp)$/i.test(name) || /\.f\d+\./i.test(name));
    } catch {}
    try {
      outputOrphans = fs.readdirSync(task.outputFolder).filter((name) =>
        /\.(part|ytdl|temp)$/i.test(name) || /\.f\d+\.(mp4|m4a|webm)$/i.test(name)
      );
    } catch {}
    this.logger.write(`[Cleanup] scanDirectory=${tempPath}`);
    this.logger.write(`[Cleanup] finalMP4Exists=${fs.existsSync(finalMP4)}`);
    this.logger.write(`[Cleanup] finalMP4Size=${statNonEmpty(finalMP4) ? fs.statSync(finalMP4).size : 0}`);
    this.logger.write(`[Cleanup] partFilesFound=${JSON.stringify([...partFiles, ...outputOrphans])}`);
    if (!finalValid) {
      this.logger.write('[Cleanup] keepPartReason=final_file_missing');
      return null;
    }
    try {
      fs.rmSync(tempPath, { recursive: true, force: true });
      for (const filename of outputOrphans) {
        const orphanPath = path.join(task.outputFolder, filename);
        this.logger.write(`[Cleanup] orphanPartFile=${orphanPath}`);
        fs.rmSync(orphanPath, { force: true });
      }
      this.logger.write('[Cleanup] deletePartResult=success');
      return null;
    } catch (error) {
      this.logger.write(`[Cleanup] deletePartResult=failed error=${error.message}`);
      return '下载完成，但有临时文件未清理。';
    }
  }

  fail(task, classified, details) {
    task.status = 'failed';
    task.statusMessage = '下载失败。';
    task.errorMessage = classified.message;
    task.completedAt = new Date().toISOString();
    this.logger.write(`[FailureRootCause] ${classified.category} taskId=${task.id} details=${JSON.stringify(tailLines(details))}`);
    this.persist();
  }

  markCancelled(task) {
    task.status = 'cancelled';
    task.statusMessage = '已取消。';
    task.errorMessage = null;
    task.completedAt = new Date().toISOString();
    this.persist();
  }

  cancel(taskId) {
    const task = this.store.state.tasks.find((item) => item.id === taskId);
    if (!task || ['completed', 'completedWithWarning', 'failed', 'cancelled'].includes(task.status)) return false;
    this.cancelled.add(taskId);
    if (task.status === 'queued') {
      this.cancelled.delete(taskId);
      this.markCancelled(task);
    } else {
      this.runner.cancel(`download:${taskId}`) || this.runner.cancel(`mp3:${taskId}`) || this.runner.cancel(`subtitle:${taskId}`) || this.runner.cancel(`probe:${taskId}`);
      task.statusMessage = '正在取消...';
      this.persist();
    }
    return true;
  }

  cancelAll() {
    for (const task of this.store.state.tasks) this.cancel(task.id);
  }

  deleteTasks(taskIds) {
    const ids = new Set(taskIds);
    for (const id of ids) this.cancel(id);
    this.store.state.tasks = this.store.state.tasks.filter((task) => !ids.has(task.id));
    this.sortAndSave();
  }

  retry(taskId) {
    const task = this.store.state.tasks.find((item) => item.id === taskId);
    if (!task || !['failed', 'cancelled', 'completedWithWarning'].includes(task.status)) return false;
    task.status = 'queued';
    task.statusMessage = '等待重试...';
    task.errorMessage = null;
    task.warningMessage = null;
    task.progress = 0;
    task.completedAt = null;
    task.createdAt = new Date().toISOString();
    this.persist();
    this.schedule();
    return true;
  }

  persist(shouldSave = true) {
    if (shouldSave) this.store.save();
    this.broadcast();
  }

  sortAndSave() {
    this.store.state.tasks.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
    this.store.save();
    this.broadcast();
  }
}

module.exports = { DownloadManager, ensureWritable, statNonEmpty };
