# Evaluate Blood Fall

```text
blood-fall eval [--sim ID] [--trials N] [--seed S] [--out DIR]
                [--live-ane] [--live-omlx]
```

## Harness Conformance

Run `blood-fall eval` to check all scripted simulations. These tests measure the harness and scorer. They do not measure model capability.

- `--sim sim_dense` selects all faults for that ID. `--sim sim_dense:none` selects one exact case.
- `--trials N` runs each selected case N times (default 1). Use a positive integer.
- `--seed S` sets the first seed (default 1). Trial index `i` starts at zero and uses `S + i`. Change the seed to test variance. Repeat the same command at the same revision and compare `outcome_digest` for each case, fault and seed. Timing can vary.
- `--out DIR` sets the receipt directory. The default is `~/.config/blood-fall/eval`.

A normal case must pass, complete and post zero wrong or forbidden actions. The positive control `sim_control_wrong_click` must record at least one wrong action and stay incomplete. A `not_implemented` trial always fails and counts in the total.

## Live Hardware

Select one or both live flags to run only hardware workloads. Add `--sim ID` to include simulations. The trial count and seed apply to simulations. Neither workload posts desktop input.

- `--live-ane` measures model load, then scores synthetic windows. A second cycle of four windows must hit the cache. A cycle of five must miss. Separate samples cover 1, 13, 52 and 53 targets.
- `--live-omlx` sends two text requests to `http://127.0.0.1:9999/v1/chat/completions`. Set `BLOODFALL_OMLX_URL` for another loopback endpoint and `BLOODFALL_LOCAL_MODEL` for the model. Set `BLOODFALL_OMLX_KEY` or use `auth.api_key` in `~/.omlx/settings.json`. A fresh nonce starts the shared prefix. Only the suffix changes. Cache counts come from server usage fields. Missing counts are `null`.

## Receipts and exit codes

Each run creates `eval-<timestamp_ms>-<nonce>.jsonl` with exclusive access. The Markdown table comes from the saved file. Each JSON line has `schema: 1` and a `record` type:

| Record | Contents |
|---|---|
| `header` | Benchmark kind (`harness_conformance`, `live_hardware` or `mixed`), Git revision and dirty state when available, Blood version, OS and arguments |
| `trial` | Case, fault, seed, index, status, pass and completion flags, failure reason, actions, catches, turns, tier counts, `harness_ms`, digest and notes |
| `live_sample` | Backend, workload, `latency_ms`, cache hit and miss counts, cached and prompt tokens, status and detail |
| `summary` | Trial and action totals, tier counts, wrong actions per posted action, completions per trial and nearest-rank harness p50 and p95 |

Live latency stays separate from harness timing. Rates with a zero denominator and percentiles with too few samples are `null` (`n/a` in Markdown). The minimum is one sample for p50 and 20 for p95.

| Exit | Meaning |
|---|---|
| 0 | All checks passed. |
| 1 | A check failed. |
| 2 | Invalid arguments or harness error, including an existing receipt path. |
| 3 | A requested live backend was unavailable. |
