# StreamVault Mobile

A fully local, on-device Android video and audio downloader built with Flutter 3.x and Dart 3.x. No backend server, no Python, no FastAPI, no `yt-dlp`, no Termux.

## Supported Sources (v1)
- **YouTube** public videos via `youtube_explode_dart`
- **Direct media links** (`.mp4`, `.webm`)
- **HLS streams** (`.m3u8`) via on-device `ffmpeg_kit_flutter_new`
- **Vimeo** public pages (OpenGraph + player config extraction)

## Features
- Dark-first glassmorphic UI (`#0B1120` deep slate, indigo `#6366F1` → cyan `#06B6D4` gradients, emerald accents) with optional Light theme toggle
- Video (`MP4`, `MKV`, `WEBM`) and Audio Only (`MP3`, `M4A`) modes
- Responsive 2-column quality grid with resolution labels and estimated sizes
- Concurrent download queue (2 active workers) with live progress bar, speed, ETA, cancel, retry, and remove
- Persists downloads to Android's public `Downloads/StreamVault` folder via `media_store_plus` (Scoped Storage compliant on Android 10+)
- Persists job history and preferences locally via `shared_preferences`

## Quick Start

```bash
# 1. Install dependencies
flutter pub get

# 2. Run on a connected Android device or emulator (min SDK 24)
flutter run

# 3. Build a release APK
flutter build apk --release
```

The release APK will be generated at:
`build/app/outputs/flutter-apk/app-release.apk`

## Android / Gradle Notes
- `minSdk = 24`, `targetSdk = 34`, `compileSdk = 35`
- Java / Kotlin target: **17**
- `ffmpeg_kit_flutter_new` (`^6.0.0`) requires Flutter 3.41+ (if you are on an older Flutter 3.x release, pin an earlier compatible `ffmpeg_kit_flutter_new` or `ffmpeg_kit_flutter_new_https` version matching your SDK).
- `usesCleartextTraffic="true"` and `network_security_config.xml` allow plain HTTP direct links when needed.
- On Android 10+ (API 29+), files are written to `Downloads/StreamVault` using the `MediaStore` API without needing broad storage permissions.

## License
Personal / local use only for public, non-DRM content you have rights to download.
