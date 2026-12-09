# PodLocal iOS (SwiftUI + Share Extension)

Native iOS 17.0+ companion and standalone podcast intelligence app for **PodLocal**.

<div align="center">
  <img src="../../assets/ios-library.png" alt="PodLocal iOS Library Screen" width="240" />
  &nbsp;
  <img src="../../assets/ios-player.png" alt="PodLocal iOS Now Playing Screen" width="240" />
  &nbsp;
  <img src="../../assets/ios-settings.png" alt="PodLocal iOS AI Settings Screen" width="240" />
</div>

## Features
- **Podwise & Snipd-Grade Now Playing**: Ambient blurred artwork glow, 3-mode switcher (`Player | Transcript | Chapters`), live synced bilingual subtitle card, 1-tap `✨ Clip Highlight` capture, precision live-scrubbing slider, `0.75×–3.0×` speed control, Sleep Timer (countdown + End of Episode), native AirPlay, Lock Screen artwork (`MPMediaItemArtwork`), and floating MiniPlayer with hairline progress.
- **Standalone Out of the Box (No Server Required)**: Subscribe to shows via Apple iTunes Search, save RSS episodes locally (`LocalLibraryStore`), and generate full 7-section Podwise + 9-language bilingual notes right on iPhone via **10 visual BYO AI providers** (Google Gemini Free, Groq Free + Whisper v3 Turbo, OpenRouter, SiliconFlow, DeepSeek, OpenAI + Whisper, Anthropic Claude, xAI Grok, Mistral, Ollama/Custom) with 1-tap model chips, Keychain storage, and live `Test AI Connection` latency probe.
- **1-Tap Self-Hosted Server Sync**: Connect to your Mac, NAS, or Docker `podlocal ui --host 0.0.0.0 --port 8765` (over LAN or Tailscale) to sync your full library, stream local audio, trigger 75× RT MLX transcription jobs, and query Ask Your Library.
- **Synced 7-Section Podwise Reader & 5-Format Export**: Summary, Takeaways, Q&A, Glossary, Highlights (`My Clips` + AI), visual tree Mindmap (`Expand/Collapse All`), live synced Transcript with `Auto-Follow` & 1-tap bookmarking, in-episode search, and native export to **Obsidian, Notion, Readwise CSV, Anki TSV, and SRT**.
- **iOS Share Extension**: Share links from Apple Podcasts, Xiaoyuzhou (小宇宙), Spotify, YouTube, Overcast, or Pocket Casts straight to PodLocal.

## Build & Verify Locally
```bash
# Static release validation (entitlements, App Group, Info.plist, opaque 1024px AppIcon)
python3 apps/ios/scripts/validate_ios_release.py

# Build for iOS Simulator (zero external SPM dependencies)
xcodebuild build \
  -project apps/ios/PodLocal.xcodeproj \
  -scheme PodLocal \
  -configuration Debug \
  -destination "platform=iOS Simulator,name=iPhone 17" \
  CODE_SIGNING_ALLOWED=NO

# Archive for TestFlight (requires signed-in Apple Developer account P7WLRKTBY3 or ASC .p8 key)
bash apps/ios/scripts/archive_and_upload.sh --archive-only

# Upload directly to TestFlight (after creating 'madvincent.ai.podlocal' in App Store Connect)
bash apps/ios/scripts/archive_and_upload.sh --upload
```
