# Build and test / 编译与测试

从仓库根目录执行。日常测试无需导入账号。需要真实网站或浏览器资料的测试默认跳过。

## macOS 14+ · Apple Silicon

使用包含 Swift 6 的 Xcode，打包需要 Xcode 的 actool、Python 3 和 Pillow。下载工具由本机提供。

```sh
brew install yt-dlp ffmpeg deno
swift build
swift test --no-parallel
swift run TubeCatch
```

退出应用后制作本地签名的 DMG。脚本会重新生成图标并替换 dist/TubeCatch.dmg。验证脚本会挂载镜像、复制应用并进行启动测试。

```sh
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install Pillow
./script/package_dmg.sh
./scripts/verify_dmg.sh
```

## Windows 10/11 x64 · Electron

使用 Node.js 22.12+ 和 npm。在 PowerShell 中执行以下命令。开发模式需要先下载工具。

```powershell
cd Windows/TubeCatch
npm ci
npm test
npm run fetch:tools
npm start
```

退出后运行 `npm run package:win`。打包脚本重新生成 release 目录并将便携 ZIP 复制到仓库根目录的 dist。可选环境变量 ELECTRON_ZIP_DIR 指向本地 Electron 压缩包目录。公开包不复制本机工具，解压后运行 Setup-Tools.cmd。

## 校验发行文件

在下载目录中，macOS 使用 `shasum -a 256 TubeCatch-macOS-arm64-v0.4.38.dmg`，Windows 使用 `Get-FileHash .\TubeCatch-Windows-x64-v0.4.23-portable.zip -Algorithm SHA256`。逐字符对照同一发布页的 SHA256SUMS.txt。
