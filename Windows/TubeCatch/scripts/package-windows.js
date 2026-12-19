const fs = require('node:fs');
const path = require('node:path');
const archiver = require('archiver');
const packager = require('@electron/packager');

const projectRoot = path.resolve(__dirname, '..');
const releaseRoot = path.join(projectRoot, 'release');
const version = require(path.join(projectRoot, 'package.json')).version;

function zipDirectory(source, destination) {
  return new Promise((resolve, reject) => {
    const output = fs.createWriteStream(destination);
    const archive = archiver('zip', { zlib: { level: 9 } });
    output.on('close', () => resolve(archive.pointer()));
    archive.on('error', reject);
    archive.pipe(output);
    archive.directory(source, 'TubeCatch');
    archive.finalize();
  });
}

async function main() {

  fs.rmSync(releaseRoot, { recursive: true, force: true });
  fs.mkdirSync(releaseRoot, { recursive: true });
  const icon = path.join(projectRoot, 'build', 'TubeCatch.ico');
  const options = {
    dir: projectRoot,
    electronZipDir: process.env.ELECTRON_ZIP_DIR || undefined,
    name: 'TubeCatch',
    platform: 'win32',
    arch: 'x64',
    out: releaseRoot,
    overwrite: true,
    asar: true,
    prune: true,
    appVersion: version,
    win32metadata: {
      CompanyName: 'TubeCatch',
      FileDescription: 'TubeCatch 视频下载工具',
      OriginalFilename: 'TubeCatch.exe',
      ProductName: 'TubeCatch',
      InternalName: 'TubeCatch'
    },
    ignore: [
      /^\/release($|\/)/,
      /^\/\.cache($|\/)/,
      /^\/test($|\/)/,
      /^\/scripts($|\/)/,
      /^\/resources\/bin($|\/)/,
      /^\/resources\/licenses($|\/)/
    ]
  };
  if (process.platform === 'win32' && fs.existsSync(icon)) options.icon = icon;
  const outputPaths = await packager(options);
  const unpacked = outputPaths[0];
  fs.copyFileSync(path.join(projectRoot, 'README-WINDOWS.md'), path.join(unpacked, 'README.txt'));
  fs.mkdirSync(path.join(unpacked, 'scripts'), { recursive: true });
  fs.copyFileSync(path.join(__dirname, 'fetch-windows-tools.js'), path.join(unpacked, 'scripts', 'fetch-windows-tools.js'));
  fs.copyFileSync(path.join(__dirname, 'Setup-Tools.cmd'), path.join(unpacked, 'Setup-Tools.cmd'));
  fs.copyFileSync(path.resolve(projectRoot, '../../LICENSE'), path.join(unpacked, 'TubeCatch-LICENSE.txt'));
  const zipPath = path.join(releaseRoot, `TubeCatch-Windows-x64-v${version}-portable.zip`);
  const bytes = await zipDirectory(unpacked, zipPath);
  const sharedDist = path.resolve(projectRoot, '..', '..', 'dist');
  fs.mkdirSync(sharedDist, { recursive: true });
  const sharedZipPath = path.join(sharedDist, path.basename(zipPath));
  fs.copyFileSync(zipPath, sharedZipPath);
  if (process.platform !== 'win32') {
    fs.chmodSync(zipPath, 0o644);
    fs.chmodSync(sharedZipPath, 0o644);
  }
  console.log(`Windows portable 包已生成: ${zipPath}`);
  console.log(`共享分发副本: ${sharedZipPath}`);
  console.log(`压缩包大小: ${(bytes / 1024 / 1024).toFixed(1)} MB`);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
