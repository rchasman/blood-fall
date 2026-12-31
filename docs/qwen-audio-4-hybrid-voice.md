# Qwen-Audio-4 Hybrid Voice and TTS Design

## Goal

Evaluate and specify an optional cloud Hybrid voice layer for BloodFall using Alibaba Cloud Model Studio's **Qwen-Audio-4** family (`qwen-audio-4-live`, `qwen-audio-4-tts`, `qwen-audio-4-asr-streaming`), while preserving BloodFall's offline-first local voice stack, fail-closed privacy boundaries, and single-use linear `Approval` execution invariants.

This document is a design specification. BloodFall's default voice path remains 100% local Pure Blood (`Silero VAD v6.2` + `WeSpeaker ResNet34` + `Qwen3-ASR-1.7B` / `WhisperLite` / `TinyASR`).

## Model Studio / QwenCloud Protocol Summary (Dec 31, 2026)

Sources:
- [Qwen-Audio-Live docs](https://www.alibabacloud.com/help/en/model-studio/qwen-audio-live)
- [Qwen-Audio-TTS WebSocket API](https://www.alibabacloud.com/help/en/model-studio/qwen-audio-tts-websocket-api)
- [Qwen-Audio-ASR-Streaming WebSocket API](https://www.alibabacloud.com/help/en/model-studio/qwen-audio-asr-streaming-websocket-api)
- [QwenCloud Live guide](https://docs.qwencloud.com/developer-guides/speech/qwen-audio-live)

| Model | Endpoint | Auth | Audio Format | Pricing (Dec 2026) |
| --- | --- | --- | --- | --- |
| `qwen-audio-4-live` | `wss://ap-southeast-1.maas.qwencloudapi.com/api-ws/v1/live?model=qwen-audio-4-live` (or workspace-scoped `wss://{WorkspaceId}.ap-southeast-1.maas.aliyuncs.com/api-ws/v1/live?model=qwen-audio-4-live`) | `Authorization: Bearer $DASHSCOPE_API_KEY` | In: 16 kHz, 16-bit LE mono PCM (base64 640-byte / 20 ms frames). Out: 24 kHz, 16-bit LE mono PCM + transcript deltas. | [Singapore](https://help.aliyun.com/en/model-studio/model-pricing): active 0.004740 CNY/s (0.2844 CNY/min, ~$0.04/min); standby 0.002370 CNY/s (0.1422 CNY/min). |
| `qwen-audio-4-tts` | `wss://{WorkspaceId}.ap-southeast-1.maas.aliyuncs.com/api-ws/v1/inference` | `Authorization: Bearer $DASHSCOPE_API_KEY` | Streaming text (`run-task` -> `continue-task` -> `finish-task`) to binary audio chunks. | ~1.46 CNY / 10,000 chars |
| `qwen-audio-4-asr-streaming` | `wss://{WorkspaceId}.ap-southeast-1.maas.aliyuncs.com/api-ws/v1/inference` | `Authorization: Bearer $DASHSCOPE_API_KEY` | Binary 16 kHz, 16-bit LE mono PCM -> `result-generated` events. | $1.68 / 1,000 min (non-streaming AA-WER #1 at 1.58%) |

## Speech tiers

### Tier 0 (Local Offline System Voice)

Speech is off by default. Set `BLOODFALL_TTS=1` to enable the default local backend, `AVSpeechSynthesizer` in `pkg/macos/src/speech_sys.blood`. It requires 0 extra model weights, 0 extra dylibs and 0 network access. Keep the standalone LLaDA3.0-Live Talker (`2.14-2.83 GB` GGUF) as a long-term probe only if it beats Tier 0 during live oMLX decode.

### Playback rules for all tiers

- Keep the microphone open for user commands such as `stop`. Use VPIO echo cancellation with TTS output as the reference signal. Never apply own-cue masking (`sfx_mask`) to multi-second speech. Track playback separately from turn state. Keep the echo-tail state for `350 ms` after output stops.
- On local Silero VAD barge-in or Push-to-Talk, stop synthesis locally and flush the audio queue immediately (`< 100 ms`). Retire the `task_id` / `utterance_id` and discard late chunks locally. `finish-task` ends remote input. Do not rely on it to abort playback.
- TTS saying `stop` or `yes` must never trigger a reflex or approve an action. During playback, only Tab can approve. After clean completion, Push-to-Talk (PTT) may approve inside the echo tail. Tier 0 credits one synthetic bounded chunk only after observed playback completes and meets a minimum duration of 25 ms per character, bounded to 250 through 2,000 ms. `pkg/core/src/voice_turn.blood` implements the playback ledger with a `400 ms` lookahead cap. Its model-checked `voice_prompt_key_details_heard` check rejects approval unless the key prompt details actually played. Live `VoiceSession.route_confirmation` applies this check to spoken prompts bound to the armed confirmation token. Playback must start and finish cleanly, even for Push-to-Talk. Interrupted, failed or private prompts cannot be approved by voice. Unspoken confirmations retain the existing owner and token checks. The playback ledger does not replace the single-use `Approval`.
- Do not classify our TTS as external media. Pause voiceprint learning throughout playback and the echo tail.

### Tier 1 (Opt-In Cloud Streaming TTS): `qwen-audio-4-tts`

Use cloud speech for short confirmations, clarifying questions and walkthrough summaries without changing local ASR or planning.

- **Activation:** Opt-in only (`BLOODFALL_TTS_BACKEND=qwen4` + `DASHSCOPE_API_KEY` + `DASHSCOPE_WORKSPACE` / `BLOODFALL_QWEN_AUDIO_URL`). Never runs when `BLOODFALL_CLOUD_STT=0` or in All-Local mode.
- **Transport:** Pure Blood RFC 6455 WebSocket client built directly on Blood's standard `tls.io` package (zero external dylibs, zero non-Blood files). Reuse one persistent WebSocket per session across tasks, with a fresh UUID `task_id` per utterance.
- **Audio playback & echo safety:**
  - Play decoded 24 kHz PCM via CoreAudio (`AudioUnit` / `AudioQueue` in `pkg/macos/src/audio_sys.blood`).
  - Apply the shared playback rules before accepting any response to a spoken prompt.
- **Privacy invariant:** Never send text from blocked/private apps, Secure Input fields, lock/sleep states, or raw `AXDocument` buffers to TTS. Only speak sanitized agent callout text after privacy filtering.

### Tier 2 (Deferred Full-Duplex Conversational Agent): `qwen-audio-4-live` in Client Delegation Mode

`qwen-audio-4-live` natively supports full-duplex dialogue (`turn_detection.type = "duplex"`) with **Client delegation mode** (`session.delegation.type = "client"`). This aligns directly with BloodFall's real-time agent invariants:

1. **Voice front-end (`qwen-audio-4-live`):** Handles continuous listening, natural pauses, spoken acknowledgements, barge-in, and mid-task updates while the desktop task executes in the background.
2. **Authoritative execution back-end (BloodFall `pkg/core` + `pkg/macos`):**
   - `qwen-audio-4-live` NEVER receives raw desktop control authority. Every delegated tool request enters BloodFall's existing planner/policy gate and requires a fresh single-use linear `Approval` token checked against live `(bundle, PID, window_id, modal_id)`.
   - Deterministic reflex commands (`stop`, `cancel`, `left`, `down`, `undo`) stay local: local Silero VAD + reflex/barge-in cancels active desktop actions in milliseconds without waiting for a cloud round-trip.
   - Mid-turn desktop shifts (focus change, modal open, AX invalidation) notify the live session as structured progress/cancellation updates so the voice layer tells the user what changed instead of narrating an obsolete plan.
3. **Standby & cost control:** Request standby after 10 s of silence. The half rate starts at `session.paused`, not when audio stops. Close the connection on HUD hide, screen lock, sleep, Secure Input, or blocked app focus.

## Alternative Tier-2 Comparator: MOSS-Live 1.1 (Dec 31, 2026)

The [MOSS-Live WebSocket API Reference](https://platform.moss.cn/en/docs/reference/moss-live) (accessed Dec 31, 2026) specifies `wss://api.moss.cn/v1/realtime?model=moss-live-1.1`.

- **Developer API pricing:** The [BlockBeats / MOSI API disclosure](https://en.theblockbeats.news/flash/385429) (Dec 30, 2026) lists 0.25 RMB/min for active voice only, 0.40 RMB/min for active audiovisual input (screen or camera), and 0.08 RMB/min for audiovisual standby. The [MOSS rate card](https://platform.moss.cn/en/pricing) lists voice standby separately at 0.05 RMB/min.
- **Public full-duplex benchmark:** [AV-DuplexBench](https://arxiv.org/abs/2612.11004) (Dec 7, 2026, Table 4) reports an overall interaction score (OIS) of 51.8 for `Moss-live` (exact minor version not stated in the paper), 50.9 for Gemini-4-Live, and 28.7 for Qwen3.8-Omni-Flash (an earlier Qwen model, not `qwen-audio-4-live`). All systems struggled with visual cues while speaking. `Moss-live` scored 13.3 on `Spk x Vis`.
- **Vendor benchmarks:** [OpenMOSS/MOSS-Live](https://github.com/OpenMOSS/MOSS-Live) (accessed Dec 31, 2026) reports FDB v1.5 response rates of 0.00% for user backchannels, 2.00% for speech directed at someone else, and 10.00% for background speech. On FDB v3, tool-use success was 51.00% and response latency was 2.36 s.
- **Desktop control:** The [Mossdive launch blog](https://www.moss.cn/blog/mossdive-full-duplex-realtime-computer-use-assistant) (Dec 30, 2026) shows MOSS-Live driving macOS in 1x videos. No independent computer-use benchmark was available as of Dec 31, 2026. Treat these demos as unverified vendor claims.

**MOSS protocol features worth adopting:**

- **Async tasks:** Use `async_query` for reads and `async_effect` for changes. Track `arguments_sha256` per revision. Send `task_id` and `expected_revision` with `session.tool_task.revise` or `session.tool_task.cancel`. Handle `response.function_call.cancel_requested` separately from a voice interruption.
- **Client delegation:** Send silent facts through `session.thinking.append`. Use `session.commentary.append` for progress that the agent can speak or show on the HUD.
- **Standby and sensitivity:** `idle_timeout_s` sets the idle period. Set `wake_policy.type` to `speech` to pause visual checks or `speech_and_vision` to check frames at a low rate. The scenario preset (`eager | normal | cautious`) controls when the assistant joins a conversation.

## Blood Fall Tier-2 Protocol Requirements (Provider-Agnostic)

`pkg/core/src/voice_turn.blood` owns backend-neutral turn, CAS revision and approval invariants. The planned `pkg/core/src/qwen_audio_proto.blood` adapter and every other Tier-2 provider adapter only encode and parse provider wire frames. They delegate all state transitions to `voice_turn.blood`. The following requirements apply across providers:

1. **Compare-and-swap (CAS) revisioning:** Every delegated task carries `(task_id, revision, call_id, arguments_sha256)`. Compare `expected_revision` with the local revision and apply the update atomically. Reject a stale revision with `tool_task_conflict` and zero side effects.
2. **Idempotent `call_id` deduplication and precedence:** Check local stop state and `expected_revision` before deduplicating. If a task was stopped or superseded, reject late calls and resolve shared pending calls as cancelled. Otherwise, if a repeated `call_id` has the same `arguments_sha256`, return the cached result without executing the call again (or share the pending result if still running). Reject a different hash for the same `call_id` as a protocol violation.
3. **Canonical argument hashing:** Encode arguments using full [RFC 8785 (JCS) canonical JSON](https://www.rfc-editor.org/rfc/rfc8785) (UTF-16 code-unit key order, RFC 8785 number and string serialization, no insignificant whitespace) and set `arguments_sha256` to the SHA-256 digest of the UTF-8 bytes. Verify the provider's exact hashing rule before comparing remote digests against local digests.
4. **Queries, effects, and approval binding:** Derive `read_only` from Blood Fall's local tool registry, never from the provider's tool flag. An `async_query` (`read_only: true`) must never mutate state and must pass all fail-closed privacy gates. An `async_effect` (`read_only: false`) must always pass the local policy gate, bind its single-use linear `Approval` token to `(task_id, revision, arguments_sha256)` as well as live `(bundle, PID, window_id, modal_id)`, and recheck and consume the token atomically before execution.
5. **Local stop precedence:** On any local stop or cancel (`Esc` twice, spoken `"stop"`, or mouse takeover), immediately advance the local task revision and stop execution. Do not wait for the cloud. Reject late tool calls and revisions for the stopped task.
6. **Bounded sensitivity:** The `eager | normal | cautious` presets control only whether to admit non-command speech. They must never weaken stop handling, privacy exclusions, confirmation checks, or approval gates.

## Proposed Pure Blood Module Boundaries

| Module | Layer | Responsibility |
| --- | --- | --- |
| `pkg/core/src/voice_turn.blood` | `pkg/core` (`caps: []`) | Own backend-neutral turn and delegation state, CAS revision checks, approval invariants, standby policy and privacy gates. Use one causal timeline for input, playback, goal revisions, approvals and actions. Track `Listen`, `Silence`, `Response` and `Backchannel`. Classify updates as `Cancel`, `Replace`, `Amend`, `Append`, `Unrelated` or `Ambiguous`. Bind each `Approval` to its goal revision and invalidate it when that revision changes. Maintain a `400 ms` playback ledger of actual output, not queued text. |
| `pkg/core/src/qwen_audio_proto.blood` | `pkg/core` (`caps: []`) | Encode and parse Model Studio wire frames only. Delegate state transitions to `voice_turn.blood`. |
| `pkg/core/src/qwen_audio_proto_tests.blood` | `pkg/core` (`caps: []`) | Test protocol round-trips and malformed-event rejection. |
| `pkg/macos/src/ws_sys.blood` | `pkg/macos` | Minimal Pure Blood RFC 6455 WebSocket framing over `tls.io` (client masking, text/binary frames, ping/pong, clean close). |
| `pkg/macos/src/qwen_audio_tts.blood` | `pkg/macos` | Tier 1 persistent `qwen-audio-4-tts` streaming client + CoreAudio playback queue with instant barge-in flush. |
| `pkg/macos/src/qwen_audio_live.blood` | `pkg/macos` | Tier 2 `qwen-audio-4-live` full-duplex session bridged to `ui_voice.blood` and the local `Approval`-gated action loop. |

## Verification Plan Before Shipping Either Tier

1. **Core protocol & privacy proofs (`pkg/core`, `caps: []`):** Unit tests proving zero audio/text leaves the state machine when Secure Input, screen lock, or a blocked app is active, and proving delegated requests cannot bypass linear `Approval` tokens.
2. **Offline guarantee:** `scripts/voice-stream-test.sh` continues to pass under `sandbox-exec (deny network*)` with default local voice settings.
3. **Live latency & barge-in benchmark (when `DASHSCOPE_API_KEY` is present):** Measure time-to-first-audio-byte (TTFAB) for `qwen-audio-4-tts` and barge-in stop latency (target < 100 ms local CoreAudio flush).
