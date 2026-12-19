const fs = require('node:fs');
const https = require('node:https');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const projectRoot = path.resolve(__dirname, '..');
const binDirectory = path.join(projectRoot, 'resources', 'bin');
const licensesDirectory = path.join(projectRoot, 'resources', 'licenses');
const cacheDirectory = path.join(projectRoot, '.cache');

function download(url, destination, redirects = 0) {
  if (redirects > 10) return Promise.reject(new Error(`重定向过多: ${url}`));
  return new Promise((resolve, reject) => {
    const request = https.get(url, { headers: { 'User-Agent': 'TubeCatch-Windows-Packager/0.4.22' } }, (response) => {
      if (response.statusCode >= 300 && response.statusCode < 400 && response.headers.location) {
        response.resume();
        return download(new URL(response.headers.location, url).toString(), destination, redirects + 1).then(resolve, reject);
      }
      if (response.statusCode !== 200) {
        response.resume();
        return reject(new Error(`下载失败 HTTP ${response.statusCode}: ${url}`));
      }
      fs.mkdirSync(path.dirname(destination), { recursive: true });
      const temporary = `${destination}.download`;
      const output = fs.createWriteStream(temporary);
      response.pipe(output);
      output.on('finish', () => {
        output.close();
        fs.renameSync(temporary, destination);
        resolve(destination);
      });
      output.on('error', reject);
    });
    request.setTimeout(120000, () => request.destroy(new Error(`下载超时: ${url}`)));
    request.on('error', reject);
  });
}

function extractZip(archivePath, destination) {
  fs.rmSync(destination, { recursive: true, force: true });
  fs.mkdirSync(destination, { recursive: true });
  const result = process.platform === 'win32'
    ? spawnSync('powershell.exe', ['-NoProfile', '-Command', `Expand-Archive -LiteralPath '${archivePath.replace(/'/g, "''")}' -DestinationPath '${destination.replace(/'/g, "''")}' -Force`], { stdio: 'inherit' })
    : spawnSync('unzip', ['-q', '-o', archivePath, '-d', destination], { stdio: 'inherit' });
  if (result.status !== 0) throw new Error('无法解压 FFmpeg Windows 包。');
}

function findFile(directory, filename) {
  for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
    const fullPath = path.join(directory, entry.name);
    if (entry.isFile() && entry.name.toLowerCase() === filename.toLowerCase()) return fullPath;
    if (entry.isDirectory()) {
      const nested = findFile(fullPath, filename);
      if (nested) return nested;
    }
  }
  return null;
}

async function main() {
  fs.mkdirSync(binDirectory, { recursive: true });
  fs.mkdirSync(licensesDirectory, { recursive: true });
  fs.mkdirSync(cacheDirectory, { recursive: true });

  const ytdlpPath = path.join(binDirectory, 'yt-dlp.exe');
  const ffmpegArchive = path.join(cacheDirectory, 'ffmpeg-release-essentials.zip');
  const ffmpegExtracted = path.join(cacheDirectory, 'ffmpeg');
  const denoArchive = path.join(cacheDirectory, 'deno-x86_64-pc-windows-msvc.zip');
  const denoExtracted = path.join(cacheDirectory, 'deno');

  console.log('下载 Windows yt-dlp...');
  await download('https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe', ytdlpPath);
  await download('https://raw.githubusercontent.com/yt-dlp/yt-dlp/master/LICENSE', path.join(licensesDirectory, 'yt-dlp-LICENSE.txt'));

  console.log('下载 Windows FFmpeg essentials...');
  await download('https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip', ffmpegArchive);
  extractZip(ffmpegArchive, ffmpegExtracted);
  for (const filename of ['ffmpeg.exe', 'ffprobe.exe']) {
    const source = findFile(ffmpegExtracted, filename);
    if (!source) throw new Error(`FFmpeg 包中缺少 ${filename}`);
    fs.copyFileSync(source, path.join(binDirectory, filename));
  }
  const ffmpegLicense = findFile(ffmpegExtracted, 'LICENSE') || findFile(ffmpegExtracted, 'LICENSE.txt');
  if (ffmpegLicense) fs.copyFileSync(ffmpegLicense, path.join(licensesDirectory, 'FFmpeg-LICENSE.txt'));

  console.log('下载 Windows Deno JavaScript runtime...');
  await download('https://github.com/denoland/deno/releases/latest/download/deno-x86_64-pc-windows-msvc.zip', denoArchive);
  await download('https://raw.githubusercontent.com/denoland/deno/main/LICENSE.md', path.join(licensesDirectory, 'Deno-LICENSE.txt'));
  extractZip(denoArchive, denoExtracted);
  const denoSource = findFile(denoExtracted, 'deno.exe');
  if (!denoSource) throw new Error('Deno 包中缺少 deno.exe');
  fs.copyFileSync(denoSource, path.join(binDirectory, 'deno.exe'));

  for (const filename of ['yt-dlp.exe', 'ffmpeg.exe', 'ffprobe.exe', 'deno.exe']) {
    const filePath = path.join(binDirectory, filename);
    const size = fs.statSync(filePath).size;
    if (size < 1024 * 1024) throw new Error(`${filename} 文件异常，大小只有 ${size} bytes`);
    console.log(`${filename}: ${(size / 1024 / 1024).toFixed(1)} MB`);
  }
  console.log(`Windows 工具准备完成 (${os.platform()} ${os.arch()})`);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
