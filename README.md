<div align="center">
  <img src="assets/banner.png" width="960" alt="BLOOD-FALL">

  <p><strong>Voice-first macOS desktop agent. 100% Pure Blood 0.0.30. #1 on Realtime-Bench 1.5 (66.7% Pass@1, 100% Work, 93.3% Web, 53.3% Pass^3).</strong></p>

  <p>
    <a href="https://blood-fall.vercel.app/">Website</a> ·
    <a href="#quick-start">Quickstart</a> ·
    <a href="#local-vs-hybrid">Local vs Hybrid</a> ·
    <a href="#benchmarks">Benchmarks</a> ·
    <a href="docs/realtime-bench-1.5-report.md">Realtime-Bench Report</a> ·
    <a href="#philosophy">Philosophy</a> ·
    <a href="#architecture">Architecture</a> ·
    <a href="#mcp-over-stdio">MCP</a>
  </p>

  <p>
    <a href="https://github.com/rchasman/blood-fall/actions/workflows/ci.yml"><img src="https://github.com/rchasman/blood-fall/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
    <a href="docs/realtime-bench-1.5-report.md"><img src="https://img.shields.io/badge/Realtime--Bench%201.5-%231%20%C2%B7%2066.7%25%20Pass%401-dc1f3a" alt="Realtime-Bench 1.5: #1 · 66.7% Pass@1"></a>
    <a href="https://blood-lang.org/"><img src="https://img.shields.io/badge/Blood-0.0.30-dc1f3a" alt="Blood 0.0.30"></a>
    <img src="https://img.shields.io/badge/0-non--Blood%20files-dc1f3a" alt="0 non-Blood files">
    <img src="https://img.shields.io/badge/0-vendored%20dylibs-dc1f3a" alt="0 vendored dylibs">
    <img src="https://img.shields.io/badge/9.4%20MB-app-dc1f3a" alt="9.4 MB app">
    <a href="#project-checks"><img src="https://img.shields.io/badge/bandage-0%20findings-dc1f3a" alt="bandage: 0 findings"></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-dc1f3a" alt="License: MIT"></a>
  </p>
</div>

Use voice or text to control macOS apps. Press **⌘⇧Space** to show the HUD, then say or type a request. For example, point at a button and say `click this`, or ask where to find Export to see a circle around the control.

We used [`translator-agent`](https://github.com/rchasman/translator-agent) to localize the [Bloodfall website](https://blood-fall.vercel.app) into all 30 supported voice languages.

## Local vs Hybrid

### All-Local (No Internet)

After setup, you can run speech recognition and planning on your Mac without an internet connection. Start oMLX with `Qwen4-35B-A3B`. Set `BLOODFALL_BASE_URL` to its local `/v1` endpoint and set `BLOODFALL_MODEL` and `BLOODFALL_PLANNER_MODEL` to the installed model ID. Leave cloud provider keys unset. Check `blood-fall status` before you start.

| Stage | Local model | Apple M5 Max |
| --- | --- | ---: |
| Detect speech | Silero VAD v6.2 with Accelerate | **9.1 µs/frame** (0 heap allocs) |
| Check the voiceprint | WeSpeaker ResNet34 with Accelerate | 19.1 ms |
| Transcribe speech | Qwen3-ASR-1.7B on Pure Blood Metal | **41.6 ms warm p50** (`4.21 ms/tok` decode) |
| Transcribe speech (Lite) | Whisper `base.en` on Pure Blood Metal (opt-in) | **18.3 ms warm** (148 MB, ~307 MB RAM) |
| Transcribe speech (TinyASR) | Telegram TinyASR `en-es-it-pt.tzf` on Pure Blood Metal (opt-in) | **10.3 ms warm** (35.2 MB on disk, multilingual) |
| Plan actions | Qwen4-35B-A3B on oMLX | Up to 273 tok/s, 222 ms best warm turn |

### Hybrid (Why It Wins)

Set `AI_GATEWAY_API_KEY` and `BLOODFALL_LOCAL=1` to use local oMLX with the AI Gateway planner. Routine clicks, typing and menu selections stay on the fast path. On the M5 Max, a reflex match took **33.8 ns**, local Pure Blood Metal transcription of “Click Supabase.” took **41.6 ms** at warm p50 (1.67x faster than the previous C++/ggml dylib), and a warm fast turn took as little as **222 ms**.

Hard multi-step tasks can escalate automatically to the frontier planner, `google/gemini-4-neon-fast`. This keeps routine actions fast and adds cloud reasoning for complex tasks. Cloud requests can include screen content. See [Any Brain](#any-brain-byob) and [voice privacy settings](#voice).

## Philosophy

Blood Fall models desktop automation on how a person actually achieves a goal in a live, changing system: a tight, continuous closed loop rather than a turn-based script.

1. **Sensory input (perceive reality):** Continuously perceive what is true on the desktop right now through ScreenCaptureKit frames, Accessibility (AX) structure, live window and modal identity, and voice. Perception stays cheap and evidence-driven, waking on real changes instead of sleeping blind across fixed delays.
2. **System input (modify the system):** Act on the desktop through explicit, bounded inputs (clicks, key chords, typing, drags, window placement). Every action requires a single-use linear `Approval` token checked against live focus, window, and modal identity so an outdated command never lands on the wrong surface.
3. **Judgement (goals, dependencies, and execution mode):** Track what the current goal is, check whether its prerequisites hold, and match the execution mode to the time budget: nanoseconds for deterministic reflex, milliseconds for local policy and watchers, hundreds of milliseconds for local oMLX inference, and cloud reasoning only when complexity demands it. Respect causal clock ordering across environment change, observation, decision, and action receipt so only post-receipt evidence counts as verification.
4. **Adaptation (shift when the system changes):** Real desktops keep moving while an agent deliberates. When a modal opens, focus changes, a target moves, or a dependency breaks, discard stale reasoning immediately, update the goal tree, and adapt to current reality instead of replaying an obsolete plan.

## Architecture

<p align="center">
  <img src="site/img/architecture.svg" width="960" alt="Bloodfall Architecture: Sensory Input &amp; Metal Trifecta, Jev System-One Router &amp; SurfaceMode ADT, Deliberation &amp; on judge Watchers, Fail-Closed Execution">
</p>

The signed **9.4 MB** `BloodFall.app` ships with **0 vendored dylibs**. Model weights are separate. The repository contains 0 `.c`, `.m`, `.mm`, `.h`, `.swift`, `.py` or `.metal` files.

The effect-typed `pkg/core` has no ambient capabilities (`caps: []`). In `pkg/macos`, Blood calls `objc_msgSend`, CoreGraphics, CoreAudio, ScreenCaptureKit and IOKit directly through `@c_fn` and `@c_symbol`. The 100% Pure Blood voice stack calls macOS Accelerate for Silero VAD v6.2 and WeSpeaker ResNet34, and Apple Metal for Qwen3-ASR-1.7B, optional Whisper Lite and optional TinyASR.

### How a request runs

Ask “Where is Export?” Then ask “What does it do?” Both turns appear in the same conversation. You can also use the CLI or connect an MCP client.

- **Point and ask:** Point at a control and ask “What does this do?” The request includes a close-up around the pointer. A persistent ScreenCaptureKit `SCStream` records 10 fps to a RAM-only ring buffer. A six-frame storyboard shows recent changes. Warm reuse took **11 ms or less** on the M5 Max.
- **Take turns:** Use `await human` to pause for your input or `await screen` to wait for a screen change. Use `combo` for timed key sequences. Drag paths avoid gaps between displays.
- **Local vision:** For non-private requests, the model context includes a screenshot and macOS Accessibility (AX) controls. Use screenshot coordinates for `zoom` on Retina displays. With oMLX, two startup requests cache the static prompt before the first turn.
- **Walkthrough capture:** Show the problem and describe it aloud. Review the brief with screenshots and voice notes, choose a Git workspace, then send it to `fx`, `claude`, `codex`, `opencode` or `bloodcode` to work in the background.
- **HUD:** Drag the two-tier HUD to reposition it. It stays below the display notch.
- **Callouts:** Each line has 18 pt text on a translucent background. `ReadingTime` sets the display time from 4.5 s to 45 s. Hover over a callout to pause the timer.
- **Windows:** Use `arrange left`, `arrange right`, `arrange full` or `arrange top_left` with any app that supports window positioning through macOS Accessibility (AX). `WindowArranger` uses AX for placement. `DialogReader` adds modal sheets and alerts to the context.
- **Conversation:** The thread is in `~/.config/blood-fall/session.json` (mode `0600`). Older exchanges are summarized on your Mac while the HUD is idle. The timeline includes the active app and window title. Set `BLOODFALL_TIMELINE_OFF=1` to disable sampling.
- **Durable user preferences:** Say `remember` to save a preference or `forget` to remove it. A deterministic check compares each proposed preference with your spoken words so hidden screen text cannot add preferences. Writes to `~/.config/blood-fall/preferences.json` are atomic (mode `0o600`). In the menu bar, choose **Memory (N)**, then **Open preferences.json** or **Clear Memory**.
- **Provider privacy:** Cloud requests can include conversation context, control text and screenshots. A local fast model can run alongside a cloud planner. Check `blood-fall status` before you use sensitive data.

### Desktop visuals in the HUD

Ask by voice or text. The examples below show the model commands. The CLI and MCP do not open these panels.

- **Persistent desktop diagrams.** Use `annot text 240,180 "πr²"` for a label or formula. Text and grouped marks stay on screen. Calligraphy ribbons have contrast halos. Labels avoid other marks and panels, with leader lines back to their targets. Click **Clear drawings ×** or say “clear drawings”.
- **Air-gapped mini-apps and animations.** An `app "Title"` block contains inline HTML, CSS and JavaScript and ends with `endapp`. The sealed `WKWebView` uses a sandboxed `srcdoc` frame, a dead SOCKSv5 proxy without failover, and a startup script that removes WebRTC APIs. The dark theme scales 2D canvases for HiDPI displays. Use `app close` to dismiss the window.

## Global shortcut and menu bar

The default shortcut is **⌘⇧Space** (Command + Shift + Space). It requires **Accessibility** permission and does not work in password fields that use macOS Secure Input. This is also the default shortcut for 1Password Quick Access. To avoid a conflict, open **Shortcut** in the BloodFall menu bar and select a different preset or **Record Custom Shortcut…**. Press a key with Command, Control or Option. BloodFall saves a valid shortcut immediately. Choose **Cancel** to keep the current shortcut.

- **Ambient (Always Listening):** Press the shortcut to show the HUD and start listening, or to resume a stopped microphone. Press it again while listening to hide the HUD. An active task continues.
- **Push-to-Talk (Hold Shortcut):** Hold the shortcut while you speak. Release it to submit the request. The microphone stays ready and buffers a short lead-in. If Accessibility is unavailable, choose **Shortcut: Needs Accessibility** to open Permissions.
- **Off:** Disable the global shortcut and return to Ambient mode.

Click the menu bar icon for **Show / Hide HUD**, **Brain**, **Shortcut**, **Voice Models…**, **Voiceprint**, **Memory**, **Recent Activity**, **Permissions…** and **Quit BloodFall**. The Voiceprint row shows learning progress, the active sample count or Unavailable if the speaker model cannot load. Choose **Reset Voiceprint** to delete the local profile. **Recent Activity** shows the last ten receipts, **Copy Last Reply** and **Clear Recent**.

## Voice

All five local voice engines run in the app process in **100% Pure Blood**, with **0 vendored dylibs**. Silero VAD v6.2 and WeSpeaker ResNet34 use Accelerate. Qwen3-ASR-1.7B, optional Whisper Lite and optional TinyASR use Apple Metal. After setup, local voice works offline. It uses no sidecar process or loopback HTTP server. The [setup script](scripts/fetch-local-models.sh) installs the model files separately from the app.

Before speech recognition (ASR), the pure Blood `declick` filter repairs brief mouth clicks and keyboard ticks. Qwen3-ASR maps the GGUF weights once and reuses the decoder cache when the screen vocabulary prefix matches exactly.

Warm release measurements on an Apple M5 Max. Silero processed 500 frames with zero heap allocations using compact convolutions and Cephes IEEE-754 polynomial math. Qwen3-ASR transcribed “Click Supabase.” five times with the prompt `Supabase` using 5-phase fused Metal decode (`4.21 ms/token`), a `6.65 ms` concurrent-QKV 24-layer Metal encoder, 3-way split-K `down` + 2-way split-K `o` 8 KiB mixed-precision prefill GEMMs (`12.4 ms`), and cached Metal selectors (0 heap allocations on the hot path).

| Stage | Model | Warm time |
| --- | --- | ---: |
| Speech detection on CPU | `silero-vad-v6.2-F32.gguf` | **9.1 µs/frame** |
| Transcription on Metal (default) | `Qwen3-ASR-1.7B-Q8_0.gguf` | **41.6 ms p50** |
| Transcription on Metal (Lite, opt-in) | `ggml-base.en.bin` (148 MB) | **18.3 ms** |
| Transcription on Metal (TinyASR, opt-in) | `en-es-it-pt.tzf` (35.2 MB) | **10.3 ms** |

**Qwen3-ASR-1.7B** remains the default for its `ScreenVocabulary` support. The earlier model evaluation measured a **2.35% word error rate**. The 24 American English clips included background noise, technical terms and minimal pairs. Exact matches: **20/22** scored transcripts. The `ScreenVocabulary` prompt includes names and labels from the screen. Terms from `AXDocument` stay local.

**Whisper Lite** is an optional Pure Blood Metal backend for 8 GB and 16 GB Macs running local LLMs. Run `./scripts/fetch-local-models.sh whisper-lite` to install `ggml-base.en.bin` (148 MB, ~307 MB RAM), then set `BLOODFALL_ASR_BACKEND=whisper-lite`. Use `auto` to prefer Qwen3 and fall back to Whisper Lite, then TinyASR, when earlier models are missing. `BLOOD_FALL_WHISPER_MODEL` overrides the Whisper model path. The engine embeds its kernels in Blood, needs no `.m` or `.metal` files, and checks for cancellation before every decoder token. One warm release run of “Open Safari now” took **18.3 ms** on an M5 Max. This is a single command, not the Qwen3 benchmark above.

**TinyASR** is an optional multilingual Pure Blood Metal backend based on Telegram's INT4 Zipformer RNN-T model. Run `./scripts/fetch-local-models.sh tinyasr` to download and unpack `en-es-it-pt.tzf` (30.7 MiB download, 35.2 MB on disk; English, Spanish, Italian and Portuguese), then set `BLOODFALL_ASR_BACKEND=tinyasr`. `BLOOD_FALL_TINYASR_MODEL` overrides the `.tzf` model path for any other TinyASR language pack. Like Whisper Lite, it embeds all Metal kernels directly in Blood with zero `.m` or `.metal` files, includes a deterministic English numeric ITN pass (passing all 33 offline `voice-stream-test.sh` scenarios), and runs in **10.3 ms** warm on Apple Silicon (4-beam GPU RNN-T for “Open Safari now.”). Tradeoff versus Qwen3-ASR: Zipformer RNN-T does not accept `ScreenVocabulary` prompt biasing.

[`scripts/voice-stream-test.sh`](scripts/voice-stream-test.sh) runs the local voice probe under a kernel-enforced `sandbox-exec` profile that denies network access. It first verifies that even a localhost TCP connection is blocked.

**Passive voiceprint.** Blood Fall learns from commands you submit with Push-to-Talk or confirm with Tab. During learning, it can also use commands addressed to Bloodfall when you recently used the keyboard or mouse. Media playback excludes samples. Five consistent samples activate speaker checks. The app stores voice features for Bluetooth and other microphones in `~/.config/blood-fall/voiceprint.json`, without audio or timestamps. WeSpeaker ResNet34 runs locally in pure Blood with Accelerate (`cblas_sgemm` and `vDSP`).

Pure Blood code checks the CoreAudio process list (`kAudioHardwarePropertyProcessObjectList`) for active media playback. While media plays, the idle voiceprint check automatically requires a closer match.

With the lid open, use the built-in mic and play audio through AirPods. For stereo hands-free mode, set `BLOODFALL_AIRPODS_STEREO=1`. IOKit supplies lid state. `MicWatchdog` detects digital silence and restarts stalled input. The Frontdesk-inspired noise floor adapts to the room. A final check masks the app’s own sound cues.

For optional cloud fallback, set `AI_GATEWAY_API_KEY`. Audio can then go to `microsoft/mai-transcribe-2.5` through Vercel AI Gateway with zero data retention (ZDR). Set `BLOODFALL_CLOUD_STT=0` to keep transcription local.

Push-to-Talk skips ambient speech and speaker checks for ordinary requests. Use Tab or Push-to-Talk to approve during learning. Hands-free approval and walkthrough dispatch require a close match to a voice with at least two physical confirmations. In Ambient mode, explicit commands and follow-ups skip the addressing check. When idle, Blood Fall can send the transcript, active app, redacted window title and a short excerpt of the last reply to Jev through AI Gateway with ZDR. Set `BLOODFALL_AMBIENT_GATE=0` to disable this check. Check **Recent Activity** for ignored speech. Use **Type** to enter the request yourself.

Say “stop” to interrupt a task, even mid-speech. Replies appear as text. Set `BLOODFALL_SOUNDS=0` to mute the glass cues.

## The drop

The liquid-ruby drop shows **12 states at 60 Hz**. It stretches into an oval during planning. A wave moves through it as text streams. A directional spring pulls it toward click and drag targets. It pulses for confirmation and turns dark garnet in privacy mode. Click to poke it. Click three times for a heartbeat.

The pure Blood 2.5D rasterizer combines a signed distance field and a heightfield at 192 × 192 pixels. Linear HDR shading uses Beer-Lambert transmission, swirling plasma veins and a separable tent filter for bloom. Shear thinning lets the drop stretch more as it moves faster. At 16 kHz, `VoiceSpectrum` uses a 256-point Hann-windowed FFT for the 12-capsule HUD waveform.

On the M5 Max with `--release`, the Pure Blood Metal drop rasterizer (`ui_raster_metal.blood`) runs in **88 µs GPU span** (**0.33 to 0.39 ms** wall, 3 to 3.6x faster than CPU, 0.0 MAE on 14/17 moods, max 1 LSB) with **0 heap allocations** and a cached `CGImage` on unchanged frames. ScreenCaptureKit `IOSurface -> MTLTexture` GPU reduction (`capture_metal.blood`) computes bit-exact 256-tile luma/chroma and 128x72 motion luma on 1280x720 frames in **98 µs GPU span**, and pinned-window wait skips JPEG encoding on unchanged polls.

## Benchmarks

### Realtime-Bench 1.5 (Linked 3-Run Official Sweep, #1 Overall)

Evaluated on a real macOS desktop with live Google Chrome (AX-allowlisted `ScreenCaptureKit` `SCStream`, macOS AX, private `CGEventSource`; no headless MCP bridge) across three consecutive, linked, uninterrupted full-video + full-trajectory v3-launcher runs on frozen `Bloodfall` `v8.13-811198e` (Blood `0.0.28`, `0` uncounted calls across `1,574` calls, `0` exec failures). See the [full evaluation report and disclosure](docs/realtime-bench-1.5-report.md).

| System | Pass@1 (3-run mean) | Per-Run Scores | Pass^3 | Work | Web | Time / Step | Track |
| --- | ---: | --- | ---: | ---: | ---: | ---: | --- |
| **Bloodfall (`v8.13-811198e`)** | **66.7% (30/45)** | **`[9, 9, 12]`** | **53.3% (8/15)** | **100.0%** | **93.3%** | **2.27 s** | **Real macOS desktop + Chrome** |
| Personal Agent OS | 55.6% (25/45) | n/a | 40.0% (6/15) | 86.7% | 83.3% | n/a | Real desktop |
| Skydive (OpenAI) | 46.7% (~21/45) | ~7.0 avg | 33.3% (5/15) | n/a | n/a | 2.16 s | Closed streaming |
| FlashCUA (CMU) | 46.7% (21/45) | `[8, 7, 6]` | 26.7% (4/15) | 46.7% | 63.3% | 0.94 s | Open streaming |
| GPT-6.3-Astra (OpenAI) | 42.2% (19/45) | `[7, 7, 5]` | 13.3% (2/15) | n/a | n/a | 4.10 s | Turn-based MCP |
| Claude Opus 5.5 (Anthropic) | 24.4% (11/45) | `[4, 5, 2]` | 13.3% (2/15) | n/a | n/a | 4.14–4.71 s | Turn-based MCP |
| Freefall / Open Skydive | 11.1% (5/45) | `[1,2,2]` / `[1,3,1]` | 6.7% (1/15) | n/a | n/a | n/a | Real desktop peers |

Full-video & full-trajectory arena receipts: [Run 1 (9/15)](https://arena.realtimeagents.org/results/9067d1255d49a528) · [Run 2 (9/15)](https://arena.realtimeagents.org/results/407392a6d1f15285) · [Run 3 (12/15, 80.0% peak)](https://arena.realtimeagents.org/results/fa96529bad1bc504) (`36 ms` capture p50, `59 ms` obs p50, Jev System-One routing, `SurfaceMode` ADT, `NewsLog` diff-during-inference, three-zone `on judge` semantic watchers, label-identity `FormTracker`).

### Core microbenchmarks

Apple M5 Max, `-O3`. Run `blood bench -O3` for the core operations.

| Operation | Time | Throughput |
| --- | ---: | ---: |
| Reflex match | 33.8 ns | |
| SIMD diff of 256 tiles | 62.3 ns | 16.4 GB/s |
| Server-sent event (SSE) parse | 88.5 ns | 554 MB/s |
| DSL parse | 92.7 ns | 399 MB/s |
| Policy check | 161.1 ns | |

### HTTP keep-alive, cached macOS TLS roots and AX lookups

| Measurement | Before | After | Speedup |
| --- | ---: | ---: | ---: |
| Warm macOS trust-store load | 129.9 ms | 92 ns | |
| Warm loopback time to first byte (TTFB), one shared TCP socket | 1.54 ms | 0.15 ms | 10.4x |
| Warm HTTPS to `ai-gateway.vercel.sh` | 239.3 ms | 24.8 ms | 9.7x |
| Live AX tree walk, 76 elements | 20.48 ms | 5.17 ms | 3.96x |

With cached AX lookups, the `dlsym` call count fell from 1,756 to 35. There were 0 calls inside `ax_walk`.

### Local inference and prefix cache (`blood-fall eval --live-omlx`)

Measured on Apple M5 Max (128 GB, macOS 27.3) with zero desktop input posted:

| Backend | Workload | Measured result |
| --- | --- | --- |
| **Qwen4-35B-A3B (oMLX)** | Coding decode + cold 10.8K prefill (`DFlash2` + `a8_prefill`) | **252 to 273 tok/s** decode, **6,583 to 6,614 tok/s** prefill, $0.00 API cost |
| **Qwen4-35B-A3B (oMLX)** | 4-step prefix reuse (`cold -> fork -> warm1 -> warm2`) | **1,857 / 1,869 (99.4%)** and **1,857 / 1,874 (99.1%)** server-reported cached tokens; latency drops from 513 ms cold to **222 to 225 ms** warm (`5.3 ms` restore) |

## Background hands

Pin Blood Fall to one open window. It clicks, types, scrolls, drags and captures that window in the background without moving your pointer or taking focus. You can keep using your mouse and keyboard.

```sh
blood-fall windows
blood-fall windows --json
blood-fall run --window 123 "Check the price"
blood-fall run --app Safari --window-title "Store" --background "Read the page title"
blood-fall dsl --window 123 'done'
```

Replace `123` with a window number from `blood-fall windows`. Pinning implies background mode. If an app has several windows, use `--window-title` with part of the title or select a window by number. Blood Fall rejects private, missing or ambiguous targets instead of falling back to the front window.

For MCP, use `list_windows` to find the target. Pass its `window_number` to `run_task`, `run_dsl`, `get_ax` or `take_screenshot` to pin that call.

## Safety

- **Sandboxed CodeMode:** Fixed OS probes run without a shell. Non-destructive `jxa` and `sh` scripts run automatically under macOS `/usr/bin/sandbox-exec`. Scripts inherit no API keys and have no access to the network, credentials, Keychains or LaunchAgents. After 5 s, BloodFall kills the entire process group. The `GrantStore.tainted` check prevents data leaks through `OpenUrl`.
- **Confirm:** Hold **Tab** to send a message or confirm another irreversible action, including a destructive script. Press **Esc** to cancel.
- **Delivery:** Each input has a receipt: `NotSent`, `Confirmed`, `Partial` or `Uncertain`. For partial delivery, the receipt gives the count already sent. Undo stops at a barrier such as a sent message. Feedback times are relative to screen capture, so you can tell which actions a frame can show.
- **Window and modal identity:** `ax_sys` resolves live macOS `CGWindowID` (`_AXUIElementGetWindow`) and nested `AXSheet` or modal `AXDialog` identity in one shared path. Focus checks compare bundle, PID, window ID and modal ID across lock and confirmation boundaries, refusing same-app window switches, window-ID loss and clicks outside an active modal.
- **Stop:** Press **Esc twice**, say **"stop"** (including mid-speech) or move your mouse.
- **Privacy:** Password manager windows are excluded from screenshots and AX reads. Add app bundle IDs or hosts to your own `~/.config/blood-fall/blocked.txt` to extend the exclusions. The voice gate discards rejected speech.
- **Compile-time checks:** `pkg/core` and `pkg/sim` declare `caps: []` for zero ambient capabilities. The `Guide` and `DryRun` paths omit `Input` from `needs`. A call to `Input.perform` there is a compile error.
- **Single use:** `Input.perform` requires a linear `Approval` token for the exact action. Consumption occurs before checks for expiry, input epoch, action digest and target fingerprint. A stale token cannot be reused. `GrantStore` and `UndoJournal` bound standing grants and reversible actions in RAM.

## Built-in Blood 0.0.30 packages

| Package | Use in blood-fall |
| --- | --- |
| `http`, `tls` | Stream SSE replies over persistent HTTPS connections. Cache macOS TLS roots. |
| `motion`, `color` | Animate Blood Mouse and render ink and callouts with CoreGraphics and CoreText. |
| `audio`, `audio.sfx` | Decode WAV files for voice replay and generate glass sound cues. |
| `log` | Write owner-only JSON Lines records and rotate the live log. |
| `verify` | Compare implementation steps with formal models and check progress. |

## Project checks

On the M5 Max with Blood `0.0.28`, **1,795 native tests** passed with `BLOOD_RT_SCRUB=1 BLOOD_RT_NOCACHE=1`. The signed **9.4 MB** app (`8.9 MB` binary, 0 vendored dylibs) passed strict `codesign` verification. On a fresh machine, run `blood pkg fetch` once before building.

- `blood lint`: **0 findings**.
- `bandage`: **0 findings**, **0.0%** duplicated across 222 files.
- **29/29 VM proofs** passed across 9 `pkg/verify` suites.
- **33/33 live Metal scenarios** passed in the [streaming voice suite](scripts/voice-stream-test.sh).

Three stateful multi-step simulations plus a wrong-click positive control in `pkg/sim` (`sim_dense`, `sim_canvas`, `sim_long`, `sim_control_wrong_click`) exercise the live `run_live` path with a mutable world and ground-truth scorer (**24/24 deterministic digests**, **0/158 wrong actions** across conformance trials, **6/6 anti-vacuous mutations caught**). See [docs/eval.md](docs/eval.md).

Run the voice suite after you install the local models and build the app. Use a test desktop for the live scenarios.

```bash
blood check
BLOOD_RT_SCRUB=1 BLOOD_RT_NOCACHE=1 blood test --engine native
blood lint
blood lint --dead
blood bench -O3
blood-fall eval --trials 2 --seed 42
blood-fall eval --live-omlx
./scripts/voice-stream-test.sh
./scripts/sim-test.sh
```

## Quick Start

### Option 1: Download the macOS App (Recommended)

1. [Download the signed macOS app](https://blood-fall.vercel.app/download) for Apple Silicon Macs running macOS 15 or later. You can also get `BloodFall-arm64.dmg` from [GitHub Releases](https://github.com/rchasman/blood-fall/releases/latest).
2. Open the disk image, drag `BloodFall.app` to **Applications**, then open it from there.
3. In **System Settings > Privacy & Security**, grant **Accessibility** and **Screen Recording**. For voice, allow **Microphone** and, if prompted, **Speech Recognition**.
4. Click the BloodFall menu bar icon and choose **Voice Models…** to download a local voice model (Standard, Lite or Tiny).
5. Choose **Brain > Configure Brain…** to set up a provider. Press **⌘⇧Space** to speak or type.

### Option 2: Install with Homebrew

The Homebrew cask installs both `BloodFall.app` and the `blood-fall` CLI.

```sh
brew install --cask rchasman/tap/bloodfall
```

Open `BloodFall.app` and follow steps 3 to 5 above.

### Option 3: Build from Source

Use an Apple Silicon Mac with macOS 15.0+, Xcode Command Line Tools (Apple Clang 17+) and Blood 0.0.30. For local vision with oMLX, start the server with a vision model.

```bash
git clone https://github.com/rchasman/blood-fall.git
cd blood-fall

# Optional: run once to keep macOS TCC permissions across rebuilds.
./scripts/setup-dev-cert.sh

./scripts/fetch-local-models.sh all

./scripts/install.sh
open ~/Applications/BloodFall.app
```

In **System Settings > Privacy & Security**, grant **Accessibility** and **Screen Recording**. For voice, grant **Microphone** and, if requested, **Speech Recognition**.

## CLI and MCP

```bash
blood-fall status
blood-fall models
blood-fall ax --max 40
blood-fall run "open Safari" --mode dry-run
blood-fall run "click this" --mode guide
blood-fall dsl 'annot circle #2 "Click here"' --mode guide
blood-fall bench --live
blood-fall eval --trials 2 --seed 42
blood-fall eval --live-omlx
blood-fall mcp
```

### Any Brain (BYOB)

In the menu bar, open **Brain: `<model>`** and choose **Configure Brain...**. Select Vercel AI Gateway, OpenAI, Anthropic, Google Gemini, OpenRouter, Local oMLX, Local Ollama or Local LM Studio. For a compatible endpoint, choose Custom OpenAI, Custom Anthropic or Custom Gemini.

Enter the fast model, planner model and API key if required. **Test Connection** sends a short text prompt to the fast model and a synthetic JPEG to the planner. It does not capture your screen or save your changes. Choose **Save** to switch providers without restarting the HUD. A running task keeps its original settings. The next task uses the saved settings, including changes made from the CLI. If you switch from local to cloud, earlier conversation can go to the new provider.

To use an existing Claude Pro/Max, ChatGPT Plus/Pro or OpenCode login, sign in with the corresponding CLI first. Choose `claude-cli`, `codex-cli` or `opencode-cli` without a separate API key. Leave the model unset to use the CLI default. These clients can send turn text to their providers. Codex and OpenCode also receive the latest screenshot when available. Claude Code runs text-only. The CLI's own retention and usage limits apply.

```bash
blood-fall brain discover
blood-fall brain set --provider claude-cli
blood-fall brain show
pbpaste | blood-fall brain set --provider ai-gateway --model google/gemini-4-neon-fast --api-key-stdin
blood-fall run "Find Export" --provider openai --model gpt-6-luna-fast --planner gpt-6.2-sol-fast --mode guide
blood-fall brain reset
```

`brain show` and `status` display the provider, protocol, URL origin, model IDs and key source. Use `--api-key-stdin` to keep the key out of shell history. Settings are in `~/.config/blood-fall/brain.json` (mode `0600`). New keys go to macOS Keychain under `sh.bloodfall.api-key`. Provider environment keys take precedence over Keychain, then legacy keys in the file. Re-enter a legacy key to migrate it. Use `brain set --provider ID --clear-key` to remove a stored key before resetting settings. Reset alone keeps Keychain entries. The `run` flags apply to one task. `brain reset` removes the saved file and restores environment defaults. Use it to clear a corrupt file.

**Release note:** Plain HTTP is restricted to loopback (`127.0.0.1`, `localhost`, `::1`). Remote endpoints require HTTPS.

Without a saved selection, Blood Fall reads the process environment, then `~/.config/blood-fall/env`, `~/.zshenv` and `~/.zshrc`. It checks `AI_GATEWAY_API_KEY`, `OPENAI_API_KEY`, `ANTHROPIC_API_KEY` (or `FX_FABLE_ANTHROPIC_API_KEY`), then `GEMINI_API_KEY` (or `GOOGLE_AI_API_KEY`). Without a cloud key, it uses a detected oMLX model or local Ollama. Select OpenRouter explicitly to use `OPENROUTER_API_KEY`.

- **Environment overrides:** `BLOODFALL_BASE_URL`, `BLOODFALL_API_KEY`, `BLOODFALL_MODEL`, `BLOODFALL_FAST_MODEL`, `BLOODFALL_PLANNER_MODEL`.
- **Local fast model:** Automatic oMLX detection uses `~/.omlx/settings.json` and `~/.omlx/models/`. Set `BLOODFALL_LOCAL_BASE_URL`, `BLOODFALL_LOCAL_API_KEY` or `BLOODFALL_LOCAL_MODEL` to override the defaults. Set `BLOODFALL_LOCAL_OFF=1` to disable automatic detection.
- **Visual decisions:** AI Gateway handles visual `expect`, `when` and `whenever` checks. Set `BLOODFALL_DISABLE_JEV=1` to disable the gateway key for these checks.

### MCP over stdio

Register `blood-fall mcp` with your coding agents, then restart or reload each client:

```sh
blood-fall connect all --dry-run  # Preview changes without writing files
blood-fall connect all            # Update detected clients only
blood-fall connect codex          # Set up one client, creating its config if needed
```

Choose `claude`, `codex`, `cursor`, `fx` or `opencode`. With no target, `connect` defaults to `all`. It looks for each client's configuration directory or file, skips missing clients and leaves unrelated settings intact. Run it again after moving the executable to update its path.

For manual setup in a client that uses `mcpServers`, replace `<you>` with your macOS account name:

```json
{
  "mcpServers": {
    "blood-fall": {
      "command": "/Users/<you>/.local/bin/blood-fall",
      "args": ["mcp"]
    }
  }
}
```

Tools: `run_task`, `get_ax`, `take_screenshot`, `run_dsl`, `get_status`.

## Diagnostics

Run `blood-fall replay` for a six-clock latency table of recent turns. `LoopRing` stops repeated action cycles that make no progress. `LLMResilience` permits retries only before the first model output.

Check `~/.config/blood-fall/live.log` for steps, timings, safe key chords, app names and URL hosts. `log.File` creates the file with mode `0600`, writes one JSON record per line and rotates it at 5 MB (5,000,000 bytes). It keeps three backups, `live.log.1` through `live.log.3`. Typed text, replies, window titles, URL paths and API keys are omitted. Prompts are cut after words such as `type` or `password`.

Set `BLOODFALL_TRACE=<path>` for one schema-v2 JSON timing record per HUD task (including `tier`, `model_ms`, `escalation_reason`, `guard_ms` and `focus_basis`).

Set `BLOODFALL_EVAL_CAPTURE=<absolute-path>` to append opt-in redacted `0600` JSONL eval traces (skipping private windows, blocked apps, secure fields and credential prompts; redacted, not anonymous, see [docs/eval.md](docs/eval.md)).

## Built With & Inspired By

Thank you to the people who built these projects and shared their work.

- [**Blood (`anomalyco/blood`)**](https://github.com/anomalyco/blood): [Blood](https://blood-lang.org/) `0.0.30` provides typed effects, linear ownership and a built-in model checker.
- [**whisper.blood (`Heman10x-NGU/whisper.blood`)**](https://github.com/Heman10x-NGU/whisper.blood) (MIT): Hemant’s Metal kernels and inference pipeline power Whisper Lite.
- [**handy-computer/transcribe.cpp**](https://github.com/handy-computer/transcribe.cpp) (MIT): GGUF model conversions and algorithm reference for Qwen3-ASR and Silero VAD. BloodFall does not bundle the native libraries.
- [**Hex (`anomalyco/hex`, `blood` branch)**](https://github.com/anomalyco/hex/tree/blood): We adapted the pure Blood `declick` filter for transient repair, CoreAudio detection of active media processes, screen vocabulary biasing, the mic watchdog and AirPods stereo handling.
- [**Bandage (`anveld-dev/bandage`)**](https://github.com/anveld-dev/bandage): We use static analysis to check for dead code, unused exports and duplication. The latest scan found 0 issues and 0.0% duplication across 222 files.
- [**Bloodshot (`anomalyco/bloodshot`)**](https://github.com/anomalyco/bloodshot): We rendered the BloodFall launch film with this code-first film studio for Blood.
- [**oMLX (`jundot/omlx`)**](https://github.com/jundot/omlx): With this local inference server for Apple Silicon, `Qwen4-35B-A3B` reached 273 tok/s offline on the M5 Max.
- [**WeSpeaker (`Wespeaker/wespeaker-voxceleb-resnet34-LM`)**](https://huggingface.co/Wespeaker/wespeaker-voxceleb-resnet34-LM): Our pure Blood speaker verification code uses the CC-BY-4.0 ResNet34 weights with macOS Accelerate.

**Desktop agent design:** Skydive and SkydiveLight inspired the clock-8 feedback timing relative to screen capture, versioned annotation visibility, typed delivery receipts, undo barriers and drag handling across displays.

## License

MIT. See [LICENSE](LICENSE).
