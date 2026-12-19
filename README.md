# TubeCatch

[English](README_EN.md) · [下载](https://github.com/xfat032/TubeCatch/releases/latest) · [使用指南](docs/USAGE.md) · [常见问题](docs/FAQ.md) · [更新日志](CHANGELOG.md) · [反馈](https://github.com/xfat032/TubeCatch/issues)

在桌面上搜索视频、筛选时长、批量下载。每条视频有自己的文件夹，方便把视频、封面、音频和字幕一起交给剪辑软件。

![macOS 搜索页，含关键词、链接解析、时长和清晰度选项](docs/search.png)

## 下载与安装

| 系统 | 支持平台 | 下载 |
| --- | --- | --- |
| macOS 14 及以上，Apple Silicon | Bilibili、YouTube、抖音、Instagram、TikTok | [0.4.38 · DMG](https://github.com/xfat032/TubeCatch/releases/download/v0.4.38/TubeCatch-macOS-arm64-v0.4.38.dmg) |
| Windows 10 / 11，x64 | Bilibili、YouTube | [0.4.23 · 便携 ZIP](https://github.com/xfat032/TubeCatch/releases/download/v0.4.38/TubeCatch-Windows-x64-v0.4.23-portable.zip) |

**首次使用需要联网安装下载工具。** 公开包未内置 yt-dlp、FFmpeg 和 Deno。可用 [SHA-256 清单](https://github.com/xfat032/TubeCatch/releases/download/v0.4.38/SHA256SUMS.txt) 核对安装包。

- **Mac** · 打开 DMG，将 TubeCatch 拖到「应用程序」。安装 [Homebrew](https://brew.sh/) 后在终端运行 `brew install yt-dlp ffmpeg deno`，再打开应用。当前版本为本地签名，未经 Apple 公证。抖音和社交平台搜索还需要 Google Chrome。
- **Windows** · 完整解压到可写目录。先双击 `Setup-Tools.cmd`，看到 “Setup complete” 后再打开 `TubeCatch.exe`。首次安装会从 GitHub 和 Gyan 下载工具。此版尚未在 Windows 真机验收。

## 从搜索到保存

1. 选平台，输入关键词，或粘贴多条视频链接并点击「解析链接」。
2. 浏览结果，按需筛选时长，勾选视频。使用「反选」可以快速排除少量作品。
3. 选择清晰度。除抖音外可同时导出 MP3，YouTube 可选字幕。实际可用格式取决于视频源。
4. 点击「下载已选」，到「下载」页查看进度、重试失败任务或打开保存位置。

| 抖音作者主页（macOS） | 下载队列（macOS） |
| --- | --- |
| ![作者主页入口](docs/author.png) | ![下载任务管理](docs/downloads.png) |
| 粘贴作者主页，选择作品或下载全部可读取的公开视频。 | 查看任务、取消下载、导出错误日志。 |

## 登录与隐私

无需 TubeCatch 账号。TikTok 默认使用游客模式，结果可能与登录后不同。Instagram 需要有效的登录状态。下载记录和导入的登录文件保存在本机，搜索和下载会向相关网站发出请求。请勿分享 Cookie、浏览器资料或未经检查的日志。详见[安全说明](SECURITY.md)。

## 开发与许可

macOS 使用 SwiftUI，Windows 使用 Electron。参阅[编译与测试](docs/BUILD.md)和[贡献指南](CONTRIBUTING.md)。

TubeCatch 自有代码采用 [MIT](LICENSE) 许可。感谢 [yt-dlp](https://github.com/yt-dlp/yt-dlp)、[FFmpeg](https://ffmpeg.org/) 和 [Deno](https://github.com/denoland/deno)。[第三方组件](THIRD_PARTY_NOTICES.md)各自保留原许可。

请仅下载你有权保存的内容，遵守当地法律和平台条款。TubeCatch 与上述视频平台无官方关联。
