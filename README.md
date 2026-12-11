# Universal Media & Video Downloader (PowerShell + FFmpeg + yt-dlp)

A modern Windows PowerShell desktop and CLI app to download videos, audio, and transcripts from **YouTube, X.com (Twitter), Facebook, Instagram, TikTok**, and more.

---

## 💡 How It Works

- **Multi-Platform Support**: Powered by `yt-dlp`'s universal extraction engine and FFmpeg post-processing.
- **Universal MP4 Encoding (H.264 / AAC)**: All video downloads are automatically formatted with universal H.264 video and AAC audio with `+faststart`, ensuring instant playback and compatibility with **X (Twitter), Discord, Instagram, and web video players**.
- **Audio Extraction**: Clean 320 kbps MP3 conversion via FFmpeg for any link.
- **Transcripts**: Instant text extraction (`.txt` or `.srt` with timestamps).
- **Time-Range Clipping**: Choose specific seconds or minutes (e.g. `15` to `90` or `00:15` to `01:30`) to download only the clip you need without downloading the full video.

---

## 🌐 Supported Platforms

| Platform | Link Formats Supported |
| :--- | :--- |
| **YouTube** | Videos (`watch?v=...`), Short links (`youtu.be/...`), Shorts, Live streams |
| **X.com / Twitter** | Post & Tweet video links (`x.com/user/status/...` or `twitter.com/...`) |
| **Facebook** | Public Videos (`facebook.com/watch/?v=...`), Reels (`facebook.com/reel/...`), `fb.watch/...` |
| **Instagram** | Public Reels and Videos (`instagram.com/reel/...`) |
| **TikTok & Web** | Public TikTok video links, Vimeo, Reddit, and 1,000+ supported sites |

---

## 🚀 Quick Start

### Desktop GUI (Recommended)
1. Double-click the **YouTube Downloader** shortcut on your Desktop (or run `Launch.vbs`).
2. Paste any **YouTube, X.com, or Facebook** link into the URL field.
3. The app automatically detects the platform, shows a badge (e.g., `[YouTube]`, `[X (Twitter)]`, `[Facebook]`), and displays the video title and thumbnail.
4. Select your preferred format:
   - **Best Available (Universal H.264 MP4 - X Compatible)**
   - **1080p FHD (Universal H.264 MP4)**
   - **720p HD (Universal H.264 MP4)**
   - **Audio Only (MP3 320k via FFmpeg)**
   - **Transcript Only (Clean Plain Text .txt)**
5. *(Optional)* Check **Clip Specific Section** to download only a segment.
6. Click **Start Download**.

### Command-Line (CLI)
Open PowerShell in this folder and run:

```powershell
# YouTube
.\Download-YTVideo.ps1 -Url "https://youtu.be/dQw4w9WgXcQ"

# X.com (Twitter)
.\Download-YTVideo.ps1 -Url "https://x.com/username/status/1234567890"

# Facebook Video or Reel
.\Download-YTVideo.ps1 -Url "https://www.facebook.com/watch/?v=1234567890"

# Audio-only extraction as 320k MP3
.\Download-YTVideo.ps1 -Url "https://x.com/username/status/1234567890" -AudioOnly

# Clip specific seconds (e.g., 10 to 45 seconds)
.\Download-YTVideo.ps1 -Url "https://www.facebook.com/watch/?v=1234567890" -StartTime "10" -EndTime "45"
```
