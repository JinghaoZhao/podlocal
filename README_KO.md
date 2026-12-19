<div align="center">

<img src="./assets/social-preview.png" alt="PodLocal — 오픈소스 로컬 퍼스트 AI 팟캐스트 클라이언트" width="100%" />

# PodLocal

**오픈소스·로컬 퍼스트 AI 팟캐스트 클라이언트 & 지식 베이스(Podwise / Snipd 로컬 대안) — Apple Silicon(MLX + CoreML, ~75배속) 또는 Linux / Windows / Docker(`faster-whisper`)에서 API 키 없이 영어 팟캐스트를 한영 이중언어 노트·마인드맵·타임스탬프 Q&A·11종 PKM 형식으로 변환합니다.**

[![CI](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml/badge.svg)](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-emerald?style=flat-square)](./LICENSE)
[![Platform: macOS · Linux · Docker · iOS](https://img.shields.io/badge/Platform-macOS_App_%C2%B7_Linux%2FWin_Docker_%C2%B7_iOS-111827?style=flat-square&logo=apple&logoColor=white)](#빠른-시작)
[![iOS TestFlight Beta](https://img.shields.io/badge/iOS_Beta-TestFlight_%EC%B0%B8%EC%97%AC-007AFF?style=flat-square&logo=apple&logoColor=white)](https://testflight.apple.com/join/AHvpt3Fr)
[![GitHub stars](https://img.shields.io/github/stars/JinghaoZhao/podlocal?style=flat-square&logo=github&color=f59e0b)](https://github.com/JinghaoZhao/podlocal/stargazers)
[![Indexed on TensorBlock MCP Index](https://mcp-index.tensorblock.co/v1/servers/github-jinghaozhao-podlocal-57a20d84/badge.svg)](https://www.tensorblock.co/mcp/servers/github-jinghaozhao-podlocal-57a20d84)


[English](./README.md) | [简体中文](./README_CN.md) | [日本語](./README_JA.md) | **한국어**

<h3><a href="https://podlocal.madvincent.app/demo/">🚀 실제 샘플 노트 보기 (설치 불필요)</a> &nbsp;·&nbsp; <a href="https://testflight.apple.com/join/AHvpt3Fr">📱 iOS 공개 베타 (TestFlight) →</a></h3>

</div>

---

## 핵심 기능 (`v0.4.0`)

- **100% 로컬 초고속 음성 인식 (전사 API 키 / `HF_TOKEN` 불필요)**: Apple Silicon에서 **Senko CoreML**(화자 분리) + **MLX `Qwen3-ASR-1.7B-8bit`**로 **56분 에피소드를 약 45초(~75배속)** 만에 처리합니다. Linux / Windows / NAS 환경에서는 **`faster-whisper`**(CPU `int8` / CUDA `float16`)로 자동 전환됩니다.
- **한영 이중언어 정독 모드 (`--target-lang ko`)**: 요약, 핵심 인사이트, Q&A, 용어집, 하이라이트, 2단계 마인드맵, 화자별 전문 스크립트 전체에 한국어 번역을 나란히 제공해 영어 테크·비즈니스 팟캐스트 학습과 리서치에 최적화되어 있습니다.
- **14개 AI 플랫폼 원클릭 GUI 설정 (`⚙️ Settings` / `⌘,`)**: **Ollama(완전 무료 로컬)**, **Google Gemini(무료 티어)**, **Groq(초고속 무료 티어)**, **OpenRouter**, **OpenAI**, **Anthropic (Claude)**, **xAI (Grok)**, **DeepSeek**, **Mistral**, **Together AI**, **LM Studio**, **vLLM / MLX-LM**, 커스텀 OpenAI 호환 서버까지 웹 UI에서 바로 선택하고 연결 테스트할 수 있습니다.
- **내장 팟캐스트 검색 & 글로벌 플랫폼 지원**: Apple iTunes 검색(`🔍 Discover` / `podlocal search`), RSS / OPML 자동 구독(`podlocal watch`), **Apple Podcasts, Spotify, Overcast, Pocket Casts, Castro, Substack, Podbean, Castbox, Transistor, Buzzsprout, Snipd, YouTube, 로컬 오디오**를 모두 지원합니다.
- **11종 PKM & 학습 도구 내보내기**: **Obsidian**, **Notion(MCP / REST API)**, **Readwise(API / CSV)**, **Logseq**, **Tana Paste**, **Anki 플래시카드(`.tsv`)**, **Clean Markdown(Bear / Apple Notes / Craft)**, **SRT / VTT 자막**, **단일 HTML**, **JSON**.
- **Ask This Episode (`⌘J`) & Ask Your Library (`⌘⇧J`)**: 단일 에피소드 또는 전체 라이브러리를 대상으로 질문하고, 답변에 포함된 **`[MM:SS]`** 타임스탬프 배지를 클릭해 오디오를 해당 발언 시점으로 즉시 이동할 수 있습니다.

<div align="center">
  <img src="./assets/podlocal-demo.gif" alt="PodLocal Web Reader" width="100%" />
  <br /><br />
  <img src="./assets/webui-ask.png" alt="PodLocal Ask This Episode" width="100%" />
</div>

---

## 빠른 시작

### 1. macOS Apple Silicon 앱 (더블클릭 즉시 실행)
최신 [GitHub Releases](https://github.com/JinghaoZhao/podlocal/releases)에서 **`PodLocal-macOS-AppleSilicon.zip`**을 다운로드해 압축을 풀고 **`PodLocal.app`**을 더블클릭하면 바로 실행됩니다.

### 2. 클론 없이 한 줄 체험 (`uvx`)
```bash
uvx --python 3.12 --from git+https://github.com/JinghaoZhao/podlocal.git podlocal ui --demo
```

### 3. Docker 셀프호스팅 (Linux / Windows / NAS)
```bash
# 멀티 아키텍처(amd64 / arm64) 사전 빌드 이미지
docker run -p 8765:8765 -v ./episodes:/data/episodes ghcr.io/jinghaozhao/podlocal:latest

# 로컬 Ollama 포함 100% 오프라인 구성
git clone https://github.com/JinghaoZhao/podlocal.git && cd podlocal
docker compose --profile ollama up -d
docker compose exec ollama ollama pull qwen3:8b
```

### 4. CLI로 한영 이중언어 노트 & Obsidian / Anki 내보내기
```bash
podlocal run "https://pca.st/..." \
  --llm auto \
  --target-lang ko \
  --export obsidian,anki,readwise-csv,srt
```

### 5. 모바일 PWA & 네이티브 SwiftUI iOS 앱 (`apps/ios/`)
- 모바일 브라우저에서 **홈 화면에 추가**하면 잠금 화면 재생 컨트롤이 포함된 PWA로 즉시 사용할 수 있습니다.
- 네이티브 iOS 앱(SwiftUI + Share Extension)은 [`apps/ios/`](./apps/ios/)에서 확인할 수 있습니다.

---

## 라이선스

[MIT](./LICENSE) — 유용하셨다면 ⭐ Star로 응원해 주세요!
