# Blood Fall Agent Guide

Blood Fall is a voice-first, 100% Pure Blood macOS desktop agent. Read `README.md#philosophy` for the full real-time agent model; apply these rules on every change.

## Real-Time Agent Invariants

1. **Sensory input:** Keep vision, AX, and voice paths tight and evidence-driven. Prefer change-based wakeups and exact-key memoization over fixed sleeps, and cap AX polling duty cycle on large trees (500 to 5,000+ elements).
2. **System input:** Preserve single-use linear `Approval` tokens, live `(bundle, PID, window_id, modal_id)` checks, and fail-closed privacy exclusions across lock, sleep, secure input, and blocked apps.
3. **Judgement and clock order:** Enforce causal ordering (`action_receipt < observation_start`) and an observed transition before marking an action verified. Treat AX errors, focus changes, and modal switches as invalidation, never as unchanged state.
4. **Execution mode and adaptation:** Route fast reactions to deterministic reflex, policy VM, or watchers before spending a model round-trip. When the desktop shifts mid-turn, cancel stale work and update goals rather than replaying an obsolete plan.

## Engineering Rules

- **Measure before optimizing:** Collect `--release` numbers (`blood bench` or release native tests) before changing hot paths, including bad conditions (large AX trees, slow or dropped networks, idle CPU).
- **Pure Blood boundaries:** Keep 0 non-Blood source files (`.c`, `.m`, `.mm`, `.h`, `.swift`, `.py`), keep `pkg/core` and `pkg/sim` capability-free (`caps: []`), and write typed Blood without `as` casts.
- **Prove every fix:** Verify every new regression test fails when the fix is reverted, and run `blood check`, `blood lint`, and `BLOOD_RT_SCRUB=1 BLOOD_RT_NOCACHE=1 blood test --engine native` before claiming done.

## Reference Pointers

- `docs/eval.md`: Read when modifying simulations, live ANE/oMLX benchmarks, or redacted eval capture.
- `docs/realtime-bench-1.5-report.md`: Read when evaluating Realtime-Bench 1.5 scoring, latency budgets, or pass-rate tradeoffs.
