TubeCatch for Windows 0.4.23

系统要求：
- Windows 10 或 Windows 11，64 位（x64）
- 可访问目标视频网站的网络连接

使用：
1. 完整解压压缩包，不要只从压缩包预览窗口运行。
2. 首次使用先双击 Setup-Tools.cmd，等待工具下载完成。再双击 TubeCatch.exe。
3. 默认进入 Bilibili 搜索，也可切换到 YouTube。
4. 下载文件默认保存到“下载\TubeCatchDownloads”。

YouTube 登录：
- 如果匿名下载遇到“确认您不是机器人”，在搜索页切换到 YouTube，点击“登录 YouTube”。
- 先在 Chrome、Edge、Brave 或 Firefox 登录 YouTube并完全退出浏览器，再由 TubeCatch 导入本机登录状态。
- TubeCatch 不接收账号密码；Cookie 只保存在当前 Windows 用户目录。

B站稳定搜索与登录：
- 相同关键词会在 10 分钟内复用搜索结果；不同关键词会自动错开请求。
- 如果 B站返回 HTTP 412，软件会显示等待时间并暂停继续搜索，避免重复请求加重限制。
- 软件默认使用本机持久匿名会话。需要登录时，在搜索页选择 Bilibili 后点击“登录 B站”。
- 先在 Chrome、Edge、Brave 或 Firefox 登录 B站并完全退出浏览器，再由 TubeCatch 导入本机登录状态。
- 只保留 B站相关 Cookie，且仅保存在当前 Windows 用户目录；登录不能绕过会员、付费、地区或账号风控限制。

安全提示：
- Windows SmartScreen 可能提示“未知发布者”，这是因为当前测试版未购买代码签名证书。
- 只从卖家提供的原始压缩包获取，不要运行他人二次修改的版本。
- 本软件只用于下载你有权保存的公开内容，请遵守网站条款和当地法律。

目录结构：
TubeCatchDownloads\平台\关键词\标题_视频ID\
每个视频文件夹中保存 MP4、封面，以及用户选择后成功获取的 MP3 / YouTube 字幕。

工具由安装脚本从上游下载至 resources/bin，相关许可见 resources/licenses。

日志位置：
%APPDATA%\TubeCatch\Logs\TubeCatch.log
