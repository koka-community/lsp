# Lazy constructors for decoding: an experiment

`lz.kk` hand-writes the types behind a completion list with Koka's lazy constructors: each type is a datatype whose ordinary constructors build values, plus one lazy constructor holding received JSON, which a `match` decodes one level of and memoizes in place.
`bt.kk` and `bl.kk` run the same workloads over the generated t-json API and over `lz`; `bench.kk` times them.

```sh
koka -O2 -i../.. -i. -o bench bench.kk && ./bench
```

## Results

2,000 completion items (176k chars), 50 reps, `-O2`, Koka 3.2.9, Apple M-series, one run at load average ~2.

| workload | t-json | lazy |
| --- | --- | --- |
| parse (shared) | 6.67 ms | |
| validate (shared) | 0.49 ms | |
| read label, kind, documentation | 2.41 ms | 0.45 ms |
| the same, trusting validation | 0.25 ms | |
| read labels only | 0.08 ms | 0.38 ms |
| read twice | 4.81 ms | 0.48 ms |
| build + encode | 4.99 ms | 4.79 ms |
| round trip, unchanged | 4.49 ms | 4.47 ms |
| round trip after reading | | 5.10 ms |

- The t-json read is slow because its optional accessors and union views check shapes against the table on every read; with the same reads trusting the up-front validation it is twice as fast as lazy.
- Forcing a lazy item decodes and allocates all its fields, so reading one field of each item is 4.7x slower than a t-json lookup.
- Memoization makes a second read nearly free; t-json pays the whole cost again.
- Building, encoding and an unchanged round trip cost the same: `show` dominates, and an unforced lazy value encodes as the JSON it was received as.

## What the language allows (Koka 3.2.9)

- Matching a lazy type has the `div` effect, so every function that reads a protocol value is `div` (handlers already are); generated code can hide it with `pretend-no-div`, a user's match cannot.
- A lazy body must not raise, so decoding is total: ill-shaped JSON decodes to defaults, which validated values never reach. No `Unknown` alternative is needed.
- Lazy constructors cannot appear in nested patterns: `Markup(MarkupContent(_, v))` is rejected, and each level needs its own `match`.
- A lazy constructor is public even without `pub`, so the JSON-holding constructor is part of the API.
- In-place memoization needs the lazy constructor to be at least as large as every result; a `maybe` field is stored unboxed in two words, so `CompletionItemJson` needs eight `pad` fields for five fields.
- A union constructor declared with a local qualifier (`tooltip/Plain`) is not recognized by the memoization check (`memoizeCon` in upstream `Kind/Infer.hs`), and falls back to an indirection; unqualified names memoize in place.
- Ordinary constructors take default parameters, so `CompletionItem("x", kind = Just(Function))` replaces the smart constructors, and unions need no injection functions.
