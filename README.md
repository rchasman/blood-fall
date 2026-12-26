# blood-fall

Use voice or text to control macOS apps. Press **Option+Shift+Space**, then say or type a request. For example, point at a button and say `click this`, or ask where to find Export to see a circle around the control.

**100% pure [Blood](https://blood-lang.org/) on Blood 0.0.23.** The app, packages and tests (`app/`, `pkg/` and `tests/`) contain 0 lines of C, Objective-C or Swift. The app calls macOS frameworks and local inference libraries through Blood's foreign function interface.

## How a request runs

Ask “Where is Export?” Then ask “What does it do?” The HUD keeps both turns in the same conversation. You can also use the CLI or connect an MCP client.

- **Tier 1 (Apple Neural Engine):** When speech starts, the HUD tries to prefill the active window’s Accessibility (AX) controls. A four-window cache evicts the least recently used window. A task-specific shortlist for a control beyond the first 51 rows uses a temporary session. On the first turn of a Drive task, an explicit single click or tap can use Tier 1 even with a screenshot. A confident pick from a complete AX snapshot must pass a live target check before Tier 2 stops. The usual safety checks still apply.
- **Tier 2 (vision):** When available, the model receives a fresh screenshot and AX controls. The current image width limit is 1280 px. The planner target is 1440 px. For local inference, configure oMLX to use Metal 4 `a8_prefill` and `DFlash2` adaptive drafting on the GPU. This leaves the Neural Engine free for Tier 1. Stable app hints and conversation text precede the changing screen and time so oMLX can reuse the prompt prefix.
- **Conversation:** The HUD saves the thread in `~/.config/blood-fall/session.json` with mode `0600`. A passive timeline records the active app and window title. Set `BLOODFALL_TIMELINE_OFF=1` to disable sampling. While the HUD is idle, older exchanges are condensed into a rolling brief on your Mac.
- **Guide mode:** Ask for a circle, box, arrow or freehand crimson ink (`draw`). Live text appears in 18 pt type with a separate semi-transparent background for each line. Blood Mouse marks the target without moving your physical cursor permanently.
- **Provider privacy:** A cloud model can receive conversation context, control text and screen images. Check `blood-fall status` before you use sensitive data. A local fast model can run alongside a cloud planner.

## Voice

The pure Blood `VoicePipeline` processes microphone input locally. Apple’s AudioToolbox `VoiceProcessingIO` (VPIO) provides hardware acoustic echo cancellation (AEC). Silero VAD v5 detects speech. **Parakeet TDT 0.6B v3 int8** transcribes it.

Parakeet passed **36/36 streaming scenarios** in a run with 12 recordings split into 10 ms, 100 ms and random chunks. The [streaming suite](scripts/voice-stream-test.sh) covers quiet speech, silence, noise and multiple commands in one recording.

## Safety

- **Confirm:** Only for irreversible actions such as sending a message, press physical **Tab** after the first 500 ms. Earlier presses are rejected. Press **Esc** to cancel.
- **Stop:** Press **Esc twice**, say **"stop"** or move your mouse.
- **Privacy:** Password manager windows are excluded from screenshots and AX reads.
- **Compile-time checks:** `pkg/core` declares `caps: []` for zero ambient capabilities. The `Guide` and `DryRun` paths omit `Input` from `needs`. A call to `Input.perform` there is a compile error.
- **Single use:** `Input.perform` requires a linear `Approval` token for the exact action. Consumption occurs before checks for expiry, input epoch, action digest and target fingerprint. A stale token cannot be reused.

## Built-in Blood 0.0.23 packages

| Package | Use in blood-fall |
| --- | --- |
| `http`, `http.tls` | Stream model replies as server-sent events (SSE) over HTTPS. |
| `motion`, `color` | Animate Blood Mouse and render ink and callouts with CoreGraphics and CoreText. |
| `audio` | Decode WAV files for replay through the same voice pipeline as the AudioToolbox input. |
| `log` | Write owner-only JSON Lines records and rotate the live log. |
| `verify` | Run TLA+-style model checks for the agent, voice activity detection (VAD), HUD and context. `conform` compares implementation steps with the model. `liveness` checks progress. |

## Project checks

Run the voice suite after you install the local models and build the app. Use a test desktop for the live scenarios.

```bash
blood check
blood test
blood lint
blood lint --dead
blood bench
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

Check `~/.config/blood-fall/live.log` for steps, timings, safe key chords, app names and URL hosts. `log.File` creates the file with mode `0600`, writes one JSON record per line and rotates it at 5 MB (5,000,000 bytes). It keeps three backups, `live.log.1` through `live.log.3`. Typed text, spoken replies, window titles, URL paths and API keys are omitted. Prompts are cut after words such as `type` or `password`.

Set `BLOODFALL_TRACE=<path>` for one JSON timing record per HUD task.

## License

MIT. See [LICENSE](LICENSE).
