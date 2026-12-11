# B 站视频转文字

在浏览器粘贴 Bilibili 公开视频链接，在本机识别语音，生成 TXT 文字稿和带时间轴的 SRT 字幕。支持常规 BV、av、b23.tv 分享链接，以及链接通过 `?p=` 指定的分 P。

## 运行

安装 [uv](https://docs.astral.sh/uv/getting-started/installation/)，在终端执行：

```sh
git clone https://github.com/a912289748/bilibili-transcriber.git
cd bilibili-transcriber
uv sync --python 3.12
uv run streamlit run app.py --server.address 127.0.0.1
```

打开 [本地页面](http://127.0.0.1:8501)，粘贴链接并点击「开始转写」。带完整链接的分享文案也可直接粘贴。语言默认自动识别，也可手动选择中文、英语或日语。

首次使用某个模型时需要联网下载模型。默认使用 CPU 和 base 模型，笔记本也可运行。音频保存在临时目录，任务结束后自动清理。请使用你有权处理的视频。

## 常见问题

- **获取音频失败**　确认视频无需登录即可播放。若 B 站改动影响解析，可尝试执行 `uv sync --upgrade-package yt-dlp` 更新下载组件。
- **模型下载失败**　检查电脑能否访问 Hugging Face。已下载的模型可重复使用。
- **识别不准**　尝试手动指定语言，或选择「准确率优先」模型。

本项目使用 [yt-dlp](https://github.com/yt-dlp/yt-dlp)、[faster-whisper](https://github.com/SYSTRAN/faster-whisper) 和 [Streamlit](https://github.com/streamlit/streamlit)。
