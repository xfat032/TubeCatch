$ErrorActionPreference = "Stop"
Set-Location (Split-Path -Parent $PSScriptRoot)

Write-Host "[1/4] 安装 Node 依赖"
npm ci

Write-Host "[2/4] 获取 Windows yt-dlp / FFmpeg"
npm run fetch:tools

Write-Host "[3/4] 运行自动测试"
npm test

Write-Host "[4/4] 生成 Windows x64 portable 包"
npm run package:win

Write-Host "完成。产物位于 Windows\TubeCatch\release\"
