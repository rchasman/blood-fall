# blood-fall

Use voice or text to control macOS apps. Press **Option+Shift+Space**, then say or type a request. For example, point at a button and say `click this`, or ask where to find Export to see a circle around the control.

blood-fall is an open-source desktop agent for Apple Silicon, written in [Blood](https://blood-lang.org/) with Objective-C interfaces to macOS. You can also use the CLI or connect an MCP client.

## How a request runs

The first three tiers run on your Mac with no API charges ($0.00). Cloud access is optional. These times are from an Apple M5 Max with macOS 27.3 and Blood 0.0.23. Time to first token (TTFT) excludes the rest of the model response.

| Tier | When to use it | Measured time |
| --- | --- | --- |
| 0. Reflex (CPU) | Keys, repeated arrow keys, scrolling, shortcuts, known apps, exact control names, `click this` and `export as pdf`. No model call. | 274 ns median match. End-to-end key delivery to macOS: 5 to 19 ms. |
| 1. Control scoring (Apple Neural Engine) | On macOS 27+, use Gemma 4 E2B through CoreAI to match a request to Accessibility (AX) controls. A result of `none` means no match. | 41 to 53 ms warm. A new window requires 230 ms for key/value cache prefill. Warm model load: 5.88 s. |
| 2. Local agent (oMLX) | Use `Qwen4-35B-A3B-oQ4e-mtp` for text or vision, with ANE prefill and a Metal 4 GPU. The `ignore` verb skips speech that is not a command. | Text: 79 to 174 ms TTFT, 127 to 234 ms full turn. Vision at 768 px: 302 ms TTFT, 451 ms full turn. |
| 3. Optional cloud fallback and planner | With AI Gateway and no oMLX, use `openai/gpt-6-luna-fast`. For retries and multi-step tasks such as DOM inspection in DevTools, use `anthropic/claude-sonnet-5.6` with `reasoning_effort: "low"`. | Luna: 500 to 730 ms per full warm turn. |

For example, the local response to `Open 2048` took 234 ms for both lines:

```text
url "https://play2048.co/"
done
```

Cloud requests include the prompt, control text and, when necessary, screenshots. Check `blood-fall status` before you use sensitive data. A local fast model can run alongside a cloud planner.

## Voice

Voice processing is local by default ($0.00 in API charges).

- **Speech detection:** The Blood implementation in `vad.blood` and `sherpa.blood` uses Silero VAD v5 with 512-sample frames (32 ms), 500 ms of pre-roll and a reset after 1 s of silence. Adaptive RMS detection is the fallback.
- **Echo cancellation:** Use Apple hardware voice processing through `AVAudioInputNode` with minimal audio ducking. On a nine-channel MacBook Pro input, only channel 0 is used. Plain microphone input is the fallback.
- **Transcription:** Local Whisper Large v3 Turbo on Metal took 130 to 162 ms warm. The filters in `bf_stt.m` exclude digital silence and results with `no_speech_prob >= 0.55`. To stream audio to `microsoft/mai-transcribe-2-streaming` instead, set `BLOODFALL_STT=mai-streaming`.
- **Microphone:** Recording pauses on screen lock, display sleep, Mac sleep or 10 minutes of inactivity. It resumes on unlock.

## Screen and input

Accessibility is the first source of control names and locations. The AX cache uses `AXObserver`. For Electron apps, the AX interface uses `AXManualAccessibility`. Screenshots are taken only on demand, so there is no idle screen-sharing indicator. Use `zoom x,y,w,h` for a Retina crop. Store app-specific notes in `~/.config/blood-fall/notes/<bundle_id>.md`.

Blood Mouse is a separate cursor. Where available, `AXPress` activates the control directly. After a pointer action, your physical pointer returns to its previous position. A hollow red crosshair marks the last action.

In Guide mode, use `annot circle`, `annot box` or `annot arrow` for thin, animated crimson strokes. The overlay also includes pinned smoked-glass labels, directional swipe arrows and keycap badges for safe shortcuts.

## Safety

- **Confirm:** For one-way actions such as sending a message or deleting a file, press physical **Tab** after the first 500 ms. Earlier presses are rejected. Press **Esc** to cancel.
- **Stop:** Press **Esc twice**, say **"stop"** or move your mouse.
- **Privacy:** Password manager windows are excluded from screenshots and AX reads.
- **Compile-time checks:** `pkg/core` declares `caps: []` for zero ambient capabilities. The `Guide` and `DryRun` paths omit `Input` from `needs`. A call to `Input.perform` there is a compile error.
- **Single use:** `Input.perform` requires a linear `Approval` token for the exact action. Consumption occurs before checks for expiry, input epoch, action digest and target fingerprint. A stale token cannot be reused.

Blood compiler checks apply to Blood code. The Objective-C shims and third-party runtime libraries are outside these checks.

## Workspace Layout

| Path | Contents |
| --- | --- |
| `workspace.blood` | Workspace definition |
| `pkg/core/src/` | Micro-DSL and SSE parsers, tile differences, reflexes, `vad`, `ax_score`, `head_policy`, approvals, agent loop and MCP |
| `pkg/macos/src/` | macOS service implementations and pure Blood FFI modules: `dl.blood`, `sherpa.blood` and `ane.blood` |
| `pkg/macos/csrc/` | Eight Objective-C ARC shims: `bf_ax.m`, `bf_capture.m`, `bf_core.m`, `bf_input.m`, `bf_net.m`, `bf_stt.m`, `bf_ui.m`, `bf_ws_stt.m` |
| `app/blood-fall/` | CLI, MCP stdio server, live benchmarks, voice and overlay launcher |
| `scripts/` | Model downloads, build, signing, installation and desktop scenarios |

The FFI works in both directions. In `sherpa.blood`, the `@export("bf_silero_*")` entry points use the C ABI. Calls from `bf_ui.m` use `dlsym` to locate those functions.

## Measured Benchmarks

Apple M5 Max, macOS 27.3, Blood 0.0.23. Run `blood bench` for the `fall.core` measurements at `-O3`. RSS is resident memory, separate from disk size.

| Benchmark | Median | p95 | Throughput | RSS |
| --- | ---: | ---: | ---: | ---: |
| `bench_simd_tile_diff` (16x9 NEON, 0 heap allocations) | 104.1 ns | 111.6 ns | 9,836.7 MB/s | 1.9 MiB |
| `bench_dsl_parse` (Micro-DSL line) | 114.3 ns | 126.3 ns | 323.6 MB/s | 1.9 MiB |
| `bench_sse_parse` (SSE with split UTF-8) | 134.9 ns | 153.8 ns | 363.3 MB/s | 1.8 MiB |
| `bench_policy_classify` (safety policy) | 200.4 ns | 227.5 ns | n/a | 1.8 MiB |
| `bench_reflex_match` (command match) | 274.3 ns | 290.3 ns | n/a | 1.8 MiB |

### Desktop measurements

| Operation | Time |
| --- | ---: |
| AX cache hit | 0.001 ms |
| Uncached AX read | 25.6 ms |
| Key delivery to macOS | 5 to 19 ms |
| Warm AX control scoring | 41 to 53 ms |
| Warm local transcription | 130 to 162 ms |

### Size on disk

Build flags: `--opt 3 --lto thin`. Model weights and oMLX are separate.

| Artifact | Size |
| --- | ---: |
| `~/.local/bin/blood-fall` | 1.7 MB |
| Base `BloodFall.app` without optional runtimes | ~2.0 MB |
| `BloodFall.app` with all four signed runtimes | 70 MB |

The full bundle includes `liblitert-lm.dylib` (31M), `libLiteRtDispatch_AppleCoreAI.dylib` (947K), `libonnxruntime.dylib` (27M) and `libsherpa-onnx-c-api.dylib` (6.7M) in `Contents/Frameworks/`.

## Project checks

Blood 0.0.23: 149 passing tests and 0 lint findings. The separate `scripts/sim-test.sh` suite runs 12 live desktop scenarios. Use a test desktop for that suite.

```bash
blood check
blood test
blood lint
blood lint --dead
./scripts/sim-test.sh
```

## Quick Start

Use an Apple Silicon Mac with macOS 15.0+, Xcode Command Line Tools and Blood 0.0.23. Tier 1 requires macOS 27+ and CoreAI. Tier 2 requires a running oMLX server with a local model.

```bash
git clone https://github.com/rchasman/blood-fall.git
cd blood-fall

# Optional: keep the same signing identity across builds.
./scripts/make-signing-cert.sh

# Optional: install Silero and its runtimes.
./scripts/fetch-local-models.sh vad dylib
# Optional on macOS 27+: install Gemma 4 E2B and LiteRT.
./scripts/fetch-local-models.sh ane litert

./scripts/install.sh
open ~/Applications/BloodFall.app
```

For Tier 1, the model file is `gemma-4-E2B-skyfall_coreai_4k.litertlm`. For local Whisper, install `whisper-cpp` with Homebrew and put `ggml-large-v3-turbo-q5_0.bin` in `~/.config/blood-fall/models/`. To use other paths, set `BLOODFALL_WHISPER_LIB` and `BLOODFALL_WHISPER_MODEL`.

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

Check `~/.config/blood-fall/live.log` for steps, timings, safe key chords, app names and URL hosts. Access is restricted to the owner. At HUD startup, the log is trimmed to 2,000 lines. Typed text, spoken replies, window titles, URL paths and API keys are omitted. Prompts are cut after words such as `type` or `password`.

Set `BLOODFALL_TRACE=<path>` for one JSON timing record per HUD task.

## License

MIT. See [LICENSE](LICENSE).
