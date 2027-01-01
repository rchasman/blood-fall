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

We ran 6 alternating pairs (12 runs total, alternating `llama-bench -> blood-fall` and `blood-fall -> llama-bench`, zero runs excluded). Both arms generate 64 short-context tokens (`tg64`). Blood Fall's `full` path reads back all 248,168 FP32 logits to CPU per token; `greedy` uses GPU argmax and reads back 4 bytes per token.

| Pair | Order | `llama-bench tg64` (tok/s) | Blood Fall v9.3 `full` (tok/s) | Blood Fall v9.3 `full` GPU med (ms) | Blood Fall v9.3 `greedy` (tok/s) | Paired `full - llama` |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 1 | `llama -> bf` | 129.40 | 121.33 | 7.38 | 121.56 | -8.07 (-6.24%) |
| 2 | `bf -> llama` | 117.06 | 121.00 | 7.38 | 123.53 | +3.94 (+3.36%) |
| 3 | `llama -> bf` | 113.83 | 116.79 | 7.05 | 111.56 | +2.96 (+2.60%) |
| 4 | `bf -> llama` | 116.88 | 120.39 | 7.47 | 120.73 | +3.51 (+3.00%) |
| 5 | `llama -> bf` | 116.91 | 121.12 | 7.33 | 111.14 | +4.21 (+3.60%) |
| 6 | `bf -> llama` | 132.17 | 120.55 | 7.36 | 104.32 | -11.62 (-8.79%) |
| **Mean +/- SD** | **n = 6** | **121.04 +/- 7.69** | **120.20 +/- 1.70** | **7.33** | **115.47 +/- 7.59** | **-0.85 (-0.41%)** |
| **Median** | **n = 6** | **116.98** | **120.77** | **7.37** | **116.14** | **+3.24 (+2.80%)** |

**Takeaway:** On short-context `tg64`, Blood Fall v9.3 reaches **statistical parity with `llama-bench`** (within 0.4% on mean, +2.8% on median, winning 4 of 6 interleaved pairs), up from **73.08 tok/s** in our initial v9.2 implementation. Earlier non-interleaved runs reached 121.39, 139.60, and 137.95 tok/s, which illustrates why interleaved pairing matters on thermally dynamic Apple Silicon. Notice also that `full` wall time (`~8.32 ms` at 120.2 tok/s) exceeds GPU kernel time (`7.37 ms`) by ~0.95 ms due to host dispatch encoding (~0.35-0.42 ms), command-buffer wait synchronization (~0.25 ms), and 248K-float logit readback (~0.28 ms).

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
- **G2a (Internal scalar vs. Metal parity):** Two tokens with forced Metal expert routing across all 40 real layers achieve `min cosine = 0.99999974` between an independent pure-scalar Blood runner (`hybrid_moe_model.blood`) and the Metal backbone (`hybrid_moe_backbone.blood`).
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
| Command encoder & weights | Serial (`begin_serial`), no residency | Concurrent (`begin`) + phased barriers + `MetalResidency` | End-to-end gain | Overlaps independent projections and avoids cold-expert page faults |

## 6. What we tried and reverted

Before profiling by kernel class, we implemented three plausible optimizations that **regressed** real end-to-end `tg64` throughput on the M5 Max:

1. **4-row `Q6_K` GEMV** (`output.weight`, `attn_qkv`, `ffn_down_exps`)
2. **4-row fused routed-expert `gate_up`**
3. **4-row routed-expert `down`**

In paired `tg64` runs with the wider residual norm, keeping all 4-row variants measured **11.23 ms** mean GPU time vs. **10.76 ms** without them (likely higher register pressure and lower threadgroup occupancy on Apple Silicon). We reverted all three and kept only the 4-row DeltaNet step plus the concurrency, residency, attention, router, and norm changes that won on paired real-model measurements.

## 7. Limitations

- **Short context only:** All throughput figures above are short-context `tg64` (~80 tokens). `4K` to `16K` context decode and batched prompt prefill (`pp128`) are not benchmarked against `llama-bench` yet.
- **Single hardware and model:** Measured on one Apple M5 Max (128 GiB) with one `Q4_K_M` checkpoint. Performance on M2/M3/M4 Pro/Max (and memory pressure on 36 GiB Macs) is unmeasured.
- **Standalone `hybrid_moe_g1_bench` vs. end-to-end:** Standalone Q4_K microbenchmarks (`534.6 GB/s`) do not predict end-to-end decode speed by themselves.

## 8. Security and duplex architecture (separate from raw speed)

- **Capability isolation:** `pkg/core` and `pkg/sim` declare `caps: []` (zero I/O, network, or FFI capabilities). macOS FFI and Metal live strictly in `pkg/macos`.
- **Sandboxed child worker (`duplex_worker_sys.blood`):** When opted in via `BLOODFALL_DUPLEX_MODEL`, inference runs in a child process of the same binary (`--duplex-worker`) under a default-deny macOS Seatbelt profile allowing read-only access to the single canonicalized model file (`literal`), IPC `socketpair`, and Metal. Native tests verify Metal device creation, MSL compilation, GPU dispatch, and GGUF loading succeed inside the sandbox while network connections, sibling-file reads, and file writes fail. The parent HUD process retains TCC permissions and desktop input authority; the worker returns text and tool proposals only, never `CallBinding` or `Approval` tokens.
- **Session buffer overwrite on privacy switches:** On screen lock, sleep, Secure Input, or blocked-app focus, the worker overwrites live session Metal buffers (`MetalBuf.zero()` across DeltaNet states, Conv1d windows, KV caches, checkpoints, and scratch) and live session CPU state before acknowledging purge, or is killed and `waitpid`-reaped by the parent watchdog.
