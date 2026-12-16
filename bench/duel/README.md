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
compiled program, which on small programs is most of Corundum's time
(fib: ~100ms of CPU per process on YJIT, ~520ms on Corundum, with the
program itself ~40ms on both). `bin/run` turns off the schedulers'
busy-waiting, which would otherwise count as CPU time.
