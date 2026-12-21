---
description: Use when adding or evaluating a model for an Ananke inference runtime (Basalt, ninfer-all, or another runtime), choosing context/concurrency operating points, benchmarking before configuration, or tuning MoE offload. Triggers on "add this model", "set up model X", "benchmark this model", "which context/concurrency points", or "optimize this model's VRAM".
---

# Setting up a new inference model

Model setup means choosing a small set of operating points that fit the machine and cover the roster's use cases, verifying them with measurements, and only then writing Ananke config. The procedure is runtime-independent. Runtime-specific observations are collected in the addenda at the end.

1. **Ask for the runtime and target.** Ask which runtime serves the model (`basalt`, `ninfer-all`, or another), where the pack comes from, which machine and GPU run it, and which uses matter (long context, high concurrency, VR only when requested). Treat the runtime choice as an input, and read the runtime's source or documentation for supported architectures and knobs.

2. **Check runtime support and fetch the pack.** Confirm that the pinned runtime knows the model architecture, and that any placement or estimator layer used by Ananke understands it too. Read the source at the pinned revision rather than relying on release notes or merge checklists. If support is missing, add the architecture build target or bump the pin, rebuild the image, and identify behaviour changes that affect existing services. Download the pack from the source named in the model documentation, verify its size and hash, and check disk, host RAM, VRAM and licence constraints. Shared pin and module changes need operator consent.

3. **Map the memory model.** Read the runtime documentation, source and startup logs to establish the model's memory costs: fixed card weights, KV bytes per token for each cache format, per-slot state, shared scratch, vision and drafter overhead, context limit, and expert placement (VRAM copies, pinned RAM, file or SSD tier, CPU). Determine whether the KV pool holds one context conversation or scales with concurrency. Never rely on the model card alone; confirm each figure in the engine logs.

4. **Choose operating points along the manifold.** Select a small set, usually three to five, spanning low concurrency with high per-session context through high concurrency with relatively low context. High-concurrency points keep at least 64K context unless the operator asks otherwise. Anchor the peak VRAM budget to the existing roster class unless the operator gives another target. Add a VR low-concurrency point only on request, because VR sessions leave much less headroom. State the candidate points and the trade-off they cover before benchmarking.

5. **Benchmark before writing Ananke config.** Drive the runtime directly with production flags and leave the Ananke entry until the end. For every point, measure idle and worst-case peak process VRAM and host RAM under full 0.9x per-lane context fills, vision probes where supported, and the target concurrency. Record prompt-read and decode throughput, cache hit and draft acceptance, SSD/file-tier use, and runtime warnings. Confirm the start fits beside the normal desktop state. If a point does not fit, change context, cache count or KV format and measure again.

6. **Optimize, especially MoE offload.** Read the startup and request logs for expert placement, expert-cache hit rate, CPU worker count, RAM pressure and SSD/file-tier reads. Estimate expert bytes read per token multiplied by measured throughput and compare it with available memory bandwidth to distinguish compute-bound from bandwidth-bound offload before changing kernels or runtimes. Tune the runtime's real levers, such as expert-cache size, KV format, context, reserve, prompt or prefill settings, and worker threads, one change at a time. Prefer explicit deterministic settings for static Ananke pledges. When `auto` packs more experts at the same peak than an explicit cap, record the auto count and verify that explicit value with a full fill. Find the point where extra VRAM or cache produces no measurable gain, then stop. Treat SSD expert reads, page-cache pressure, swap, prompt-workspace growth, KV-pool exhaustion and draft rejection as cliffs rather than smooth costs.

7. **Test runtime updates and existing services.** After any runtime or image bump, smoke-test every existing service affected by the image. Load each service, send text requests, send vision requests where supported, and compare idle VRAM and log warnings with the previous baseline. Passing repository tests does not prove that a model loads or serves correctly.

8. **Wire the result into Ananke.** Add the runtime helper and model entries to the machine's `ananke.nix`. Record measured peaks and chosen caps in comments, and set static pledges to `round(measured peak + 500, 100)` MiB. Regenerate client configs with `uv run update-ai.py`, then run the repository checks, including `update-ai.py --check`, Nix linting, tests and host evaluation. Keep rejected points and their reasons in the measurement notes.

9. **Report and commit.** Show the measured table, service names, runtime caveats and verification status. Commit only the intended files with operator consent, and leave unrelated working-tree changes out of the commit.

## Benchmarking pitfalls

- Check the CPU frequency governor before blaming the GPU or offload; `powersave` can halve CPU-bound throughput.
- Wait for GPU and CUDA teardown between trials; an immediate second start can see stale free memory and fail placement or start checks.
- Discard the first cold run when measuring throughput, measure prefill and decode separately, and do not benchmark with verbose or graph-debug modes that change execution.
- Short prompts hide prompt-workspace and contention peaks. Use worst-case fills for peak VRAM, and realistic prompts for user-facing throughput. For agentic workloads, measure prefill latency with prompt-cache reuse.
- Measure speculative-decoding acceptance on realistic prompts; repetitive filler text overstates acceptance and can make drafting look faster than plain decoding.
- Do not compile or run another GPU workload during a benchmark.
- Keep offload granularity matched to the runtime's fast kernels. Scattered per-tensor or per-expert CPU placement can fall back to a much slower path than whole-layer or grouped offload.
- Prefer one GPU when the model fits. Layer splitting buys capacity rather than single-stream speed, and extra cards add compute buffers and cross-device traffic.
- For MoE RAM tiers, compare `MemFree` with the engine's calculation, not only `MemAvailable`. Model files left in page cache can reduce free RAM below the expert set size.
- Record every trial and rejected setting with its reason. Check comparable community reports or quantisation notes when they exist, but verify the numbers on the target machine.

## Runtime addenda

### Basalt

- Architecture ids live in the build model list; changing the list changes the image tag and requires rebuilding the image. A pin bump can change defaults for existing models, so smoke-test affected services.
- Engine logs report `weights:`, `expert homes of N per layer`, `KV pool`, `VRAM free with everything loaded`, `decode expert cache hit rate`, `ssd=`, `lends ... slots stay` and RAM-low warnings. Read those lines before trusting a theoretical memory estimate.
- `--expert-cache N` counts total expert blobs across all expert layers, split evenly with `floor(N / layers)` per layer. `auto` fills free VRAM and lends cached slots for prompt staging. Low explicit caps can leave headroom unused while prompt workspace still sets the peak; auto can therefore hold more experts at the same measured peak. Pin an explicit count from measured full fills for stable pledges.
- The KV pool usually holds one conversation of the whole context, not `c x ctx`. Concurrency adds per-slot state and shared scratch. `--kv-pool` floor support is architecture-dependent; some architectures refuse it and require full-fill measurements.
- Some models size their RAM expert tier from free RAM at startup. A large pack that remains in page cache can push experts to the SSD tier, which causes a severe decode cliff even when the SSD share is around 1 percent. Evict mounted model packs with `posix_fadvise(DONTNEED)` before starting Basalt (the shared module exposes an `evictCache` option for this) and verify that startup logs report all experts in RAM with no `experts on SSD` warning. Eviction makes cold starts reread the pack from disk.
- Auto expert counts vary with free VRAM and desktop state. Use explicit caps for deterministic Ananke pledges, and verify each cap with a full fill.

### ninfer-all

- ninfer preallocates weights, KV and state at startup, so idle and peak memory are effectively equal. Its startup capacity check refuses a start when the desktop holds NVML-reported VRAM. Lower `--kv-capacity` or `--max-context`, or free desktop VRAM, before retrying.
- KV capacity is a shared pool across lanes; check that the sum of lane contexts fits and that a full load does not require the desktop to give up VRAM. Wait for teardown between starts because NVML free-memory reporting lags.
- Master CLI flags move between revisions; verify draft flags and `--spec` requirements at the pinned runtime version.

### llama.cpp and ik_llama.cpp

- Configure through the runtime's typed keys where they exist instead of raw `extra_args`; raw flags bypass placement and estimator knowledge.
- Hybrid MoE offload performs best with whole-layer or grouped CPU placement. Scattered per-tensor CPU splits can leave the fused CPU kernel and reduce throughput by a large factor.
- Confirm that the pinned source supports both the architecture and quantisation format. Isolate KV using cache-format comparisons, estimate the compute buffer as the measured residual, and fit estimates above the measured points.
- Verbose or graph-debug flags can serialise work and produce misleading timings. Benchmark with the same execution mode used by service.
- Keep llama.cpp-specific tuning notes with the model or in a dedicated runtime skill rather than duplicating them here.
