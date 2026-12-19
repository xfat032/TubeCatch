# Third-party components

The MIT license in this repository covers TubeCatch's own code. External tools run as separate processes. The public packages omit the command-line executables listed below. Installing them separately does not change their licenses.

| Component | Distribution and terms |
| --- | --- |
| [yt-dlp](https://github.com/yt-dlp/yt-dlp#licensing) | The core uses the Unlicense. Bundled executables may carry additional terms, including GPL terms. Check the chosen build. |
| [FFmpeg and ffprobe](https://ffmpeg.org/legal.html) | LGPL or GPL depending on build configuration. Windows setup uses [Gyan essentials](https://www.gyan.dev/ffmpeg/builds/). |
| [Deno](https://github.com/denoland/deno) | MIT, with separate notices for dependencies. |
| [Electron](https://github.com/electron/electron) | MIT. The Windows archive retains Electron's LICENSE and LICENSES.chromium.html alongside TubeCatch-LICENSE.txt. |

Windows setup fetches current upstream builds over HTTPS and writes license files under resources/licenses. It checks file sizes, not cryptographic hashes. The release checksums cover the distributed archives only. Mac users obtain tools through Homebrew. Review upstream notices before redistributing any build.
