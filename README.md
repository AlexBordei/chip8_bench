# chip8_bench

A CHIP-8 emulator in pure Dart, built as a benchmark for **dart2wasm vs dart2js** during Flutter's WasmWeek (Aug 2026). It also plays the original 1990 Pong ROM, which was not strictly necessary but was the most fun part.

## Why CHIP-8?

I wanted a workload where the JS-vs-wasm delta is attributable to **codegen alone**, not the rendering pipeline: an interpreter hot loop over `Uint8List` with zero allocations in the loop, and a 64×32 framebuffer blitted in a single `CustomPainter`. Compute is ~99% Dart; rendering is negligible.

## Results (Flutter 3.47, release builds, same machine, same Chrome)

| | dart2js | dart2wasm |
|---|---|---|
| Emulated cycles/sec | 30–51M (varies by environment) | **~130M (same everywhere)** |
| JIT warmup | a few seconds | none — full speed from frame 1 |
| Speedup | — | **2.6–4.4x** |

Two takeaways:

1. **Consistency beats the multiplier.** Wasm delivered the same number in every environment tried (interactive window, headless, occluded tab). JS swung by 70% and needed JIT warmup.
2. **A benchmarking trap:** if your metric is cycles per *wall-clock* second, Chrome's requestAnimationFrame throttling (occluded/backgrounded windows) silently crushes the number ~4x. This harness normalizes by actual compute time — see `_computeUsSinceReport` in `lib/main.dart`. Otherwise you're measuring the compositor, not the compiler.

Caveats: one compute-heavy workload, one machine. UI-bound apps will see smaller gains, and packages relying on legacy `dart:html` / `dart:js` interop can block the wasm build entirely.

## Workload #2: ray tracer (floating-point)

`?mode=ray` runs a second workload: a minimal ray tracer (480×270, 3 spheres, checkerboard plane, hard shadows, one reflection bounce) in pure Dart — scalar math, zero allocations per pixel. Where CHIP-8 is integer/bit-op heavy, this one is pure floating-point.

| | dart2js | dart2wasm |
|---|---|---|
| ms/frame | 9–17 (varies by environment, JIT warmup) | **~7.7 (same everywhere)** |
| Speedup | — | **1.2–2.2x** |

## Workload #3: physics engine (memory-bound)

`?mode=phys` runs a third workload: 6,000 Verlet particles with circle collisions resolved through a spatial hash grid — heavy typed-array traffic and pointer-chasing rather than raw arithmetic.

| | dart2js | dart2wasm |
|---|---|---|
| ms/step (6,000 bodies) | ~1.96 | ~1.83 |
| Speedup | — | **~1.1x (near parity)** |

## Workload #4: JSON parsing (strings)

`?mode=json` parses a deterministic ~86KB JSON document (500 objects: strings, numbers, nested maps/lists) with `jsonDecode` and walks the whole structure into a checksum — the real-world path most apps spend time on.

| | dart2js | dart2wasm |
|---|---|---|
| ms/parse | ~0.48 | ~0.41 |
| Speedup | — | **~1.2x** |

The string-interop tax dart2wasm historically paid isn't visible here on Flutter 3.47.

## Workload #5: GC churn (allocation pressure)

`?mode=gc` deliberately breaks the zero-allocation discipline: each op allocates a 20k-node linked list plus 200 growable lists of boxed ints, traverses them, and lets everything die — WasmGC vs V8's generational collector on realistic object churn.

| | dart2js | dart2wasm |
|---|---|---|
| ms/op | ~0.146 | ~0.151 |
| Speedup | — | **~0.97x — the one workload where JS wins (barely)** |

## The five-point map

| Workload | Bottleneck | wasm speedup |
|---|---|---|
| CHIP-8 interpreter | integer / bit ops | **~4.4x** |
| Ray tracer | floating-point | **~2x** |
| JSON parse | strings / parsing | **~1.2x** |
| Physics grid | memory / cache | **~1.1x** |
| GC churn | allocation / GC | **~0.97x** |

wasm's advantage tracks how far the workload sits from what JS engines already optimize well: huge on bit-twiddling integer code, moderate on floats (JS runs doubles natively), thin on strings and memory-bound code, and gone entirely under allocation pressure — V8's generational GC is still a slightly better fit for object churn than WasmGC. What stays constant across all five: wasm hits the same number in every environment, with zero warmup.

## Run it

```bash
flutter test                                        # 25 tests on the emulator core

flutter build web --release --output build/web_js   # dart2js
flutter build web --wasm --release --output build/web_wasm

python3 -m http.server 8123 -d build/web_js &
python3 -m http.server 8124 -d build/web_wasm &
# open http://localhost:8123 and http://localhost:8124 side by side
```

The benchmark screen shows live cycles/sec (compute-time normalized) and mirrors the reading into `document.title` and the console (`BENCH mode=... cps=...`) so headless harnesses can scrape it.

## Pong

Open either build with `?mode=pong`. Paddle: **↑ / ↓** (or `1` / `Q`). Full CHIP-8 hex pad is mapped to `1234` / `QWER` / `ASDF` / `ZXCV`.

The ROM is the classic public-domain *Pong (1 player)* by Paul Vervalin (1990), embedded as bytes in `lib/pong_rom.dart`.

## Notes on the emulator

- Standard CHIP-8 instruction set, SCHIP-style quirks (`8xy6` shifts `Vx`, `Fx55`/`Fx65` don't increment `I`).
- Deterministic seeded xorshift32 for `Cxkk` — benchmark runs are reproducible.
- The synthetic benchmark ROM (draw + ALU + RNG + BCD + memory store + branches) is defined as bytes in `lib/main.dart`.

## License

MIT
