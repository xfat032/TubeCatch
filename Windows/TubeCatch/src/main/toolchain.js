const fs = require('node:fs');
const path = require('node:path');
const { spawn } = require('node:child_process');

class Toolchain {
  constructor({ app, logger }) {
    this.app = app;
    this.logger = logger;
    this.binDirectory = app.isPackaged
      ? path.join(process.resourcesPath, 'bin')
      : path.join(app.getAppPath(), 'resources', 'bin');
    this.ytdlpPath = path.join(this.binDirectory, 'yt-dlp.exe');
    this.ffmpegPath = path.join(this.binDirectory, 'ffmpeg.exe');
    this.ffprobePath = path.join(this.binDirectory, 'ffprobe.exe');
    this.denoPath = path.join(this.binDirectory, 'deno.exe');
  }

  async health() {
    const [ytdlp, ffmpeg, deno] = await Promise.all([
      this.version(this.ytdlpPath, ['--version']),
      this.version(this.ffmpegPath, ['-version'], true),
      this.version(this.denoPath, ['--version'], true)
    ]);
    const health = {
      ytdlp: { path: this.ytdlpPath, ...ytdlp },
      ffmpeg: { path: this.ffmpegPath, ...ffmpeg },
      ffprobe: { path: this.ffprobePath, available: fs.existsSync(this.ffprobePath) },
      deno: { path: this.denoPath, ...deno }
    };
    this.logger.write(`[Health] yt-dlp path=${this.ytdlpPath} available=${health.ytdlp.available} version=${health.ytdlp.version || '-'}`);
    this.logger.write(`[Health] ffmpeg path=${this.ffmpegPath} available=${health.ffmpeg.available} version=${health.ffmpeg.version || '-'}`);
    this.logger.write(`[Health] deno path=${this.denoPath} available=${health.deno.available} version=${health.deno.version || '-'}`);
    return health;
  }

  youtubeJavaScriptRuntimeArgs() {
    return fs.existsSync(this.denoPath) ? ['--js-runtimes', `deno:${this.denoPath}`] : [];
  }

  version(executable, args, firstLine = false) {
    if (!fs.existsSync(executable)) {
      return Promise.resolve({ available: false, version: null, error: '文件不存在' });
    }
    return new Promise((resolve) => {
      const child = spawn(executable, args, { windowsHide: true });
      let output = '';
      let error = '';
      child.stdout.on('data', (data) => { output += data.toString(); });
      child.stderr.on('data', (data) => { error += data.toString(); });
      child.once('error', (spawnError) => resolve({ available: false, version: null, error: spawnError.message }));
      child.once('close', (code) => {
        const text = (output || error).trim();
        resolve({
          available: code === 0,
          version: firstLine ? text.split(/\r?\n/)[0] : text,
          error: code === 0 ? null : error.trim() || `退出码 ${code}`
        });
      });
    });
  }
}

module.exports = { Toolchain };
