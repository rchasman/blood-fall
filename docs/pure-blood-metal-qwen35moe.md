# Blood Fall Metal Engine for `qwen35moe` (MiniCPM-o 5.5 Q4_K_M)

## 1. What runs, and what does not

Blood Fall includes a local Metal inference engine written in Blood (`0.0.28`) with inline Metal Shading Language (MSL) kernels, zero C, C++, Objective-C, Swift, or Python source files in the repository, and zero vendored dynamic libraries (linking standard Apple system frameworks: `AppKit`, `AudioToolbox`, `AVFoundation`, `CoreGraphics`, `Metal`, `ScreenCaptureKit`, etc.).

- **What runs today:** The full 40-layer `qwen35moe` text backbone (`MiniCPM-o-5_5-Q4_K_M.gguf`, 21.17 GB, 733 tensors: 30 Gated DeltaNet layers, 10 grouped-query full-attention layers, 256 routed experts with top-8 selection plus 1 shared expert per layer, `F32`/`Q4_K`/`Q6_K`), its `qwen35` byte-BPE tokenizer (`pkg/core/src/hybrid_moe_tok.blood`), and an opt-in sandboxed child-process worker (`BLOODFALL_DUPLEX_MODEL`, off by default) paired with local `Qwen3-ASR` and VPIO bus-0 PCM TTS.
- **What does not run yet:** Native audio and vision GGUF encoders (`audio/MiniCPM-o-5_5-audio-F16.gguf` and `vision/MiniCPM-o-5_5-vision-F16.gguf`) currently have read-only header and manifest validators (`pkg/core/src/omni_encoder_inventory.blood`) and a backbone `step_embedding` entry point, but no Metal encoder forward pass yet. Describe this milestone as a **local text backbone with duplex speech I/O**, not a full local audio/video omni model.
- **Scope note:** This engine targets one architecture (`qwen35moe`). For general multi-model local inference, `llama.cpp` remains the practical choice.

## 2. Wall-clock benchmark (interleaved AB/BA pairs)

Measured on **Apple M5 Max (128 GiB unified memory)**, **macOS 27.3 (Build 26C62)**, AC power, against Homebrew **`llama-bench` `1.2.0` (build `13368`, commit `7b923e60a`, Metal backend)** on the exact same model file:

- Model: `openbmb/MiniCPM-o-5_5-gguf` / `MiniCPM-o-5_5-Q4_K_M.gguf` (`21,166,323,776` bytes)
- SHA-256: `20988ab7be8e2236c7d6fd3eed3647bb2ff240d09a8c02a3c0e94f63d194389b`

We ran 12 alternating pairs (24 process runs, none excluded). A is `llama-bench -p 0 -n 64 -r 1`. B is the release real-model gate, which measures `full` then `greedy` in that order. Each Blood Fall rate covers 64 timed steps after the five-token prompt and 11 warm-up steps. The gate checks finite logits outside the timed interval. Full returns 248,168 FP32 logits per token, while greedy returns a four-byte ID. Both compare short-context throughput, not identical token streams or prompt processing.

All columns are tok/s except the median GPU span per full step (ms). Differences are B minus A, computed before rounding. SD is the sample standard deviation across pairs.

| Pair | Order | llama | v9.4 full | v9.4 greedy | Full GPU ms | Full diff | Greedy diff |
| ---: | :---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | AB | 118.14 | 130.54 | 128.04 | 7.47 | +12.40 | +9.90 |
| 2 | BA | 111.48 | 125.92 | 92.73 | 7.62 | +14.44 | -18.75 |
| 3 | AB | 108.36 | 147.70 | 140.23 | 6.34 | +39.34 | +31.87 |
| 4 | BA | 135.03 | 145.48 | 143.25 | 6.35 | +10.45 | +8.22 |
| 5 | AB | 135.87 | 146.16 | 145.65 | 6.35 | +10.29 | +9.78 |
| 6 | BA | 109.65 | 132.51 | 126.84 | 7.36 | +22.86 | +17.19 |
| 7 | AB | 113.53 | 123.81 | 108.38 | 7.77 | +10.28 | -5.15 |
| 8 | BA | 115.17 | 127.64 | 124.47 | 7.59 | +12.47 | +9.30 |
| 9 | AB | 109.97 | 127.98 | 113.77 | 7.43 | +18.01 | +3.80 |
| 10 | BA | 111.06 | 129.73 | 110.16 | 7.37 | +18.67 | -0.90 |
| 11 | AB | 115.26 | 124.01 | 106.95 | 7.82 | +8.75 | -8.31 |
| 12 | BA | 114.95 | 129.03 | 127.87 | 7.52 | +14.08 | +12.92 |
| **Mean** | n=12 | 116.54 | 132.54 | 122.36 | 7.25 | +16.00 | +5.82 |
| **SD** | n=12 | 9.28 | 8.76 | 16.29 | 0.56 | 8.44 | 13.08 |
| **Median** | n=12 | 114.24 | 129.38 | 125.66 | 7.45 | +13.27 | +8.76 |

**Full** won 12/12 pairs. The mean paired difference was +16.00 tok/s (+13.73% relative to the llama mean), with a descriptive paired 95% t interval of [+10.64, +21.36] tok/s.

**Greedy** won 8/12 pairs. The mean paired difference was +5.82 tok/s (+5.00% relative to the llama mean), with a descriptive paired 95% t interval of [-2.49, +14.13] tok/s.

Full showed a consistent lead in this sample. Greedy was more variable: pair 2 fell to 92.73 tok/s with a 10.22 ms median GPU span. Its interval includes zero. These intervals assume independent pairs; changing clocks and the fixed within-B order limit generalization. The median of the 12 full readback medians was 0.030 ms. The earlier six-pair v9.3 sample averaged 120.20 full vs. 121.04 llama tok/s on a different run, not a paired comparison with v9.4.

## 3. Reproduction commands

```sh
# 1. Run all unit, simulator, and core tests (no 21 GB file needed; real-35B test reports SKIPPED)
blood check
blood lint --json
BLOOD_RT_SCRUB=1 BLOOD_RT_NOCACHE=1 blood test --engine native

# 2. Run the real 35B parity and tg64 gate against MiniCPM-o-5_5-Q4_K_M.gguf
BLOODFALL_MINICPM_GGUF="$HOME/.cache/blood-fall/models/MiniCPM-o-5_5-Q4_K_M.gguf" \
  blood test --release --engine native -k hybrid_moe_gate_real_35b --show-output

# 3. Compare on the same machine and model with llama-bench
llama-bench -m "$HOME/.cache/blood-fall/models/MiniCPM-o-5_5-Q4_K_M.gguf" -p 0 -n 64 -r 1
```

## 4. Parity and its limits

Verified inside `pkg/macos/src/hybrid_moe_real_gate.blood` against the real 21.17 GB checkpoint:

- **G0 (Manifest):** All 733 tensors across 40 layers map cleanly into 1 zero-copy segment on M5 Max (and overlap-safe multi-segment mapping is unit-tested for smaller `maxBufferLength` limits).
- **G1 (Tokenizer):** `"The capital of France is"` encodes to `[760, 6511, 314, 9338, 369]`, matching `llama-completion` exactly.
- **G2a (Internal scalar vs. Metal parity):** Two tokens with forced Metal expert routing across all 40 real layers achieve `min cosine = 0.9999997388686332` between an independent pure-scalar Blood runner (`hybrid_moe_model.blood`) and the Metal backbone (`hybrid_moe_backbone.blood`).
- **G2b (Upstream `llama.cpp` greedy match):** Both `full` and `greedy` paths match all 12 pinned `llama-completion --temp 0` token IDs (`[11751, 13, 11751, 369, 7172, 303, 279, 9897, 81183, 919, 314, 279]`, decoding to `" Paris. Paris is located in the north-central part of the"`). Full and greedy paths also self-agree across all 76 generated tokens.
- **Router parity:** Vectorized router GEMV and 256-thread top-8 selection produced byte-identical scores, ordered expert IDs, and probabilities across 720 sampled real-model layer inputs.
- **Limits of current parity checks:** Position-0 serial-vs-concurrent bit-identity (all 248,168 logits) only checks position 0 (single-key attention); multi-prompt 512-token teacher-forced KL divergence against `llama.cpp` Metal and long-context (1K/4K/16K) attention parity are not yet automated in CI.

## 5. What made v9.2 slow

Initial v9.2 `tg64` ran at **73.08 tok/s** (`13.11 ms` GPU median) because of our own serialization and narrow threadgroups, not because of Blood FFI overhead (host encoding of all 893 dispatches was already only ~0.3-0.4 ms). Isolated `MetalSpan` GPU medians across 16 warm tokens on the real 21.17 GB checkpoint showed where time went (isolated spans are not additive because production overlaps independent dispatches):

| Stage (vs. our own v9.2 kernel, short context ~80 tokens) | v9.2 (ms) | v9.3 (ms) | Speedup | Change |
| --- | ---: | ---: | ---: | --- |
| 80x residual add + RMSNorm (width 2048) | 2.627 | 0.439 | 5.98x | 32 threads -> 256 threads (8 SIMD groups) |
| 10x GQA attention (head dim 256) | 1.933 | 0.041 | 46.82x | 1 SIMD group -> 8 SIMD groups + online softmax + `half4` KV loads |
| 40x shared router (`2048 -> 1`) | 0.773 | 0.060 | 12.90x | 32 threads -> 256-thread reduction |
| 40x routed router F32 GEMV (`2048 -> 256`) | 0.814 | 0.286 | 2.84x | 4-row vectorized `float4` GEMV |
| 40x top-8 expert selection | 0.308 | 0.083 | 3.71x | Serial 32-thread scan -> 256-thread parallel selection |
| Command encoder & weights | Serial (`begin_serial`), no residency | Concurrent (`begin`) + phased barriers + `MTLResidencySet` (`MetalGpu.resident`) | End-to-end gain | Overlaps independent projections and avoids cold-expert page faults |

## 6. Kernel selection

### v9.3 experiments

Before profiling by kernel class, we implemented three plausible optimizations that **regressed** real end-to-end `tg64` throughput on the M5 Max:

1. **4-row `Q6_K` GEMV** (`output.weight`, `attn_qkv`, `ffn_down_exps`)
2. **4-row fused routed-expert `gate_up`**
3. **4-row routed-expert `down`**

In paired `tg64` runs with the wider residual norm, keeping all 4-row variants measured **11.23 ms** mean GPU time vs. **10.76 ms** without them (likely higher register pressure and lower threadgroup occupancy on Apple Silicon). We reverted all three and kept only the 4-row DeltaNet step plus the concurrency, residency, attention, router, and norm changes that won on paired real-model measurements.

### v9.4 experiments

All comparisons used release native code and the mapped 21.17 GB checkpoint. Stage timings are not additive: phased dispatches overlap, and GPU clocks varied between runs. Warm stage probes alternated order, dropped two warm-up rounds per variant, and compared GPU command spans unless noted. These probes are separate from the end-to-end pairs in section 2.

| Change | Measurement | Decision |
| --- | --- | --- |
| Split submission after the first three layers (0-2) | Full median wall minus GPU span: 0.865 ms before, 0.531 ms after | Keep. Submit the prefix on the same queue, drain both buffers even on error, then publish. GPU time runs from the first start to the last end. |
| Typed readback | Full readback median: 0.272 to 0.030 ms | Keep. One Metal-to-CPU copy into reusable FP32 storage, then a bulk clone for the caller. Purge and release erase the reusable storage. |
| Fused Q4 gate/up, shared and routed | Across 40 FFNs, median host encoding fell from 152 to 117 microseconds, winning 90/100 warm pairs. GPU medians were 2.149 and 2.128 ms, only 54/100 wins. | Keep for host work and two fewer scratch buffers. No clear GPU win by itself. Run shared and routed gate/up together, then both down projections together. |
| Q4 routed down | Original 262, D1 266, D2 241 microseconds across the Q4 down layers. D2 won 22/22 warm comparisons against original. | Keep D2: eight SIMD groups, one per rank, with fixed-order summation. Reject D1. |
| Q6 factored bias and packed two-byte-aligned loads | `output.weight` GPU medians: original 760, R=2 767, R=4 776 microseconds. R=2 won 6/22, R=4 won 7/22. The R=2 build including QKV and down measured 123.32 full and 123.29 greedy tok/s. | Revert. Keep the original single-row Q6 dot for projections and greedy. |
| Greedy Q6 GEMV and ordered integer keys | 64 groups of 256 threads lost. At 512 threads the fused kernel won 21/22. At 1,024 threads it won 18/22 with a 143 microsecond paired median saving vs. GEMV plus scan. | Keep 1,024 threads and one SIMD merge over 64 keys. Greedy skips logits entirely for `Q6_K` output. Profiled full decode still copies all logits and uses parallel key reduction for top-1. |
| Move `z` and fuse conv/SiLU/gate preparation | Including QKV, the combined change saved only 6 microseconds at paired median, winning 17/30. Moving `z` alone lost 25/30. A register variant won 16/30. | Revert both. Retain the separate convolution buffer and phase. |
| Register-blocked FP32 DeltaNet | 299 to 274 microseconds over 30 layers, 23/30 warm wins | Keep for 128-wide keys and value dimensions divisible by eight. Preserve the scalar fallback and committed/inactive state pairs. |

Backbone setup validates mapped ranges, alignment and scratch allocations and resolves GEMV pipelines once. Standalone GEMV APIs still validate caller-supplied buffers. The three implementation files changed from 2,226 to 2,224 lines (`hybrid_moe_msl.blood` 747, `hybrid_moe_metal.blood` 569, `hybrid_moe_backbone.blood` 908).

## 7. Limitations

- **Short context only:** All throughput figures above are short-context `tg64` (~80 tokens). `4K` to `16K` context decode and batched prompt prefill (`pp128`) are not benchmarked against `llama-bench` yet.
- **Single hardware and model:** Measured on one Apple M5 Max (128 GiB) with one `Q4_K_M` checkpoint. Performance on M2/M3/M4 Pro/Max (and memory pressure on 36 GiB Macs) is unmeasured.
- **Standalone `hybrid_moe_g1_bench` vs. end-to-end:** Standalone Q4_K microbenchmarks (`534.6 GB/s`) do not predict end-to-end decode speed by themselves.

## 8. Security and duplex architecture (separate from raw speed)

- **Capability isolation:** `pkg/core` and `pkg/sim` declare `caps: []` (zero I/O, network, or FFI capabilities). macOS FFI and Metal live strictly in `pkg/macos`.
- **Sandboxed child worker (`duplex_worker_sys.blood`):** When opted in via `BLOODFALL_DUPLEX_MODEL`, inference runs in a child process of the same binary (`--duplex-worker`) under a default-deny macOS Seatbelt profile allowing read-only access to the single canonicalized model file (`literal`), IPC `socketpair`, and Metal. Native tests verify Metal device creation, MSL compilation, GPU dispatch, and GGUF loading succeed inside the sandbox while network connections, sibling-file reads, and file writes fail. The parent HUD process retains TCC permissions and desktop input authority; the worker returns text and tool proposals only, never `CallBinding` or `Approval` tokens.
- **Session buffer overwrite on privacy switches:** On screen lock, sleep, Secure Input, or blocked-app focus, the worker overwrites live session Metal buffers (`MetalBuf.zero()` across DeltaNet states, Conv1d windows, KV caches, checkpoints, and scratch) and live session CPU state before acknowledging purge, or is killed and `waitpid`-reaped by the parent watchdog.
