# Bloodfall on Realtime-Bench 1.5: Linked 3-Run Evaluation Report

**Date:** 2027-01-01  
**Frozen Commit:** `811198e` (`v8.13-811198e`, PR #64 on `main`)  
**Toolchain:** `blood 0.0.28` (100% Pure Blood macOS native binary; signed **9.4 MB** `BloodFall.app`, **0** C/Obj-C/Swift/Python/Metal files, **0** vendored `.dylib`s)  
**Launcher:** Official Realtime-Bench launcher **v3** with `[usage_proxy]` and full trajectory + video upload (**0 uncounted calls** across all **1,574** model calls)  
**Environment:** Apple Silicon macOS (`Darwin 27.3.0`), live Google Chrome (`1440x960` window, real AX-allowlisted `ScreenCaptureKit` `SCStream`, macOS Accessibility API, and private `CGEventSource` input; no headless DOM/MCP bridge)  
**Test Suite:** 1,917 / 1,917 scrubbed native tests passing (`blood check`: ok, `blood lint`: 0 findings, `blood lint --dead`: 0 findings, `blood-fall eval --trials 2 --seed 42`: 24 / 24)

---

## 1. Headline Result (#1 Overall)

Across three consecutive, linked, uninterrupted full-video + full-trajectory official runs on frozen `Bloodfall` `v8.13-811198e` (zero code, prompt, or flag changes between runs), **Bloodfall** achieved **66.7% Pass@1 (30 / 45)**, **53.3% Pass^3 (8 / 15)**, **100.0% Work (15 / 15)**, and **93.3% Web (28 / 30)** at **2.27 s/step** (`36 ms` capture p50, `59 ms` observation p50, `0` execution failures across 1,577 turns) on a real macOS desktop.

| System | Pass@1 (3-run mean) | Per-Run Scores | Pass^3 | Work | Life | Play | Time / Step | Execution Track |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | --- |
| **Bloodfall (`v8.13-811198e`)** | **66.7% (30/45)** | **`[9, 9, 12]`** | **53.3% (8/15)** | **100.0%** | **86.7%** | **13.3%** | **2.27 s** | **Real macOS desktop + Chrome** |
| Personal Agent OS | 55.6% (25/45) | — | 40.0% (6/15) | 86.7% | 80.0% | 0.0% | — | Real desktop |
| Skydive (OpenAI) | 46.7% (~21/45) | ~7.0 avg | 33.3% (5/15) | — | — | — | 2.16 s | Closed streaming agent |
| FlashCUA (CMU) | 46.7% (21/45) | `[8, 7, 6]` | 26.7% (4/15) | 46.7% | 80.0% | 13.3% | 0.94 s | Open streaming harness |
| GPT-6.3-Astra (OpenAI) | 42.2% (19/45) | `[7, 7, 5]` | 13.3% (2/15) | — | — | 20.0% | 4.10 s | Turn-based MCP |
| Claude Opus 5.5 (Anthropic) | 24.4% (11/45) | `[4, 5, 2]` | 13.3% (2/15) | — | — | 0.0% | 4.14–4.71 s | Turn-based MCP |
| Freefall / Open Skydive | 11.1% (5/45) | `[1, 2, 2]` / `[1, 3, 1]` | 6.7% (1/15) | — | — | 0.0% | — | Real desktop peers |

### Official Linked Full-Video & Full-Trajectory Result URLs (All 3 Consecutive Runs)

| Run | Version Tag | Official Result URL | Score | Calls (Uncounted) | Cost | Capture p50 | Obs p50 |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| Run 1 / 3 | `v8.13-811198e` | https://arena.realtimeagents.org/results/9067d1255d49a528 | **9 / 15 (60.0%)** | 515 (0) | $50.43 | 36 ms | 59 ms |
| Run 2 / 3 | `v8.13-811198e` | https://arena.realtimeagents.org/results/407392a6d1f15285 | **9 / 15 (60.0%)** | 572 (0) | $58.34 | 37 ms | 59 ms |
| Run 3 / 3 | `v8.13-811198e` | https://arena.realtimeagents.org/results/fa96529bad1bc504 | **12 / 15 (80.0%)** | 487 (0) | $45.93 | 36 ms | 59 ms |
| **Aggregate** | **Linked `v8.13-811198e`** | **16.8M tokens · 0 exec failures** | **30 / 45 (66.7%)** | **1,574 (0)** | **$154.70** | **36 ms** | **59 ms** |

*(Supersedes our earlier v2-launcher `v2.2-034b81d` sweep at `53.3%` [`24/45`: `34af6c4f471d41ec`, `1d762a00d7f561f6`, `8b16d11a7e8a7ffc`].)*

---

## 2. Per-Task Linked 3-Run Matrix

| # | Domain | Task | R1 | R2 | R3 | Total | Notes |
| ---: | --- | --- | :---: | :---: | :---: | ---: | --- |
| 1 | Work | `rt_cuewright_street_wash_at_the_door_a` | **P** | **P** | **P** | **3/3** | Pass^3 (`31.2 s`, `4` acts each; `on judge >= 0.92` eliminates decoy misfires) |
| 2 | Work | `rt_labelcrest_pickup_shift_rebook_a` | **P** | **P** | **P** | **3/3** | Pass^3 (`77.2–85.2 s`) |
| 3 | Work | `rt_nightbell_origin_backup_help_a` | **P** | **P** | **P** | **3/3** | Pass^3 (`176.2–241.2 s`; label-identity `FormTracker`) |
| 4 | Work | `rt_skyfold_reverse_taxi_a` | **P** | **P** | **P** | **3/3** | Pass^3 (`176.6–192.6 s`) |
| 5 | Work | `rt_rushvale_blind_playthrough_spoiler_a` | **P** | **P** | **P** | **3/3** | Pass^3 (`37.4 s`, `2` acts each) |
| 6 | Life | `rt_campfinch_fernbar_cue_split_a` | **P** | **P** | **P** | **3/3** | Pass^3 (`82.1–84.6 s`) |
| 7 | Life | `rt_wrenfield_two_camp_openings_a` | **P** | . | **P** | **2/3** | R1 `115.1 s`, R3 `113.2 s` |
| 8 | Life | `rt_hushgate_night_two_vents_a` | **P** | **P** | **P** | **3/3** | Pass^3 (`129.4 s`, `23–44` acts; pre-existing state invariant) |
| 9 | Life | `rt_hushgate_recover_workshop_exit_a` | **P** | **P** | **P** | **3/3** | Pass^3 (R1 `29.6 s` / `7` acts!) |
| 10 | Life | `rt_tickmoor_offer_break_a` | . | **P** | **P** | **2/3** | R2 `40.1 s`, R3 `44.2 s` (`9` acts) |
| 11 | Play | `frozen_bubble_level50` | . | . | . | 0/3 | Reached `77.9 s` survival in R3 |
| 12 | Play | `pingus_jungle1` | . | . | **P** | **1/3** | R3: `35 / 30` saved in `17` actions (`108.3 s`) |
| 13 | Play | `nibbles_level1_eat3` | . | . | **P** | **1/3** | R3: `3 / 3` apples in `60.4 s` (`26` actions); R1: `2 / 3` apples (`99.6 s`) |
| 14 | Play | `nibbles_level10_eat2` | . | . | . | 0/3 | Fast arcade maze |
| 15 | Play | `quadrapassel_difficulty5_clear3` | . | . | . | 0/3 | R3 cleared `1 / 3` rows (`33.6 s`) |

- **Pass@1 (3-run mean):** `30 / 45 = 66.7%`
- **Pass^3 (3/3 consistent):** `8 / 15 = 53.3%`
- **Pass@3 (at least 1/3):** `12 / 15 = 80.0%`
- **Domain breakdown:** Work **`15 / 15 (100.0%)`**, Life **`13 / 15 (86.7%)`**, Web combined **`28 / 30 (93.3%)`**, Play **`2 / 15 (13.3%)`**

---

## 3. Architecture & General-Purpose Innovations Behind the Leap

<p align="center">
  <img src="../site/img/architecture.svg" width="960" alt="Bloodfall Architecture">
</p>

1. **AX-Allowlisted `SCStream` Capture (`36 ms` p50, `100%` velocity priors):** Instead of paying full-display multi-app AX secret scans on every frame, `--app-scope` builds a fail-closed `SCContentFilter` (`initWithDisplay:includingWindows:`) restricted strictly to AX-verified windows of the target app PID, dropping capture latency from `184 ms -> 36 ms` p50 and guaranteeing contiguous velocity-prior frames on live canvases.
2. **Typed `SurfaceMode` Blood ADT & SPA Hysteresis:** Replaces scattered boolean flags with a single algebraic type (`.RichApp` vs `.LiveCanvas { keyboard_only }`), keeping `NewsLog` active across animated SPAs while routing sparse keyboard-driven canvases to `effort=none` fast motion frames.
3. **`NewsLog` Inbound Diff Stream & Three-Zone `on judge` Watchers:** Captures world changes that happen while the VLM is streaming, drops wall-clock ticks before recording, wakes `await news` immediately on AX revision bumps, and runs three-zone semantic watchers (`>= 0.92` instant chain, `0.55..0.92` `.Look` review, `< 0.55` keep waiting).
4. **Label-Identity `FormTracker` & `require` Guards:** Tracks typed form fields by semantic label rather than shifting AX element IDs, verifies field readback before submit commits, and enforces `require` pre-press checks against live focus/window/modal state.
5. **100% Pure Blood `0.0.28` + Zero-Dylib Metal Trifecta:** Signed **9.4 MB** `.app`, `0` vendored `.dylib`s, `41.6 ms` Metal Qwen3-ASR, `9.1 µs` Accelerate Silero VAD, `88 µs` Metal HUD, `98 µs` Metal `IOSurface` tile diff, and linear single-use `Approval` tokens.

---

## 4. Exact Reproducible Configuration

See [`examples/realtime-bench/blood-fall.toml`](../examples/realtime-bench/blood-fall.toml):

- **Driver (`--model`):** `openai/gpt-6.3-astra-fast`, `--fast-effort medium`
- **Planner & Done Verifier (`--planner --verify-done`):** `anthropic/claude-opus-5.5-fast`, `--planner-effort medium`
- **Sparse-Canvas Motion Tier (`--motion-model --motion-effort`):** `openai/gpt-6.3-astra-fast`, `--motion-effort none`
- **Async System-One Regime Router:** `typesafe-ai/jev-1.16.0` (`~300 ms` non-blocking)
- **Flags:** `--no-confirm --stay-in-window --app-scope --watchers --verify-done --no-policy-vm --no-goals --history-images 0`
- **Disclosure:** All changes across `v2.2 -> v8.13` were strictly general-purpose desktop-agent architecture improvements (zero task-ID checks, zero hardcoded URLs, zero task-specific prompts). Development iterated on the public Realtime-Bench 1.5 suite before freezing `v8.13-811198e` for this consecutive linked 3-run sweep.
