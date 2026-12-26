# Setting up and testing

Versions, the test suites and what each needs. [AGENTS.md](../AGENTS.md) has the daily commands.

- **Elixir master** (built from source; the code uses recent compiler APIs) on **OTP 29**, native
  (arm64 on Apple silicon: an x86 Erlang under Rosetta segfaults). Development so far: Elixir
  `f44e5f76f`, OTP 29.2.1; until 2026-12-22, OTP 28.
- `mix deps.get && mix escript.build`. exqlite compiles its NIF and the SQLite amalgamation, so a
  C compiler is needed (Xcode command line tools on macOS).
  `mix.exs` applies `patches/exqlite.patch` to it first (with `patch`). After a change to that file:
  `mix deps.clean exqlite && mix deps.get`.
- `mix test`: the compiler, interpreter and parser tests. The parser oracle test uses `ruby` (Prism)
  and skips itself without it.
- **For Rails:** a checkout of Rails master, by default at `~/rubeam-vendor/rails-master`
  (`RAILS=…` elsewhere). Rails is used as it is, never edited: what doesn't suit is in
  `shims/patches/`. Tested at `fa4220e52bb9` (2026-12-15). `zsh test/rails/run.sh` runs every
  script in `test/rails/` and compares its output with CRuby's, recorded in the `.out` files.
- **For comparisons:** Ruby 4.0.10 with the Rails gems' own dependencies (`concurrent-ruby`, `i18n`,
  `rack`, `sqlite3`, …), `falcon` for the HTTP benchmark, `wrk`, `hyperfine`.
- **CI** (`.github/workflows/ci.yml`) runs both suites on Linux, with Elixir and Rails at the commits
  above and the gems in `test/Gemfile`. `SHARD=2/4 zsh test/rails/run.sh` runs a part of the scripts,
  the parts made even by the times in `test/rails/seconds.txt`.
- **[ruby/spec](https://github.com/ruby/spec)** (`ruby test/spec/run.rb`), for String, Array, Hash and
  Integer: 2,292 examples pass, of the 4,731 that pass in CRuby with the same runner. Those that don't
  are listed in `test/spec/known/`, and a run fails when an example stops passing or a listed one passes.
  The runner is `test/spec/mspec.rb`: mspec itself redefines methods of single objects.
