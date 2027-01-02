# Bloodfall

Bloodfall is an open-source macOS desktop agent. Control apps by voice or text, run locally on Apple Silicon, or use a cloud planner for complex tasks.

Point at a button and say “click this”, or ask where to find Export. Bloodfall reads the screen and accessibility tree, acts on the selected window and checks what changed. It can also show a coding agent a bug while you keep typing.

## Local or hybrid

Use local speech recognition and an on-device planner for offline work after setup. Voice matching helps reject other speakers and media. Hybrid mode can send screen content to a cloud planner. The 9.4 MB signed app is written in Pure Blood and bundles no external dylibs.

## Install & MCP

### Download the macOS app

1. [Download the signed macOS app](https://blood-fall.vercel.app/download) for Apple Silicon Macs running macOS 15 or later. You can also get `BloodFall-arm64.dmg` from [GitHub Releases](https://github.com/rchasman/blood-fall/releases/latest).
2. Open the disk image, drag `BloodFall.app` to **Applications**, then open it from there.
3. In **System Settings > Privacy & Security**, grant **Accessibility** and **Screen Recording**. For voice, allow **Microphone** and, if prompted, **Speech Recognition**.
4. Click the BloodFall menu bar icon and choose **Voice Models…** to download a local voice model (Standard, Lite or Tiny).
5. Choose **Brain > Configure Brain…** to set up a provider. Press **⌘⇧Space** to speak or type.

### Install with Homebrew

The Homebrew cask installs both `BloodFall.app` and the `blood-fall` CLI.

```sh
brew install --cask rchasman/tap/bloodfall
```

Open `BloodFall.app` and follow steps 3 to 5 above.

### Build from source

On an Apple Silicon Mac running macOS 15 or later, install Xcode Command Line Tools and Blood first.

```sh
git clone https://github.com/rchasman/blood-fall.git
cd blood-fall
./scripts/fetch-local-models.sh all
./scripts/install.sh
open ~/Applications/BloodFall.app
```

Grant Accessibility and Screen Recording in System Settings. Voice also needs Microphone and may require Speech Recognition. Press **⌘⇧Space** to speak or type.

### MCP

Run `blood-fall connect all --dry-run` to preview client changes. Run `blood-fall connect all` to register Bloodfall with detected MCP clients, then restart those clients. For manual setup, configure the client to launch `blood-fall mcp` over local stdio. There is no public MCP endpoint.

## Verified Benchmarks

Bloodfall ranked #1 on Realtime-Bench 1.5 with 66.7% Pass@1 (30/45 across three runs), 100% Work, 93.3% Web and 53.3% Pass^3. On an Apple M5 Max, local Pure Blood Metal measurements include 132.5 tok/s on a 35B MoE backbone (12/12 interleaved wins vs. `llama-bench` with zero external server), 19.7 ms Metal 4 27-layer vision (35.9 TFLOPS), 211 ms offline `--local` multimodal turns, 6.1x real-time 24 kHz neural speech, 36 ms screen capture, 41.6 ms warm Qwen3-ASR transcription, a 33.8 ns reflex match and an 88 µs Metal HUD update.

- [Pure Blood SkyCUA-27B](https://github.com/rchasman/blood-fall/pull/150) on Apple M5 Max: Metal 4.1 NAX Mixed INT8 (`128x64`, 4 simdgroups), 26.5 GB Metal allocation (-46% vs FP16). The adaptive cascade (524k → 1.06M px on uncertainty) hit a 2.23 s Web E2E median. The single-prefill local KV+GDN writer typed “hello” in 2.86 s. A [sandboxed zero-pass control repoint](https://github.com/rchasman/blood-fall/pull/156) took 5.86 ms.
- Pure Blood `ControlLaw` at 60 Hz: five strongly typed, deterministic solvers (`GridPath`, `BounceAim`, `Intercept`, `ColumnDrop`, `PotentialField`) clocked 0.88 - 15.2 µs/tick (release medians, [#162](https://github.com/rchasman/blood-fall/pull/162) and [#174](https://github.com/rchasman/blood-fall/pull/174)). `TagSource` (`Colors`/`Track`/`Like`/`Mover`) binds targets, `Drive` + `AxisPlant` calibrate online and a typed `WakeRule` hands control back. All capability-free (`caps: []`).
- Local voice: Silero VAD v6.2 with Pure Blood `CodeVad` fallback + MusicGate

3,000+ native tests · 24/24 eval sims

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
