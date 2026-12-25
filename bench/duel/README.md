# Corundum against YJIT with Duel

[Duel](https://github.com/sferik/duel-ruby) compares two versions of a tree
and fails if the candidate is slower. Here the two "versions" differ only in
the Ruby that runs the programs:

- `yjit/` (baseline): `bin/run` is `ruby --yjit`
- `corundum/` (candidate): `bin/run` is this repo's `corundum --compile`

Both trees link the same benchmark definitions (`shared/duel/`) and the
programs in `bench/` (`programs/`). Each program is a `duel_process`
benchmark: a whole process, judged on its CPU time (children included) and
peak memory. Duel itself (and the process that starts each benchmark) runs
on CRuby; only the benchmarked programs run on Corundum.

Run it from the candidate tree, with a checkout of duel-ruby (its runtime
dependencies, fiddle and prism, ship with Ruby 4.0):

```sh
mix escript.build
cd bench/duel/corundum
ruby -I ../path/to/duel-ruby/lib ../path/to/duel-ruby/exe/duel \
  --base ../yjit --candidate . --processes 3 --force [--filter '^fib$']
```

Each program's first run on Corundum compiles it (into the compile cache);
the measured runs are cached ones.

Being whole processes, these timings include BEAM startup and loading the
compiled program, which on small programs is most of Corundum's time: an
empty program takes 470 ms of CPU and 115-120 MB on Corundum, 30 ms and
19 MB on YJIT. `bin/run` turns off the schedulers' busy-waiting, which would
otherwise count as CPU time.

Duel 0.5.0 (sferik/duel-ruby 01ac6e1), Ruby 4.0.7 with YJIT, Apple M1 Pro,
2026-12-25, `--processes 3`, load average 5-7. CPU time a process; the
fourth column takes the empty program's 470 ms off Corundum's:

| program | YJIT | Corundum | less startup | peak memory |
|---|---:|---:|---:|---|
| fib | 80 ms | 587 ms | ~117 ms (1.5x) | 18 -> 108 MB |
| fib_typed | 80 ms | 582 ms | ~112 ms (1.4x) | 18 -> 109 MB |
| loop | 504 ms | 841 ms | ~371 ms (0.7x) | 18 -> 109 MB |
| objects | 265 ms | 793 ms | ~323 ms (1.2x) | 18 -> 135 MB |
| collections | 399 ms | 1,375 ms | ~905 ms (2.3x) | 65 -> 575 MB |
| strings | 269 ms | 1,619 ms | ~1,149 ms (4.3x) | 78 -> 338 MB |
| weakness_push | 50 ms | 542 ms | ~72 ms (1.4x) | 18 -> 115 MB |

After the core-method fixes (`map`, `split`, `tally`) and the startup work
(docs/performance.md, "Startup"): an empty program now takes 230 ms of CPU
and 96-99 MB. Same machine, load average 2-9:

| program | YJIT | Corundum | less startup | peak memory |
|---|---:|---:|---:|---|
| fib | 76 ms | 345 ms | ~115 ms (1.5x) | 18 -> 93-95 MB |
| fib_typed | 77 ms | 333 ms | ~103 ms (1.3x) | 18 -> ~95 MB |
| loop | 481 ms | 567 ms | ~337 ms (0.7x) | 18 -> 93-95 MB |
| objects | 249 ms | 538 ms | ~308 ms (1.2x) | 18 -> 121-122 MB |
| collections | 384 ms | 639 ms | ~409 ms (1.1x) | 65 -> 452 MB |
| strings | 270 ms | 574 ms | ~344 ms (1.3x) | 78 -> 270 MB |
| weakness_push | 45 ms | 316 ms | ~86 ms (1.9x) | 18 -> 100-101 MB |

Duel exits 1 here, as Corundum is the candidate and slower. `duel runtimes`,
which compares one tree on several Rubies, can't take Corundum yet: its
in-process benchmarks run Duel's worker (sockets, `load` at run time) on
the runtime. Process benchmarks, all this suite has, are started from CRuby.
