# TubeCatch

[中文](README.md) · [Releases](https://github.com/xfat032/TubeCatch/releases/latest) · [Build](docs/BUILD.md) · [Issues](https://github.com/xfat032/TubeCatch/issues)

Search for videos, filter by duration and queue several downloads at once. Each video gets a folder with its available cover, optional audio and subtitles. The interface is in Chinese.

![Search and download options on macOS](docs/search.png)

## Install

Both packages require a one-time online tools setup. [Verify the SHA-256 hashes](https://github.com/xfat032/TubeCatch/releases/download/v0.4.38/SHA256SUMS.txt) before opening the files.

- **[macOS 0.4.38](https://github.com/xfat032/TubeCatch/releases/download/v0.4.38/TubeCatch-macOS-arm64-v0.4.38.dmg)** · Apple Silicon, macOS 14 or later. Drag TubeCatch into Applications. With [Homebrew](https://brew.sh/) installed, run `brew install yt-dlp ffmpeg deno` in Terminal before opening the app. The app is ad hoc signed and has not been notarized by Apple. Install Google Chrome for Douyin and social video search.
- **[Windows 0.4.23](https://github.com/xfat032/TubeCatch/releases/download/v0.4.38/TubeCatch-Windows-x64-v0.4.23-portable.zip)** · Windows 10/11 x64. Extract the entire archive to a writable folder. Run `Setup-Tools.cmd` to fetch tools from GitHub and Gyan. After “Setup complete”, open `TubeCatch.exe`. This package has not been tested on a Windows machine.

## Choose a source

Both clients support Bilibili and YouTube. The Mac app adds Instagram, TikTok and Douyin, including public posts from a Douyin creator page. TikTok guest search may return different results from signed-in search. Instagram requires a valid session.

Select a platform, enter a keyword or paste links, then select videos and click **下载已选**. Open **下载** to view progress or retry failed items. MP3 export is optional except on Douyin. Subtitles are available for YouTube when the source provides them.

![Douyin creator view](docs/author.png)
![Download queue](docs/downloads.png)

## Privacy and license

History and imported session files are stored locally. Requests go to the relevant online services. Keep cookies and raw logs private. See [Security](SECURITY.md) and [Contributing](CONTRIBUTING.md).

Use TubeCatch only for material you have permission to download. Respect platform terms and applicable law. This independent project is unaffiliated with the supported platforms.

TubeCatch code is licensed under [MIT](LICENSE). [Third-party tools](THIRD_PARTY_NOTICES.md) retain their own licenses.
