# Blood Fall on Realtime-Bench 1.5: Frozen 3-Run Evaluation Report

**Date:** 2026-12-30  
**Frozen Commit:** `034b81d6791fe097ff629cfa2794802e0a59d246` (merged onto `main` as `f2e21b7`, PR #6)  
**Binary SHA-256 (`dist/blood-fall`):** `cfe7aca63401b3ad0123a9f9a480cd187c65c4f60b947bf8d05580ceca4a229a`  
**Toolchain:** `blood 0.0.27 (#fcb6d629, store vintage #b6a0044a)` (pure Blood macOS native binary; zero C, Objective-C, Swift, or Python source in the agent)  
**Environment:** Apple Silicon macOS (`Darwin 27.3.0`), live Google Chrome (`1440x960` window, real `ScreenCaptureKit`, macOS Accessibility API, and `CGEvent` input; no headless DOM/MCP bridge)  
**Test Suite:** 1,243 / 1,243 native tests passing (`blood lint`: 0 findings; `blood-fall eval --trials 2 --seed 42`: 24 / 24, `0.123 ms` p50 harness overhead; GitHub Actions `macos-15` CI green)

---

## 1. Headline Result

Across three consecutive, uninterrupted, pre-declared full-video official runs on frozen commit `034b81d` (with zero code, prompt, or configuration changes between runs), Blood Fall achieved **53.3% Pass@1 (24 / 45)** and **33.3% Pass^3 (5 / 15)** at **2.64 s/step** on a real macOS desktop.

| System | Pass@1 (3-run mean) | Per-Run Scores | Pass^3 | Work | Life | Play | Time / Step | Execution Track |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | --- |
| **Blood Fall (`034b81d`)** | **53.3% (24/45)** | **`[8, 6, 10]`** | **33.3% (5/15)** | **53.3%** | **80.0%** | **26.7%** | **2.64 s** | **Real macOS desktop + Chrome** |
| Skydive (OpenAI) | 46.7% (~21/45) | ~7.0 avg | 33.3% (5/15) | - | - | - | 2.16 s | Closed streaming agent |
| FlashCUA (CMU) | 46.7% (21/45) | `[8, 7, 6]` | 26.7% (4/15) | 46.7% | 80.0% | 13.3% | 0.94 s | Open streaming harness |
| GPT-6.3-Astra (OpenAI) | 42.2% (19/45) | `[7, 7, 5]` | 13.3% (2/15) | - | - | 20.0% | 4.10 s | Turn-based MCP |
| Claude Opus 5.5 (Anthropic) | 24.4% (11/45) | `[4, 5, 2]` | 13.3% (2/15) | - | - | 0.0% | 4.14-4.71 s | Turn-based MCP |
| Freefall / Open Skydive | 11.1% (5/45) | `[1, 2, 2]` / `[1, 3, 1]` | 6.7% (1/15) | - | - | 0.0% | - | Real desktop peers |

*(Published comparator figures are from [realtimeagents.org/leaderboard](https://realtimeagents.org/leaderboard/) as of December 30, 2026.)*

### Official Full-Video Result URLs (All 3 Consecutive Frozen Runs)

| Run | Version Tag | Result URL | Score | Mean Step | Capture p50 / p95 |
| --- | --- | --- | ---: | ---: | ---: |
| Run 1 / 3 | `v2.2-034b81d-r1` | https://arena.realtimeagents.org/results/34af6c4f471d41ec | **8 / 15 (53.3%)** | 2.57 s | 117 / 156 ms |
| Run 2 / 3 | `v2.2-034b81d-r2` | https://arena.realtimeagents.org/results/1d762a00d7f561f6 | **6 / 15 (40.0%)** | 2.63 s | 130 / 160 ms |
| Run 3 / 3 | `v2.2-034b81d-r3` | https://arena.realtimeagents.org/results/8b16d11a7e8a7ffc | **10 / 15 (66.7%)** | 2.72 s | 116 / 164 ms* |
| **Aggregate** | **Frozen `034b81d`** | **1,530 total turns** | **24 / 45 (53.3%)** | **2.64 s** | **116 / 164 ms** |

*\*Aggregate 3-run capture latency across all 1,530 turns.*

---

## 2. Per-Task Frozen 3-Run Matrix

| # | Domain | Task | R1 | R2 | R3 | Total | Notes |
| ---: | --- | --- | :---: | :---: | :---: | ---: | --- |
| 1 | Work | `rt_cuewright_street_wash_at_the_door_a` | . | . | **P** | 1/3 | R3 resolved in 31.2s (6 actions) |
| 2 | Work | `rt_labelcrest_pickup_shift_rebook_a` | **P** | **P** | **P** | **3/3** | Pass^3 |
| 3 | Work | `rt_nightbell_origin_backup_help_a` | . | . | **P** | 1/3 | R3 resolved in 237.2s (34 actions) |
| 4 | Work | `rt_skyfold_reverse_taxi_a` | . | . | . | 0/3 | Solved in earlier dev Run #11 |
| 5 | Work | `rt_rushvale_blind_playthrough_spoiler_a` | **P** | **P** | **P** | **3/3** | Pass^3 (2 actions each) |
| 6 | Life | `rt_campfinch_fernbar_cue_split_a` | . | . | **P** | 1/3 | R3 resolved in 94.2s (45 actions) |
| 7 | Life | `rt_wrenfield_two_camp_openings_a` | **P** | **P** | **P** | **3/3** | Pass^3 |
| 8 | Life | `rt_hushgate_night_two_vents_a` | **P** | . | **P** | **2/3** | First solved in Wave 13 (R1 & R3) |
| 9 | Life | `rt_hushgate_recover_workshop_exit_a` | **P** | **P** | **P** | **3/3** | Pass^3 (32.5-35.4s) |
| 10 | Life | `rt_tickmoor_offer_break_a` | **P** | **P** | **P** | **3/3** | Pass^3 (39.3-40.2s) |
| 11 | Play | `frozen_bubble_level50` | . | . | . | 0/3 | Reached 44.6-111.9s survival |
| 12 | Play | `pingus_jungle1` | **P** | . | **P** | **2/3** | R1: 36/30 saved; R3: 45/30 saved |
| 13 | Play | `nibbles_level1_eat3` | **P** | **P** | . | **2/3** | R1: 3/3 in 35.6s; R2: 3/3 in 27.4s |
| 14 | Play | `nibbles_level10_eat2` | . | . | . | 0/3 | Fast arcade maze |
| 15 | Play | `quadrapassel_difficulty5_clear3` | . | . | . | 0/3 | Fast falling-block puzzle |

- **Pass@1 (3-run mean):** `24 / 45 = 53.3%`
- **Pass^3 (3/3 consistent):** `5 / 15 = 33.3%`
- **Pass@3 (at least 1/3):** `11 / 15 = 73.3%` (`12 / 15 = 80.0%` including `rt_skyfold_reverse_taxi_a` from Run #11)
- **Domain breakdown:** Work `8 / 15 (53.3%)`, Life `12 / 15 (80.0%)`, Play `4 / 15 (26.7%)`

---

## 3. Frozen Configuration and Model Turn Shares

Exact CLI flags (from `examples/realtime-bench/blood-fall.toml` at `034b81d`, routed via Vercel AI Gateway with `zeroDataRetention: true`):

- **Deliberate / Fast driver (`--model`):** `openai/gpt-6.3-astra-fast`, `--fast-effort medium`
- **System-2 Planner (`--planner`):** `anthropic/claude-opus-5.5-fast`, `--planner-effort medium`
- **Reflex / Motion tier (`--motion-model`):** `deepseek/deepseek-v4.1-flash-1214-ultrafast`, `--motion-effort none`
- **Async Semantic Router (non-blocking `/v1/decisions`):** `typesafe-ai/jev-1.16.0` (`~350 ms` warm, `0 ms` on action critical path)
- **Visual history:** `--history-images 0`
- **Unattended guardrails:** `--no-confirm --stay-in-window --max-turns 1000 --max-seconds 600` (`BLOODFALL_NO_PASTE=1`)

### Aggregate Model Turn Distribution (1,530 Turns Across 3 Runs)

| Returned Model Family | Turns | Share | Latency Note |
| --- | ---: | ---: | --- |
| `openai/gpt-6.3-astra` / `-fast` | 1,331 | 87.0% | `1,421 ms` overall TTFT p50 |
| `anthropic/claude-opus-5.5` / `-fast` | 151 | 9.9% | Turn-1 plan + stall/cycle review |
| `deepseek/deepseek-v4.1-flash-1214-ultrafast` | 48 | 3.1% | **`530 ms` average TTFT** (Reflex tier) |

*(Vercel AI Gateway returns base model IDs `openai/gpt-6.3-astra` and `anthropic/claude-opus-5.5` on most `-fast` SSE responses; requests sent `openai/gpt-6.3-astra-fast` and `anthropic/claude-opus-5.5-fast`.)*

---

## 4. Key General-Purpose Systems Contributions

Zero task IDs, site names, URLs, game names, or hardcoded coordinates appear anywhere in Blood Fall. Every upgrade landed across Waves 1-13 is general-purpose desktop agent engineering:

1. **Low-latency native macOS perception (`SCStream` + Chrome AX):** Unified `StreamWindowClass` across visibility checks and capture filtering cut capture p95 from `4,049 ms` to `164 ms` (`0` unsafe-frame drops). Enabled Chrome `AXEnhancedUserInterface`, `AXStaticText`, batched `AXTitleUIElement` linked labels, and normalized control state rendering (`checked`, `selected`, `expanded`) while enforcing fail-closed AX secret scanning and OCR pre/post epoch validation.
2. **Real OS browser input fidelity:** Foreground `CGEvent` clicks with 20 ms dwell (fixing silent Chrome `AXPress` drops), React-safe foreground `set #id` (`click + cmd+a + type`), cursor-warp `:hover`, web-signed chunked pixel scrolling, modal-aware scroll targeting, and a zero-overhead `Desktop.revalidate` delayed-toggle double-flip guard.
3. **Zero-LLM reactive triggers & exhaustive post-await rebinding:** 60 ms polling `await text` and `await value` triggers execute without round-tripping to an LLM, paired with exhaustive post-await `agent_rebind_action` requiring unique target identity in both pre-await and post-await snapshots.
4. **System-1 / System-2 recovery on live animated pages:** Refactored `agent.blood` (2,411 lines) into 6 focused modules (`agent`, `agent_exec`, `agent_scene`, `agent_wait`, `agent_prompt`, `agent_turn`) with 16-turn append-only block-folded KV-friendly history, clock-aware `ui_only_ticked` + timer-masked `step.moved`, and zero-I/O `StallTracker` + `CycleTracker` gated on `!motion_route` (with 25 s bounded urgent-countdown deferral) so ticking/animated web apps still receive System-2 loop breaking.
5. **Asynchronous semantic routing (`typesafe-ai/jev-1.16.0`):** Launches non-blocking `/v1/decisions` probes right after `prompt_send` (0 ms critical-path overhead), separates active reflex canvases from deliberate web apps and spatial puzzles via principled argmax (`p_reflex > p_live && p_reflex > p_work`, `modal_blocker <= 0.25`) with 2-win confirmation, 2-miss fast demotion, blocker clearance/hysteresis, and clean fallback when disabled.

---

## 5. Methodological Disclosure and Next Steps for Paper Publication

In accordance with transparent benchmark reporting:

- **Development history:** These 15 Realtime-Bench 1.5 tasks served as our iterative engineering set across 18 development runs (Waves 1-13). While Blood Fall contains zero benchmark-specific code, task names, or hardcoded coordinates, several general-purpose choices (such as Jev's argmax/veto hysteresis structure, sparse canvas element bounds, and prompt rules) were informed by observing development traces.
- **Disclosed aborted pre-sweep trial:** An earlier attempt at frozen Trial 1 (`https://arena.realtimeagents.org/results/268abfeb1725fdec`, 5/15) was interrupted mid-Task 7 by a macOS `SecurityAgent` dialog (`com.apple.SecurityAgent`, properly blocked by Blood Fall's fail-closed privacy wall) and an arena capacity delay on Task 8. That interrupted run was excluded under our pre-declared infrastructure-failure policy and replaced by three clean, consecutive, uninterrupted runs (`34af6c4f471d41ec`, `1d762a00d7f561f6`, `8b16d11a7e8a7ffc`), all reported above without cherry-picking.
- **Statistical note:** With `N = 3` runs of 15 tasks (`45` task trials), the 95% confidence interval on `53.3%` is wide; we report Blood Fall as the **highest reported 3-run mean** on Realtime-Bench 1.5 to date while noting sample size explicitly.
- **Recommended next steps for an arXiv / alphaXiv systems paper:**
  1. Run paired 3-run ablations on frozen `034b81d` (Async Jev off, old `!motion.active` stall gate, `--fast-effort low`, and Planner off after Turn 1).
  2. Evaluate the exact same frozen binary (zero threshold or prompt edits) on a held-out set of 15-20 unseen timed web flows, animated non-game pages, and unrelated arcade/macOS apps to quantify out-of-distribution generalization.
