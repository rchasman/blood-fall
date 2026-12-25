<p align="center">
  <img src="assets/logo-banner.png" alt="blood-fall: a stupidly fast macOS desktop agent written in Blood" width="760">
</p>

# blood-fall

Open-source native macOS voice and screen agent written in **Blood** (`blood 0.0.19`) with a thin Objective-C ARC macOS shim. Built to be smaller, faster, and statically safer than OpenAI Skydive, Freefall, and Swift-only desktop agents.

MIT licensed. 1.0 MB native CLI binary. 1.2 MB `BloodFall.app` bundle. Zero Python. Zero Electron.

## Why Blood

Desktop agents ask for the highest privileges on a Mac (Screen Recording and Accessibility). Blood lets the compiler enforce the safety invariants instead of relying on runtime discipline:

1. **Zero-capability core (`caps: []`):** `pkg/core` declares `caps: []` in `package.blood`. The compiler guarantees the Micro-DSL parser, SSE parser, SIMD frame-delta kernel, reflex router, safety policy, MCP JSON-RPC router, and agent loop have zero ambient filesystem, network, process, or FFI access.
2. **Compile-time read-only modes:** `Desktop` is strictly read-only. Every mutation (`click`, `type`, `key`, `ax_press`, `ax_set_value`, `menu`, `open_app`, `open_url`) lives in `service Input`. Both `run_readonly` (`Guide` and `DryRun` modes) and `execute_readonly_action` omit `needs { Input }`, so the compiler proves they can never inject input.
3. **Linear single-use approvals (`linear struct Approval`):** `Input.perform` accepts only a linear `Approval` token owning the exact approved `Action`, bound to a payload digest, live target fingerprint, monotonic input epoch, nonce, and expiry. It is minted only inside `fall.core` after policy checks and physical confirmation (with a 500 ms anti-accidental-approval guard), and consumed unconditionally on both success and stale-target failure.
4. **Zero-allocation NEON SIMD hot paths:** `count_changed_tiles_simd` uses `std.simd.u8x16` (`sat_sub`, `in_range`, `boolx16.bitmask`) to diff 16x9 screen tile signatures in **29.94 ns** (34.2 GB/s), enforced by `@budget(max_heap_allocs: 0)`.
5. **Private FFI boundary:** `priv extern service MacosC` is isolated inside `pkg/macos`. Blood calls C; C never calls Blood. Apple's native `NSURLSession` provides HTTP/2 keep-alive streaming and system TLS (avoiding Blood's unaudited pre-alpha `pkg/tls`).

## Workspace Layout

```text
workspace.blood
pkg/
  core/          caps: []  (action, approval, services, dsl, sse, delta, reflex, policy, gate, agent, thread, trace, mcp, fakes)
  macos/         ffi       (private MacosC + Live layers + 6 Objective-C ARC shims: bf_core, bf_ax, bf_capture, bf_input, bf_net, bf_ui)
app/
  blood-fall/    entry     (CLI, MCP stdio server, live bench, native HUD/overlay/voice launcher)
scripts/         bundle-macos.sh, make-signing-cert.sh, install.sh
```

## Measured Benchmarks

Measured on Apple M5 Max (128 GB, macOS 27.3).

### Core Engine (`blood bench`, `-O3`)

| Benchmark | Median | p95 | Throughput | Peak RSS |
| --- | ---: | ---: | ---: | ---: |
| `bench_simd_tile_diff` (16x9 NEON, 0 allocs) | 29.94 ns | 30.84 ns | 34.2 GB/s | 1.9 MiB |
| `bench_sse_parse` (UTF-8 split SSE) | 94.07 ns | 99.70 ns | 520.9 MB/s | 1.8 MiB |
| `bench_dsl_parse` (streaming Micro-DSL) | 134.90 ns | 174.80 ns | 274.3 MB/s | 1.9 MiB |
| `bench_reflex_match` (instant command) | 194.30 ns | 204.30 ns | - | 1.9 MiB |
| `bench_policy_classify` (SafetyGuardian) | 219.90 ns | 226.10 ns | - | 1.9 MiB |

### End-to-End Desktop (`blood-fall bench --live`)

| Metric | Measured Result |
| --- | --- |
| Instant reflex (`open Safari`, dry-run) | < 1 ms (`Reflex 0ms`) |
| Live Accessibility capture (100 interactive controls) | 16.0 ms median |
| Live ScreenCaptureKit cold single-shot (with password-manager exclusion) | 62.0 ms median (133 KB JPEG; < 1 ms when `SCStream` hot) |
| Live Model AX warm (`deepseek/deepseek-v4.1-flash-1214-ultrafast`) | 389 to 450 ms TTFT |
| Live Model AX + real JPEG warm | 405 to 436 ms TTFT (0 to 2 ms decode) |
| Binary / App bundle size (`--opt 3 --lto thin`) | 1.0 MB CLI / 1.2 MB `BloodFall.app` |

## Features

- **Hybrid AX-first + smart vision gating:** Indexes interactive controls on a dedicated serial queue (filtering layout containers), supports `"click this"` cursor targeting and `menu "Export as PDF"` menu invocation by name, and attaches screenshots only when AX is sparse or visual context is needed (`need_vision` escape hatch).
- **Streaming Micro-DSL + multi-action batching:** Executes each complete `\n`-terminated command while the model streams the next line, drops truncated tails on abnormal stops, and escalates to a frontier planner with the executed-action log on failure.
- **Four modes:** `Drive`, `Background` (AX-only, never hijacks cursor), `Guide` (click-through circles/boxes/arrows/labels, compile-time Input-free), `Dry-Run` (compile-time Input-free).
- **Hardened safety:** Password-manager windows excluded from both ScreenCaptureKit frames and Accessibility reads; live `focused_context()` check before keyboard input; terminal `return`/`enter`/`ctrl+j`/`ctrl+m` always require confirmation; `.defaultTap` swallows `Ctrl+Option+Return` (after 500 ms guard) and `Esc` without leaking keys; `Esc` x2 emergency stop; physical mouse takeover; `IsSecureEventInputEnabled()` guard.
- **Native macOS HUD + Voice + MCP:** Non-activating floating frosted-glass `NSPanel`, click-through multi-display overlay, `Option+Shift+Space` global hotkey, on-device `SFSpeechRecognizer`, and stdio JSON-RPC 2.0 MCP server (`blood-fall mcp`).

- **Conversation thread:** The HUD sends the last six requests with their replies, actions and windows to the model as one block. Say `new conversation`, or wait ten minutes, to clear it.
- **Live sessions:** `play with me`, `keep playing`, `play 2048` and `keep watching` start one. A `watch` calls the model only when the screen changes or you speak, and ends after ten idle minutes.

## Quick Start

Requirements: Apple Silicon Mac, macOS 15+, Blood `0.0.19` (`/opt/homebrew/bin/blood`), Xcode Command Line Tools.

```bash
git clone https://github.com/rchasman/blood-fall.git
cd blood-fall

# Optional: create a local signing cert so macOS permissions survive rebuilds
./scripts/make-signing-cert.sh

# Build with --opt 3 --lto thin and install ~/Applications/BloodFall.app + ~/.local/bin/blood-fall
./scripts/install.sh

# Launch the menu-bar HUD and overlay
open ~/Applications/BloodFall.app
```

Grant **Accessibility** and **Screen Recording** once in **System Settings > Privacy & Security** (plus **Microphone** and **Speech Recognition** for voice).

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

Auto-detected provider order: `AI_GATEWAY_API_KEY`, `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY` / `GOOGLE_AI_API_KEY`, local Ollama (`http://127.0.0.1:11434/v1`). Overrides: `BLOODFALL_MODEL`, `BLOODFALL_PLANNER_MODEL`, `BLOODFALL_BASE_URL`, `BLOODFALL_API_KEY`.

MCP server config:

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

Every run appends to `~/.config/blood-fall/live.log` (owner-only, trimmed to 2,000 lines when the HUD starts). It records steps, timings, safe key chords, app names and URL hosts. It leaves out typed text, spoken replies, window titles, URL paths and API keys. A prompt is cut after words such as `type` or `password`.

Set `BLOODFALL_TRACE=<path>` to also write one JSON timing row for each HUD task.

## Development

```bash
blood test
blood check
blood lint
blood lint --dead
blood bench
```

## License

MIT. See [LICENSE](LICENSE).
