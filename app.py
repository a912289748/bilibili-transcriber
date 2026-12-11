import re

import streamlit as st
from faster_whisper import WhisperModel
from yt_dlp.utils import DownloadError

from transcriber import export_srt, transcribe, video_url

st.set_page_config(page_title="B 站视频转文字", page_icon="🎙️")


@st.cache_resource
def speech_model(size):
    return WhisperModel(size, device="cpu", compute_type="int8")


st.title("B 站视频转文字")
st.caption("粘贴公开视频链接，生成文字稿和带时间轴的字幕。语音识别在本机运行。")

with st.form("transcribe"):
    share = st.text_input("视频链接", placeholder="https://www.bilibili.com/video/BV…")
    language_col, model_col = st.columns(2)
    with language_col:
        languages = {"自动识别": None, "中文": "zh", "英语": "en", "日语": "ja"}
        language = st.selectbox("视频语言", tuple(languages))
    with model_col:
        models = {"速度优先": "tiny", "速度与准确率均衡": "base", "准确率优先": "small"}
        model = st.selectbox("模型", tuple(models), index=1)
    submitted = st.form_submit_button("开始转写", type="primary", width="stretch")

if submitted:
    st.session_state.pop("transcript", None)
    try:
        url = video_url(share)
    except ValueError as error:
        st.error(str(error))
    else:
        with st.status("正在获取视频音频…") as progress:
            try:
                result = transcribe(
                    url,
                    lambda: speech_model(models[model]),
                    languages[language],
                    lambda label: progress.update(label=label),
                )
            except DownloadError:
                progress.update(label="获取音频失败", state="error")
                st.error("请检查视频是否公开可访问，以及网络能否连接 B 站。")
            except Exception as error:
                progress.update(label="转写失败", state="error")
                st.error(f"请检查模型下载和本机运行环境。{error}")
            else:
                progress.update(label="转写完成", state="complete")
                st.session_state.transcript = result

if "transcript" in st.session_state:
    title, captions = st.session_state.transcript
    if not captions:
        st.info("没有检测到可识别的语音。")
    else:
        st.subheader(title)
        transcript = "\n".join(line for _, _, line in captions)
        st.text_area("文字稿", transcript, height=320, disabled=True)
        filename = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "_", title)[:90].rstrip(" .") or "transcript"
        txt, srt = st.columns(2)
        txt.download_button("下载 TXT", transcript.encode("utf-8-sig"), f"{filename}.txt", "text/plain")
        srt.download_button("下载 SRT", export_srt(captions), f"{filename}.srt", "application/x-subrip")
