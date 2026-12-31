# Working on RuBEAM

RuBEAM compiles Ruby, with value semantics, to the BEAM. It is written in Elixir. Read the README
first, then `docs/`: `semantics.md` is the specification of what Ruby means here (the rules table),
and the other pages record how each part works. The current goal is running Rails master, unmodified, as fast as possible.

## Standing decisions

- **Rails master only**, used as it is. What doesn't suit RuBEAM is changed in
  `shims/patches/<gem path>.rb` (replaces the file) or `.after.rb` (appended to it), never in the
  Rails checkout. A patch says why, in a comment.
- **Elixir master** on OTP 29, from source, native (`file $(which erl)` must say arm64 on a Mac: an
  x86 Erlang under Rosetta segfaults, exit 139). **SQLite** through exqlite.
- **Two oracles, CRuby and Rails.** CRuby says what a program prints: outputs are recorded from it
  (`test/fixtures/<name>.out`, `test/rails/<name>.out`), never written by hand, and RuBEAM must print the same.
  Rails says what has to work, and how far value semantics may go from Ruby: when Rails fails, RuBEAM is
  wrong until shown otherwise. Fix the compiler or the runtime if other Ruby code would hit the same, and
  patch Rails only for what relies on sharing or on something the BEAM hasn't got.
- **Rails is the oracle for speed too.** What counts is how fast a Rails app serves requests (`bench/rails/`), not a
  small benchmark. Don't add a Ruby feature that makes Rails slower, even for programs that don't use it: `binding`, for
  one, needs every local variable kept and readable by name, where each is now a plain BEAM variable.
  Such a feature raises, with what to write instead. If it can cost only the code that uses it, it's welcome: show that
  with request timings before and after.
- When a Ruby or Rails feature can't be supported under value semantics, it raises with a message
  that says what to do instead. It never silently does something else.

## Build and test

```sh
export PATH=$HOME/rubeam-vendor/elixir/bin:$PATH   # Elixir master; Homebrew's release can't run the build
export GEM_PATH=$HOME/rubeam-vendor/gems           # the gems of test/Gemfile
mix escript.build                 # ./rubeam
mix test                          # ~20 s; CI fails on any warning of Elixir's compiler
zsh test/rails/run.sh             # every Rails script vs CRuby's output, 4 at a time (JOBS=n); or: zsh test/rails/run.sh views_basic
```

A test is its files, in no list: `test/fixtures/<name>.rb` with `<name>.out` (recorded from CRuby)
runs compiled; `test/rails/<name>.rb` with `<name>.out` runs in `run.sh`. Only a fixture the
interpreter runs too, or one with a test of its own, is named (in `test/rubeam_test.exs`).

`ruby test/spec/run.rb [array string/split …]` runs ruby/spec's files for four core classes (3 minutes,
2 from the cache; `git clone https://github.com/ruby/spec ~/rubeam-vendor/ruby-spec` first). After
fixing a core method, `UPDATE=1` takes what passes now off the lists in `test/spec/known/`: read the
diff, nothing should be added to them (a line may change its kind). `OUT=<dir>` leaves each example's result and message.

What to run, and when (all the Rails scripts take 19 minutes compiled cold on an M1 Pro, under half of that
after a change to RuBEAM that leaves most generated code as it was, and 46 s from the cache; CI runs them in 8
parallel jobs, two scripts at a time, split by the times in `test/rails/seconds.txt`; a pull request takes the classes that
are as they were from main's last run. A newer push stops the older run):

- **Before a commit on a branch:** `mix test`, and the Rails scripts closest to the change
  (`zsh test/rails/run.sh ar_basics ar_dirty`).
- **Before opening a PR:** the review in `.claude/skills/rubeam-review/SKILL.md` (`/rubeam-review`), with what it finds
  fixed or answered.
- **Before merging a PR:** CI green on everything (one marked `[no ci]` has none to wait for).
- **Before a commit straight to `main`, or for a risky compiler change:** both suites in full, locally.

Rails scripts need `-I` flags for each Rails library;
`test/rails/run.sh` shows them. In zsh, a variable holding several flags is split with `$=I`.
Give long runs `</dev/null` so nothing waits on stdin. Set
`ERL_CRASH_DUMP=/tmp/erl_crash.dump` so crash dumps don't land in the repository.

`run.sh` compiles with `RUBEAM_QUICK_COMPILE=1`, without the passes of the Erlang compiler that only make code
faster: half the CPU time. CI does the same, and compiles 12 of the scripts as programs ship too (the `shipped` jobs):
for a change to what only those have, the optimisations or slim classes, run more of them here with
`RUBEAM_QUICK_COMPILE=0`. Never time a quick-compiled program. Quick compiles share the classes of Rails and the gems between scripts
(`docs/compiler.md`). The scripts have a cache of their own, `~/.cache/rubeam-rails` (1.5 GB a build).

Compiled programs are cached in `~/.cache/rubeam` (`RUBEAM_CACHE_DIR`), keyed by the entry file, the load path
and RuBEAM's own build; changed sources are noticed. A new build takes the classes whose generated
code is the same from the last build's entry, so keep the cache between builds. `RUBEAM_NO_CACHE=1`
compiles from scratch (to time a compile, or when a cached class is in doubt).

While working on `shims/`, set `RUBEAM_SHIMS=shims`: they're read from there, with no build after
each edit. Build before the last run of the tests all the same: the build is what ships.

## Seeing what happens

| | |
|---|---|
| `./rubeam --show-elixir f.rb` | the generated Elixir (small programs) |
| `RUBEAM_DUMP_QUOTED=f.bin` | the quoted program as a binary term (any size); `:erlang.binary_to_term`, then `Macro.prewalk` for the `def`s you want and `Macro.to_string` |
| `RUBEAM_DEBUG=raise` | every Ruby exception raised, rescued or not, with an Elixir stack |
| `RUBEAM_DEBUG_MUT="[],fetch"` | why methods of those names count as mutating: each definition, its file and line, and whether it still mutates once those names are taken as non-mutating ("root") |
| `RUBEAM_DEBUG_IVAR=@a,@b` | each write of those ivars, by class, and the type it was given (`any`: untyped) |
| `RUBEAM_DEBUG_MISSING=1` | every file that can't be loaded or parsed, and code that can't be compiled, in one run instead of stopping at the first. The program is neither run nor cached |
| `RUBEAM_DEBUG_REQUIRE=<text>` | the chain of files that led to each `require` of a file whose path has `<text>` in it |
| `RUBEAM_DEBUG_GO_ON=1` | an `include`, `prepend` or `extend` at run time that raises is printed and passed over: every one of a large program's in one run. Only to find them: the methods are missing |
| `RUBEAM_DEBUG_EXTEND=1` | the hidden classes made for `obj.extend(M)` (`Compiler.Extends`) |
| `RUBEAM_DEBUG_SCHEMA=1` | the schema cache read and the attribute readers compiled from it (`RuBEAM.SchemaReaders`), as Ruby source |
| `RUBEAM_TIME=1` | time per compilation phase |
| `RUBEAM_PROFILE=<fn>` | samples the processes running a function whose name contains `<fn>` (`prb_index`, `rs_find`) |
| `RUBEAM_PROFILE_CALLS=1` | with `RUBEAM_PROFILE`: every call from the first sample on, counted and timed (each function's own time, untraced callees included), with totals by layer. Setting the trace takes seconds; the processes sampled wait meanwhile, so a short run is counted whole, but other processes (the next requests of a server) aren't paused |
| `RUBEAM_PROFILE_MEMORY=1` | with `RUBEAM_PROFILE`: the words each function allocated (and what it calls outside RuBEAM), per run. Exact on a busy machine too. Takes a minute to report; `RUBEAM_PROFILE=prb_timed` with `bench/rails/request.rb` leaves its warm-up out |
| `RUBEAM_PROFILE_OVERHEAD_NS=<ns>` | with `RUBEAM_PROFILE_CALLS`: takes what tracing adds to each call off each function's time. Calibrate so the total matches the untraced time ((traced − untraced) / calls; about 76 ns on an M-series laptop, OTP 29) |
| `RUBEAM_PROFILE_CALLERS=<runs>` | with `RUBEAM_PROFILE`: every call into the runtime, exactly counted, by callee, by caller and by pair, per run |
| `RUBEAM_PROFILE_RUBY=1` | with `RUBEAM_PROFILE_CALLERS`: compiled Ruby functions counted too (how many runtime calls each Ruby call costs). Normalize by a function called once per request |
| `RUBEAM_PROFILE_SITES=<n>` | with `RUBEAM_PROFILE`: each dispatch through the runtime from compiled code (`obj_value_mcall`, `call`, `core_call`, …), by calling function, method name and receiver class; prints the n busiest sites and how many dispatches saw one class only |
| `RUBEAM_PROFILE_DUMP=f.bin` | with `RUBEAM_PROFILE_CALLERS`, `_CALLS`, `_MEMORY` or `_SITES`: the full counts (and times) as a binary term, for your own sums. Call times minus ~100 ns a traced call (calibrate against the untraced time) estimate each function's own cost |
| `RUBEAM_REDUCTIONS=<n>` | the reductions (BEAM work) of each thread, averaged over the last n: compares two builds on a busy machine, where timing can't |

Compiled Ruby methods are functions of `RuBEAM.Prog.<hash>.C_<Class>`: `rb_x`/`prb_x` for an
instance method `x`, `rs_x`/`prs_x` for a class method, `orb_x` when the method is overridden. Code
eval'd at run time (`class_eval` strings, `define_method`) lives in `Eval<hash>` modules.

## Measuring performance

- **Time requests in fresh processes.** The server runs each request in a new process, so a
  benchmark that loops in one process measures something else: its process dictionary grows (the
  boot leaves 40 MB there) and every collection copies it. `zsh bench/rails/request.sh` does it
  right; `BIN=ruby` gives CRuby's numbers. `zsh bench/rails/load.sh` serves the app and loads it with
  wrk. `zsh bench/rails/servers.sh` compares it with Puma and Falcon. Let it finish: it stops its servers.
- **`bench/rails/phases.rb`** times the pieces of a request alone (a query, routing and the
  controller, the full pages), against CRuby on the same file; `PIECE=<substring>` runs one, to
  profile it.
- **Compare two builds by alternating them** (old, new, old, new), several rounds each, and take the
  best of each. The machine needn't be idle, but don't time while your own builds or tests run, and
  give the load average (`uptime`) with the numbers. A difference counts when the two builds' ranges
  don't overlap; if they do, run longer (`N=1000 ROUNDS=8` for `phases.rb`: rounds of 0.1 s on a busy
  machine have shown a faster build as slower). Absolute numbers, like the tables against
  CRuby, need a quiet machine.
- **The sampler is biased.** `RUBEAM_PROFILE` reads stacks with `Process.info`, which sees a
  process where it was descheduled: NIF calls and receives show up more than they cost. A method
  ending in a tail call isn't on the stack: profile the loop that calls it. Treat its percentages
  as hints, and confirm by timing the operation in a loop (see `bench/rails/`). It can't profile
  requests: a request's process is descheduled after a fixed number of reductions, so samples land
  on the same few spots every time. Count calls for those (`RUBEAM_PROFILE=prb_one
  RUBEAM_PROFILE_CALLERS=200` with `bench/rails/request.rb`).
- **Reductions count function calls, not their cost.** Calling `:erlang.get` instead of Elixir's
  `Process.get` (two wrapper calls) cut reductions per request by 10% and time by nothing
  measurable. A change that removes calls without removing work needs timing, not reductions.
- **The call profiler counts exactly but times poorly**: each traced call costs about 0.1 µs, so
  many small calls look expensive. Use it for counts.

## What costs what

- **`persistent_term.put` of an existing key makes the VM scan every process.** Class-level state
  (`@x` on a class, `@@x`, `class_attribute`) is kept there, so writing it per request is a bug.
  Adding a new key copies the whole table.
- **A call whose name may mutate** (the analysis goes by name: if any class's `size` mutates, every
  `x.size` might) returns `{value, receiver, inout args}`, and the caller stores the receiver back
  (`RuBEAM.Mutation`, `RT.obj_value_mcall`, `Compiler.c_mut_call`). A holder's methods don't count: their writes aren't in
  the value. Where the receiver's type
  is known (an ivar, an RBS-typed parameter, self, a constant), the call is checked by that type
  instead (`typed_read?`). It costs little: a core receiver of a name that mutates elsewhere takes
  about 12 ns more a call (`/posts` has ~140 such calls, ~2 µs), a call between compiled methods about 4 ns
  (~1,340 of those).
- **Holders** (`include RuBEAM::Holder`) keep an object's state in the process dictionary, so
  copies share it: connections, requests, controllers, views, the output buffer. The key is
  an integer (`Holder.new_id`), which the VM doesn't hash: 8-13 ns a lookup, where `{:rubeam_holder, ref}` took
  32-56 (`/posts` reads ~350). Keep nothing else in the process dictionary under an integer.
- **Dynamic dispatch** (receiver's class unknown at compile time): a method that at most 12 classes have is called
  directly, by the object's class; other objects call their class module's function (~13 ns more: an export lookup, and
  the arguments in a list). Class receivers and methods defined at run time go through
  `MethodCache` (shared ETS table, versioned, published as a `persistent_term` snapshot that a
  lookup reads first; a lookup is ~95 ns, 45 for an object of a compiled class).
- **Sealed methods** (`lib/rubeam/sealed.ex`): core methods compiled inline, which a program can't
  redefine. Adding to the list is how a core read gets a fast path. Rails must not redefine them.
- **exqlite calls run on dirty schedulers** (about 1.6 µs per call, 5-20 when one has to wake): batch them.
  Short SELECTs don't (`read_step`, `patches/exqlite.patch`).

## Known problems

- `super` from a method eval'd at run time doesn't match the compiled calling convention.
  `shims/patches/action_view/layouts.after.rb` avoids it for layouts.

## Writing

- **Commit messages:** the subject says what changed and the measured effect ("…: 7-10% more
  requests/s"). The body is a short list of the changes. Commit milestones on `main`.
- **No CI for a change without code** (documents, comments, skills): `[no ci]` in the message of the branch's last commit,
  which skips the pull request's run, and in the pull request's title, which skips `main`'s after the merge.
- **README:** short, for someone new: what RuBEAM is, the main rules, what runs, headline numbers.
  Details go in `docs/`.
- **`docs/`:** keep it current. Each feature's section says how it works, what it costs, and what
  isn't supported yet, with measured numbers and the load average they were measured at. What an
  optimization gained goes in `performance.md`, what's missing or differs in `limits.md`.
- **Code comments** say why, not what. Don't reformat files you didn't change (`mix format` on a
  whole file rewrites unrelated lines).
