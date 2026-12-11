# B 站视频转文字

Windows 桌面工具。粘贴 Bilibili 公开视频链接，点击「开始转写」，在窗口查看和复制文字稿，也可保存 TXT 和带时间轴的 SRT 字幕。

## 下载和使用

1. 在 [GitHub Releases](https://github.com/a912289748/bilibili-transcriber/releases/latest) 下载 `Bilibili-Transcriber-Windows-x64.zip`，解压到可写目录。
2. 双击 `Start.cmd`，粘贴链接，选择语言和识别模型，再点击「开始转写」。
3. 等待识别完成，复制文字或保存文件。

适用于带 Vulkan 显卡驱动的 64 位 Windows 10/11。支持常规 BV、av、b23.tv 分享链接和链接指定的分 P。

首次使用某个模型时，软件会自动下载并校验模型，保存在同目录的 `.runtime`。再次选择已下载的模型可直接使用。

| 模型 | 下载大小 | 适用场景 |
| --- | ---: | --- |
| Base · 快速 | 148 MB | 快速生成初稿 |
| Small · 均衡 | 190 MB | 日常转写 |
| Large V3 Turbo · 精细 | 574 MB | 重转错字较多的片段，或处理口音和夹杂外语的音频 |

如果电脑上已安装 FFmpeg，工具会直接使用。获取视频音频和下载组件需要联网，语音识别由本机显卡运行，无需 API 密钥。工具会检查 Whisper 是否启用了 Vulkan 显卡后端。

如果获取音频失败，请确认视频无需登录即可播放。若 B 站改动影响解析，可更新 `.runtime` 中的 `yt-dlp.exe`，下次转写也可重新下载组件。

在已有音频或视频文件的情况下，可以点击「转写本地文件」，用同一套显卡引擎生成文字稿和字幕。

使用 [yt-dlp](https://github.com/yt-dlp/yt-dlp)、[FFmpeg](https://ffmpeg.org/)、[whisper.cpp](https://github.com/ggml-org/whisper.cpp) 和 [Windows Vulkan 构建](https://github.com/fahrim/whisper-vulkan-win)。
