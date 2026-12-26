# blood-fall

Use voice or text to control macOS apps. Press **Option+Shift+Space**, then say or type a request. For example, point at a button and say `click this`, or ask where to find Export to see a circle around the control.

**100% pure [Blood](https://blood-lang.org/) 0.0.23.** The app, packages and tests contain 0 `.m`, `.c`, `.h` or `.swift` files. Native macOS bindings use `@c_fn` and `@c_symbol`.

## How a request runs

Ask “Where is Export?” Then ask “What does it do?” Both turns appear in the same conversation. You can also use the CLI or connect an MCP client.

- **Tier 1 (Apple Neural Engine):** When speech starts, the HUD prewarms the active window's Accessibility (AX) controls into a four-window LRU cache (temporary sessions handle deep >51-row shortlists). On turn 0 of a Drive task, an explicit single click or tap can commit through Tier 1 after live target validation, keeping all safety checks intact.
- **Tier 2 (Vision and local oMLX):** Each non-private model request includes a fresh screenshot and AX controls (on Retina displays, use screenshot coordinates for `zoom`). For local inference, configure oMLX with Metal 4 `a8_prefill` and `DFlash2` adaptive drafting on the GPU so the Neural Engine stays free for Tier 1. Stable app hints and conversation text precede the changing screen and clock lines for prefix reuse.
- **HUD:** Drag the two-tier HUD to reposition it. It stays below the display notch. Click the 18 x 18 logo in the menu bar for **Show Last Reply**, **Copy Last Reply** or **Snap HUD to Top Center**.
- **Callouts:** Each line has 18 pt text on a translucent background. `ReadingTime` sets the display time from 4.5 s to 45 s. Hover over a callout to pause the timer.
- **Guide mode:** Ask for a circle, box, arrow or freehand drawing. With `draw`, strokes follow quadratic Bézier curves. Drawings with three or more strokes stay visible for 30 s. `DrawingsOnScreen` lists visible marks in the model context.
- **Windows:** Use `arrange left`, `arrange right`, `arrange full` or `arrange top_left` with any app that supports window positioning through macOS Accessibility (AX). `WindowArranger` uses AX for placement. `DialogReader` adds modal sheets and alerts to the context.
- **Conversation:** The thread is in `~/.config/blood-fall/session.json` (mode `0600`). Older exchanges are summarized on your Mac while the HUD is idle. The timeline includes the active app and window title. Set `BLOODFALL_TIMELINE_OFF=1` to disable sampling.
- **Provider privacy:** Cloud requests can include conversation context, control text and screenshots. A local fast model can run alongside a cloud planner. Check `blood-fall status` before you use sensitive data.

## Voice

With the lid open, use the built-in microphone for input and AirPods for playback. This avoids the lower audio quality of Bluetooth hands-free profile (HFP) call mode. Audio input resumes automatically after a stall. The local `VoicePipeline` uses AudioToolbox VoiceProcessingIO for echo cancellation and an anti-aliasing FIR filter for resampling from 48 kHz to 16 kHz.

Silero VAD v5 measures silence in 32 ms windows. The detector resets after 1 s of idle silence. **Parakeet TDT 0.6B v3 int8** passed **33/33 streaming clips** in the [voice suite](scripts/voice-stream-test.sh). Replies appear as text. For silent operation, set `BLOODFALL_SOUNDS=0` to disable the soft glass cues. There is no text-to-speech output.

## Benchmarks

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

### Local time to first token (TTFT)

- **Gemma 4 E2B:** The built-in Apple Neural Engine (ANE) path took 61 ms standalone and 41 ms for the ambient speech gate.
- **Qwen4-35B-A3B:** With automatic detection of the local oMLX server, text took 79 to 174 ms and vision took 302 ms. The API cost was $0.00.

## Safety

- **Confirm:** Only for irreversible actions such as sending a message, press physical **Tab** after the first 500 ms. Earlier presses are rejected. Press **Esc** to cancel.
- **Stop:** Press **Esc twice**, say **"stop"** or move your mouse.
- **Privacy:** Password manager windows are excluded from screenshots and AX reads. Add app bundle IDs or hosts to your own `~/.config/blood-fall/blocked.txt` to extend the exclusions. Speech classified as an aside stays in RAM only (`HeardAside`).
- **Compile-time checks:** `pkg/core` declares `caps: []` for zero ambient capabilities. The `Guide` and `DryRun` paths omit `Input` from `needs`. A call to `Input.perform` there is a compile error.
- **Single use:** `Input.perform` requires a linear `Approval` token for the exact action. Consumption occurs before checks for expiry, input epoch, action digest and target fingerprint. A stale token cannot be reused.

## Built-in Blood 0.0.23 packages

| Package | Use in blood-fall |
| --- | --- |
| `http`, `http.tls` | Stream SSE replies over persistent HTTPS connections. Cache macOS TLS roots. |
| `motion`, `color` | Animate Blood Mouse and render ink and callouts with CoreGraphics and CoreText. |
| `audio`, `audio.sfx` | Decode WAV files for voice replay and generate glass sound cues. |
| `log` | Write owner-only JSON Lines records and rotate the live log. |
| `verify` | Compare implementation steps with formal models and check progress. |

## Project checks

Verification: **368+ native tests**, **0 lint findings** and strict code signature verification. Six exhaustive `pkg/verify` conformance suites cover the agent, approval, VAD, HUD, context and privacy, `LoopRing`, `HeardAside`, `LLMResilience` and `ClickStats`.

Run the voice suite after you install the local models and build the app. Use a test desktop for the live scenarios.

```bash
blood check
blood test
blood lint
blood lint --dead
blood bench -O3
./scripts/voice-stream-test.sh
./scripts/sim-test.sh
```

## Quick Start

Use an Apple Silicon Mac with macOS 15.0+, Xcode Command Line Tools and Blood 0.0.23. For local vision with oMLX, start the server with a vision model.

```bash
git clone https://github.com/rchasman/blood-fall.git
cd blood-fall

# Optional: keep the same signing identity across builds.
./scripts/make-signing-cert.sh

# For local voice, install Silero, Parakeet and their runtimes.
./scripts/fetch-local-models.sh vad parakeet dylib
# Optional on macOS 27+: install Gemma 4 E2B and LiteRT.
./scripts/fetch-local-models.sh ane litert

./scripts/install.sh
open ~/Applications/BloodFall.app
```

In **System Settings > Privacy & Security**, grant **Accessibility** and **Screen Recording**. For voice, grant **Microphone** and, if requested, **Speech Recognition**.

## CLI and MCP

```bash
blood-fall status
blood-fall ax --max 40
blood-fall run "open Safari" --mode dry-run
blood-fall run "click this" --mode guide
blood-fall dsl 'annot circle #2 "Click here"' --mode guide
blood-fall bench --live
blood-fall mcp
```

### Provider selection

Set variables in the process environment or in `~/.config/blood-fall/env`, `~/.zshenv` or `~/.zshrc`, in that order. The provider order in [main.blood](app/blood-fall/src/main.blood) is:

| Provider | Key | Fast model / planner |
| --- | --- | --- |
| 1. AI Gateway | `AI_GATEWAY_API_KEY` | `openai/gpt-6-luna-fast` / `anthropic/claude-sonnet-5.6` |
| 2. OpenAI | `OPENAI_API_KEY` | `gpt-4.1-mini` / `gpt-4.1` |
| 3. Anthropic | `ANTHROPIC_API_KEY` or `FX_FABLE_ANTHROPIC_API_KEY` | `claude-haiku-4-5-20251001` / `claude-sonnet-4-5-20250929` |
| 4. Gemini | `GEMINI_API_KEY` or `GOOGLE_AI_API_KEY` | `gemini-2.5-flash` / `gemini-2.5-pro` |
| 5. Ollama | No provider key, `http://127.0.0.1:11434/v1` | `qwen3-vl:8b` for both |

- **Provider overrides:** `BLOODFALL_BASE_URL`, `BLOODFALL_API_KEY`, `BLOODFALL_MODEL`, `BLOODFALL_PLANNER_MODEL`.
- **Local fast model:** Automatic oMLX detection uses `~/.omlx/settings.json` and `~/.omlx/models/`. Set `BLOODFALL_LOCAL_BASE_URL`, `BLOODFALL_LOCAL_API_KEY` or `BLOODFALL_LOCAL_MODEL` to override the defaults. Set `BLOODFALL_LOCAL_OFF=1` to disable this path.
- **AI Gateway:** Parallel Jev requests are enabled by default without a local fast endpoint. Use `BLOODFALL_FORCE_JEV=1` to enable them alongside a local endpoint, `BLOODFALL_DISABLE_JEV=1` to disable them or `BLOODFALL_JEV_URL` to change the endpoint.

### MCP over stdio

Replace `<you>` with your macOS account name in the client configuration:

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

Set `BLOODFALL_TRACE=<path>` for one JSON timing record per HUD task.

## License

MIT. See [LICENSE](LICENSE).
