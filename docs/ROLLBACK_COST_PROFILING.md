# Rollback snapshot, digest, and replay cost optimization

Status: **profiling and optimization plan; no measured timings or runtime speedup
claimed**. Use this plan with the pinned framework revision recorded by the
iOS project and the same deterministic network/input traces used for
prediction tuning.

## Current hot-path observations

At the pinned `snesrecomp` source revision
`635c5581204c82a959c193128c61ab6024c59338`:

- `rb_snap_serialize` already retains a reusable `snap_scratch` buffer and
  grows it only when `RtlRollbackSnapshotBound()` exceeds its capacity.
  However, each capture still allocates a second buffer, copies the complete
  serialized snapshot into it, and hands that allocation to the ring. This
  per-snapshot allocation plus full copy is the first concrete reuse candidate.
- `rb_snap_deserialize` restores from the ring's immutable snapshot bytes.
  Measure the restore callback separately from ring lookup and replay.
- `snes_state_digest.c` streams serializer output into CRC32; it does not
  materialize a second full-state digest buffer. The full digest walks CPU,
  WRAM/Snes tail, APU, PPU, DMA, and cartridge state. The WRAM partition also
  hashes 128 KiB of WRAM and invokes the optional game-state digest callback.
  Digest CPU time should therefore be measured before considering algorithmic
  changes.
- `rb_host_run_tick` runs each replayed simulation tick inline. Timing this
  callback gives replay CPU time without including network waiting or the
  episode driver's coordination overhead.

These observations are code-path findings, not performance measurements.

## Required instrumentation

Use a monotonic high-resolution counter (nanoseconds or microseconds). Do not
use the millisecond rollback RTT clock for per-snapshot timing. Keep profiling
opt-in (for example `SNES_RB_PROFILE=1`) and aggregate counters in memory;
do not print from the per-tick hot path.

Record count, total, mean, p50, p95, p99, and max for:

| Operation | Timing boundary |
|---|---|
| Snapshot serialize | Entry to `RtlRollbackSaveToMemory` through successful byte count |
| Snapshot ring publish/copy | After serialization through ring ownership/publication |
| Snapshot load | Ring lookup plus `RtlRollbackLoadFromMemory`, with sub-timing for restore itself |
| Digest master | `snes_state_digest_parts` including all partitions and master fold |
| Digest partitions | CPU, WRAM, APU, PPU, DMA, cart separately |
| Replay | Each `rb_host_run_tick` call and total resimulation span |
| Resim overhead | `resim_begin` to `resim_end`, reported separately from guest replay |
| Allocation | Snapshot allocation count/bytes, realloc count/bytes, failed allocations |

Also record snapshot byte size, ring depth/count, replayed tick count, and
episode depth. Correlate with RTT, prediction depth, and stall/episode metrics
from `docs/PREDICTION_TUNING.md`.

Summaries should be emitted at coordinated shutdown or on an explicit
diagnostic request. Include build SHA, framework/submodule SHAs, CPU/platform,
compiler/build mode, snapshot interval/depth, and test seed. Keep raw samples
or fixed-size histograms so percentiles are reproducible without unbounded
logging.

## Reusable snapshot storage

The current SNES adapter has one reusable serialization scratch allocation,
but the ring's legacy `rbe_snap_ring_save` callback contract expects the
serializer to return a separately allocated blob that the ring owns. Avoid
simply returning `snap_scratch`: the next snapshot would overwrite bytes that
a prior ring slot still needs for rollback.

Investigate the ring's capture/spare-buffer API in the exact pinned
`retcomm-rbengine` submodule before using it. The newer public API is named
`rbe_snap_ring_capture`; its callback writes into an unpublished spare
allocation, and successful publication swaps the replaced/evicted allocation
back into the spare slot. If that API exists in the pinned submodule and its
ownership contract matches, adapt the SNES serializer to write directly into
that spare buffer. This can remove the per-snapshot malloc/free and the
scratch-to-owned full-buffer memcpy while preserving immutable visible slots.

If the pinned submodule does not contain that API, upgrade it as a separately
reviewed dependency change or add an equivalent capture API there first. Do
not vendor a second ring or keep a pointer to mutable scratch storage.

Acceptance tests for buffer reuse:

1. Fill beyond ring depth and verify every retained tick still restores its
   original bytes.
2. Replace an existing tick, evict the oldest tick, and drop future ticks;
   verify ownership and reuse across all paths.
3. Force serializer failure and allocation failure; visible history must
   remain unchanged and the next capture must still succeed.
4. Exercise variable snapshot sizes and ensure capacity growth is bounded;
   no stale tail bytes may be interpreted as part of the logical snapshot.
5. Run under ASan/UBSan (and leak checking where available) to detect double
   frees, use-after-free, or aliasing between visible entries and spare memory.

## Digest optimization: safe order of operations

1. Measure the full digest and each partition independently first. The
   serializer-based streaming CRC is already allocation-free and keeps the
   digest domain aligned with snapshot serializers; preserve that invariant.
2. Check whether the cost is dominated by WRAM/PPU bulk bytes, APU serialization,
   game extra-state hashing, or CRC throughput. Optimize only the measured
   dominant partition.
3. Consider CRC implementation/vectorization only if it is byte-for-byte
   compatible with the existing CRC32 result on every platform. Verify with
   known vectors and cross-platform peer digest tests.
4. Consider caching a partition only if every mutation to every byte in that
   partition is tracked, including DMA/HDMA, direct memory writes, device
   callbacks, game sidecars, and restore paths. A missing dirty mark can hide
   a real desync. Invalidate all affected caches on snapshot restore and
   before/after replay as required.
5. Do not replace full confirmation digests with partial hashes. If incremental
   hashing is introduced, retain periodic full recomputation and assert that
   cached and full values match in deterministic tests.

A digest speedup is unacceptable if it changes the digest domain, excludes
state that affects future simulation, includes presentation state, or makes
peer equality depend on execution order.

## Replay CPU optimization

- Report replay guest CPU separately from snapshot restore, digest generation,
  network coordination, and render/audio suppression.
- Use replay ticks and elapsed CPU time to derive microseconds per replay tick
  and total replay cost per episode.
- Avoid allocations in `rb_host_run_tick`, input publication, and resim
  callbacks. Reuse bounded scratch where ownership is explicit.
- Do not skip deterministic per-frame work, reorder emulated device updates,
  sample live controller input during replay, or parallelize guest state
  mutation. The replay callback must remain byte-identical in semantics to a
  normal simulation tick.
- Consider batching only host bookkeeping around replay, never multiple guest
  ticks into a different emulation order. Confirm the same final digest at
  every confirmed frame.

## Safe optimization sequence

1. Capture an unmodified profile baseline from `tools/rb_loopback.sh` and
   representative `tools/rb_sweep.sh` cells.
2. Add opt-in timing/allocation instrumentation; rerun identical seeds to
   quantify instrumentation overhead.
3. Remove the snapshot staging copy only if the pinned ring capture API is
   available and its ownership tests pass.
4. Re-profile before touching digest or replay internals.
5. Optimize only the dominant measured cost, one change at a time.
6. Run snapshot round-trip, digest mutation, deterministic two-peer replay,
   packet impairment, and long soak tests after each change.
7. Compare p50/p95/p99 and total CPU per simulated minute. Keep the change only
   when it produces a repeatable improvement without changing confirmed
   digests, input history, state-fork count, or recovery behavior.

## Acceptance gates

- Zero state forks and zero snapshot restore failures.
- Full digest equals any cached/incremental digest at every test checkpoint.
- Every snapshot tick restores the exact state captured for that tick.
- No snapshot slot aliases mutable scratch/spare memory.
- Replay produces the same confirmed-frame digests as the clean reference.
- Reported speedups repeat across multiple identical seeded runs and exceed
  measurement noise.
- Profiling disabled has negligible overhead and no behavioral effect.

No optimization is considered accepted solely because it reduces allocations
or makes a microbenchmark faster; the end-to-end loopback/sweep results and
deterministic replay checks decide.
