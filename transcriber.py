"""Download one Bilibili video and transcribe its audio locally."""

import re
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import parse_qs, urlsplit

from yt_dlp import YoutubeDL


def video_url(value: str) -> str:
    match = re.search(r"https?://[^\s<>，。！？；]+", value)
    if not match:
        raise ValueError("请粘贴完整的 B 站视频链接。")
    url = urlsplit(match[0].rstrip(")）]】"))
    if url.netloc.lower() in {"b23.tv", "bili2233.cn"}:
        if re.fullmatch(r"/[A-Za-z0-9]+/?", url.path):
            return f"https://{url.netloc.lower()}{url.path}"
    if url.netloc.lower() in {"www.bilibili.com", "m.bilibili.com", "bilibili.com"}:
        if re.fullmatch(r"/video/(?:BV[A-Za-z0-9]+|av[0-9]+)/?", url.path):
            page = parse_qs(url.query).get("p", ["1"])[0]
            if re.fullmatch(r"[1-9][0-9]{0,5}", page):
                return f"https://www.bilibili.com{url.path}?p={page}"
    raise ValueError("请输入 B 站公开视频链接，支持 BV、av 和 b23.tv 分享链接。")


def transcribe(url, load_model, language, status):
    with TemporaryDirectory(prefix="bili-transcript-") as folder:
        options = {
            "format": "bestaudio/best",
            "outtmpl": str(Path(folder) / "audio.%(ext)s"),
            "noplaylist": True,
            "playlist_items": "1",
            "quiet": True,
            "socket_timeout": 20,
        }
        with YoutubeDL(options) as downloader:
            info = downloader.extract_info(url, download=True)
        if "entries" in info:
            info = next((entry for entry in info["entries"] if entry), {})
        downloads = info.get("requested_downloads", [])
        if len(downloads) != 1:
            raise RuntimeError("未能获取可用音频。")
        status("正在加载语音模型。首次使用需下载模型。")
        model = load_model()
        status("正在识别语音，耗时取决于视频长度和电脑性能。")
        segments, _ = model.transcribe(downloads[0]["filepath"], language=language, vad_filter=True)
        captions = [(seg.start, seg.end, seg.text.strip()) for seg in segments if seg.text.strip()]
        return info.get("title") or "B站视频", captions


def srt_time(seconds: float) -> str:
    total = round(seconds * 1000)
    minutes, milliseconds = divmod(total, 60_000)
    hours, minutes = divmod(minutes, 60)
    seconds, milliseconds = divmod(milliseconds, 1000)
    return f"{hours:02d}:{minutes:02d}:{seconds:02d},{milliseconds:03d}"


def export_srt(captions) -> str:
    return "\n".join(
        f"{index}\n{srt_time(start)} --> {srt_time(end)}\n{line}\n"
        for index, (start, end, line) in enumerate(captions, 1)
    )
