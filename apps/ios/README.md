# PodLocal iOS (SwiftUI + Share Extension)

Native iOS 17.0+ companion and standalone podcast intelligence app for **PodLocal**.

<div align="center">
  <img src="../../assets/ios-library.png" alt="PodLocal iOS Library Screen" width="280" />
</div>

## Features
- **Standalone Out of the Box**: Ships with preloaded bilingual PodLocal demo episodes, live Apple iTunes Podcast Search + native RSS episode streaming (`AVPlayer` + Lock Screen / Control Center ±15s & speed controls), offline BM25 timestamped Q&A, and optional direct BYO AI (Google Gemini Free Tier, DeepSeek, OpenRouter, OpenAI, Anthropic — keys stored exclusively in iOS Keychain).
- **1-Tap Self-Hosted Server Sync**: Connect to your Mac, NAS, or Docker `podlocal ui --host 0.0.0.0 --port 8765` (over LAN or Tailscale) to sync your full library, stream local audio, trigger 75× RT MLX transcription jobs, and query Ask Your Library.
- **7-Section Podwise Reader**: Summary, Takeaways, Q&A, Glossary, Highlights, Mindmap, and Chaptered Transcript with Original / Bilingual / Target Language toggle and clickable `[MM:SS]` audio seeking.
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
