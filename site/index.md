# Bloodfall

Bloodfall is an open-source macOS desktop agent. Control apps by voice or text, run locally on Apple Silicon, or use a cloud planner for complex tasks.

Point at a button and say “click this”, or ask where to find Export. Bloodfall reads the screen and accessibility tree, acts on the selected window and checks what changed. It can also show a coding agent a bug while you keep typing.

## Local or hybrid

Use local speech recognition and an on-device planner for offline work after setup. Voice matching helps reject other speakers and media. Hybrid mode can send screen content to a cloud planner. The 9.4 MB signed app is written in Pure Blood and bundles no external dylibs.

## Install & MCP

On an Apple Silicon Mac running macOS 15 or later, install Xcode Command Line Tools and Blood first.

```sh
git clone https://github.com/rchasman/blood-fall.git
cd blood-fall
./scripts/fetch-local-models.sh all
./scripts/install.sh
open ~/Applications/BloodFall.app
```

Grant Accessibility and Screen Recording in System Settings. Voice also needs Microphone and may require Speech Recognition. Press **⌘⇧Space** to speak or type.

Run `blood-fall connect all --dry-run` to preview client changes. Run `blood-fall connect all` to register Bloodfall with detected MCP clients, then restart those clients. For manual setup, configure the client to launch `blood-fall mcp` over local stdio. There is no public MCP endpoint.

## Verified Benchmarks

Bloodfall ranked #1 on Realtime-Bench 1.5 with 66.7% Pass@1 (30/45 across three runs), 100% Work, 93.3% Web and 53.3% Pass^3. On an Apple M5 Max, local Pure Blood Metal measurements include 132.5 tok/s on a 35B MoE backbone (12/12 interleaved wins vs. `llama-bench` with zero external server), 19.7 ms Metal 4 27-layer vision (35.9 TFLOPS), 211 ms offline `--local` multimodal turns, 6.1x real-time 24 kHz neural speech, 36 ms screen capture, 41.6 ms warm Qwen3-ASR transcription, a 33.8 ns reflex match, an 88 µs Metal HUD update, and 2,515 native tests.

## Supported Languages (30)

[English](https://blood-fall.vercel.app/) · [中文](https://blood-fall.vercel.app/zh/) · [粵語](https://blood-fall.vercel.app/yue/) · [العربية](https://blood-fall.vercel.app/ar/) · [Deutsch](https://blood-fall.vercel.app/de/) · [Français](https://blood-fall.vercel.app/fr/) · [Español](https://blood-fall.vercel.app/es/) · [Português](https://blood-fall.vercel.app/pt/) · [Bahasa Indonesia](https://blood-fall.vercel.app/id/) · [Italiano](https://blood-fall.vercel.app/it/) · [한국어](https://blood-fall.vercel.app/ko/) · [Русский](https://blood-fall.vercel.app/ru/) · [ไทย](https://blood-fall.vercel.app/th/) · [Tiếng Việt](https://blood-fall.vercel.app/vi/) · [日本語](https://blood-fall.vercel.app/ja/) · [Türkçe](https://blood-fall.vercel.app/tr/) · [हिन्दी](https://blood-fall.vercel.app/hi/) · [Bahasa Melayu](https://blood-fall.vercel.app/ms/) · [Nederlands](https://blood-fall.vercel.app/nl/) · [Svenska](https://blood-fall.vercel.app/sv/) · [Dansk](https://blood-fall.vercel.app/da/) · [Suomi](https://blood-fall.vercel.app/fi/) · [Polski](https://blood-fall.vercel.app/pl/) · [Čeština](https://blood-fall.vercel.app/cs/) · [Filipino](https://blood-fall.vercel.app/fil/) · [فارسی](https://blood-fall.vercel.app/fa/) · [Ελληνικά](https://blood-fall.vercel.app/el/) · [Română](https://blood-fall.vercel.app/ro/) · [Magyar](https://blood-fall.vercel.app/hu/) · [Македонски](https://blood-fall.vercel.app/mk/)

## Resources

- [Agent guide](https://blood-fall.vercel.app/llms.txt)
- [Sitemap](https://blood-fall.vercel.app/sitemap.xml)
- [Quick start and permissions](https://github.com/rchasman/blood-fall/blob/main/README.md#quick-start)
- [MCP over stdio](https://github.com/rchasman/blood-fall/blob/main/README.md#mcp-over-stdio)
- [Realtime-Bench 1.5 report](https://github.com/rchasman/blood-fall/blob/main/docs/realtime-bench-1.5-report.md)
- [Source code](https://github.com/rchasman/blood-fall)
- [MIT license](https://github.com/rchasman/blood-fall/blob/main/LICENSE)
