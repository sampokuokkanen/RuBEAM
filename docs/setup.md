# Setting up and testing

Versions, the test suites and what each needs. [Installing](install.md) has the steps from a fresh clone, and
[AGENTS.md](../AGENTS.md) the daily commands. The suites hold RuBEAM to two oracles: CRuby, for what a program prints, and
Rails, for what has to work.

- **Elixir master** (built from source, as the code uses compiler APIs newer than any release) on **OTP 29**, native (arm64
  on Apple silicon: an x86 Erlang under Rosetta segfaults). CI and development use Elixir `a736d85e6` and OTP 29.2.1.
- **Building:** `mix deps.get && mix escript.build`. exqlite compiles its NIF and SQLite, so a C compiler is needed (Xcode's
  command line tools on macOS). `mix.exs` applies `patches/exqlite.patch` to it first, with `patch`. After a change to that
  file: `mix deps.clean exqlite && mix deps.get`.
- **`mix test`:** the compiler, interpreter and parser tests. The parser oracle test uses `ruby` (Prism) and skips itself
  without it, as the vips test does without libvips' tools.
- **Rails scripts** (`zsh test/rails/run.sh`): every script in `test/rails/`, its output compared with CRuby's, recorded in the
  `.out` files. They need a checkout of Rails master, by default at `~/rubeam-vendor/rails-master` (`RAILS=…` elsewhere),
  tested at `fa4220e52bb9` (2026-12-15), and the gems of `test/Gemfile`. Rails is never edited: what doesn't suit is in
  `shims/patches/`. `SHARD=2/4` runs a part of the scripts, the parts made even by the times in `test/rails/seconds.txt`.
- **Action Cable** (`zsh test/cable/run.sh`): what WebSocket clients hear, against what they heard from Puma.
- **[ruby/spec](https://github.com/ruby/spec)** (`ruby test/spec/run.rb`), for String, Array, Hash and Integer: 2,587
  examples passed on 2026-12-28, of the 4,814 that pass in CRuby with the same runner, and a few more do since. Those that
  don't are listed in `test/spec/known/`, and a run fails when an example stops passing or a listed one passes. The runner is
  `test/spec/mspec.rb`, as mspec itself redefines methods of single objects.
- **Comparisons:** Ruby 4.1.0 with the gems of `test/Gemfile`, `puma` and `falcon`, `wrk`, `hyperfine`, and `redis-server` for
  Action Cable with several processes.
- **CI** (`.github/workflows/ci.yml`) runs all four suites on Linux at the commits above. The Rails scripts are split over 8
  jobs, two scripts at a time in each. A pull request reuses the classes main's last run compiled; `main` compiles everything
  from nothing. A newer push stops the older run of the same branch, on `main` too.
