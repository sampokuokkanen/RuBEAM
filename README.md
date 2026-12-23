# Corundum

[![CI](https://github.com/sampokuokkanen/corundum/actions/workflows/ci.yml/badge.svg)](https://github.com/sampokuokkanen/corundum/actions/workflows/ci.yml)

Ruby syntax, immutable semantics, compiled to the BEAM.
(Ruby is a variety of corundum: same crystal, different character.)

```
mix escript.build
./corundum examples/value_semantics.rb
./corundum -e 'a = [1]; b = a; b << 2; p a'   # => [1]
./corundum --show-elixir bench/fib_typed.rb   # print the generated Elixir
./corundum --interp examples/objects.rb       # force the tree-walking interpreter
```

A hand-written lexer and parser in Elixir reads Ruby syntax (no Ruby needed). The compiler
turns the AST into Elixir quoted code, which `Code.compile_quoted/2` loads as BEAM modules.
One dependency: exqlite (with Ecto's `db_connection`), for ActiveRecord on SQLite.

## Setting up

- **Elixir master** (built from source; the code uses recent compiler APIs) on **OTP 29**, native
  (arm64 on Apple silicon: an x86 Erlang under Rosetta segfaults). Development so far: Elixir
  `f44e5f76f`, OTP 29.2.1; until 2026-12-22, OTP 28.
- `mix deps.get && mix escript.build`. exqlite compiles its NIF and the SQLite amalgamation, so a
  C compiler is needed (Xcode command line tools on macOS).
- `mix test`: the compiler, interpreter and parser tests. The parser oracle test uses `ruby` (Prism)
  and skips itself without it.
- **For Rails:** a checkout of Rails master, by default at `~/corundum-vendor/rails-master`
  (`RAILS=…` elsewhere). Rails is used as it is, never edited: what doesn't suit is in
  `shims/patches/`. Tested at `fa4220e52bb9` (2026-12-15). `zsh test/rails/run.sh` runs every
  script in `test/rails/` and compares its output with CRuby's, recorded in the `.out` files.
- **For comparisons:** Ruby 4.0.10 with the Rails gems' own dependencies (`concurrent-ruby`, `i18n`,
  `rack`, `sqlite3`, …), `falcon` for the HTTP benchmark, `wrk`, `hyperfine`.

- **CI** (`.github/workflows/ci.yml`) runs both suites on Linux, with Elixir and Rails at the commits
  above and the gems in `test/Gemfile`. `SHARD=2/4 zsh test/rails/run.sh` runs a part of the scripts.
- **[ruby/spec](https://github.com/ruby/spec)** (`ruby test/spec/run.rb`), for String, Array, Hash and
  Integer: 2,288 examples pass, of the 4,731 that pass in CRuby with the same runner. Those that don't
  are listed in `test/spec/known/`, and a run fails when an example stops passing or a listed one passes.
  The runner is `test/spec/mspec.rb`: mspec itself redefines methods of single objects.
- **Core methods given arguments they don't take** raise CRuby's errors, after its conversions (`to_str`,
  `to_int`, …). `tool/core_args.rb` asks CRuby what each method takes and writes
  `lib/corundum/core_args.txt`, which is read only once a call has failed: requests take as long as
  before. A call that Ruby takes and Corundum doesn't yet says "Corundum doesn't have String#tr_s …".

Compiled programs are cached in `~/.cache/corundum` (by entry file, load path and Corundum build; a changed source file is noticed); the first run of a
Rails script compiles for a minute or two, later runs load in about a second.

After an edit, only the classes whose generated code changed are compiled again. The whole program is
parsed, analysed and its code generated as before, then a class whose code hashes to what it was at the
last compile takes its modules from the old cache entry, so no dependencies are tracked. This needs
generated names (temporaries, throw tags, hidden methods) to be the same at each compile:
`Corundum.Fresh` makes them from the source line or the class they're in, never from a VM-wide
counter. For `test/rails/views_basic.rb` (1,113 modules; load average 5-11, so not an idle machine):
52 s from scratch, 21 s after an edit to `ActionDispatch::Response` (1 module compiled), 31 s after
one to a helper that `ActionView::Base` includes (9 modules, one of them the biggest). An edit that makes a method name mutating changes the code
of every class calling that name. `CORUNDUM_TIME=1` says how many modules were as they were.

A new build of Corundum does the same with the cache entry of the build before it: it generates all
the code again, and compiles the classes for which it now generates something else. The hash covers
what else a compiled class depends on: Corundum's structs, the compiler's options, Elixir and OTP. An
Action Controller app (1,115 modules) after a change to the runtime alone: 15 s, 43 s from scratch
(load average 10); the modules are byte for byte those of a compile from scratch. All 32 Rails
scripts, 4 at a time: 227 s, 1,105 s from scratch (load average 33-47, their own). The methods the
boot compiles (`class_eval` of text) are reused the same way.

`CORUNDUM_SHIMS=shims` reads the shims and patches from that directory, not from the build, so an edit
to one needs no `mix escript.build`.

What a boot compiles is kept in the entry as well: methods from source text (`class_eval`), and the
module a route set compiles to. It's added when the program ends, or when its server starts listening.
The compile context (every class's syntax tree: 46 MB for the bench app) stays packed until code that
isn't in the entry has to be compiled, such as a template rendered from a directory given at run time.
The bench app's warm start, load average 7-9, best of three alternating rounds: loading 2.5 -> 1.6 s, boot
1.96 -> 1.45 s, 4.9 -> 3.5 s in all, and the VM's memory 350 -> 227 MB.

The parser emits Prism-shaped nodes. `test/parser_oracle_test.exs` diffs our AST against
Prism's; it is the only thing that uses `ruby`, and it skips itself when `ruby` isn't installed.
The parser accepts Ruby constructs Corundum rejects (globals, `@@vars`, `module`, …) so the
runtime can explain the conversion instead of printing a bare syntax error.

## The rules

| Ruby                                   | Corundum                                                       |
|----------------------------------------|----------------------------------------------------------------|
| `b << 3` mutates the object `a` and `b` share | rebinds `b` to a new array; `a` is untouched (value semantics) |
| `h[:k] = v`, `s.upcase!`, `p.x = 1`    | copy-on-write + rebind the variable                            |
| `[1].push(2).push(3)`                  | `ImmutableError`: no variable to rebind                        |
| `a << x << y`                          | same as Ruby: `<<` returns its receiver, so it's `a << x; a << y` |
| `(h[k] \|\|= []) << x`, `Thread.current[:k] << x` | same as Ruby: the element is read again through `h` (a variable or `Thread.current`, with a plain key) and goes back into it |
| `x.freeze`                             | x: a value is nobody else's to change. A change to what the source shows is frozen raises FrozenError, at no cost at run time: `"a".freeze << "b"`, a constant, or a local variable assigned once, with a literal frozen there, by `# frozen_string_literal: true`, or by `x.freeze` before the call. A frozen instance variable, parameter or object can still be changed |
| blocks close over variables            | a block passed to a call (`map`, `each_pair_of(s) { h[k] = v }`, `super { }`) may rebind the caller's locals and, in a mutating method, `self`: the writes come back when the call returns. Escaping lambdas/procs close over **values**; reassigning an outer local raises, and so does a block that changes one after its call has returned (a callback kept in an ivar) |
| `return` in a lambda                   | ends the lambda, as in Ruby (in a block or a proc: the method) |
| `1 / 0.0`, `Float::NAN`                | Infinity and NaN, as in Ruby, though the BEAM's floats have neither. Except between values known to be floats while compiling (typed parameters, `x = 1.5`), which are divided natively: ZeroDivisionError |
| `n.times { e = x }`, `xs.each { d[j] = e }` | same as Ruby: blocks of `times`/`upto`/`downto`/`each`/`each_with_index`/`each_char`/`reverse_each`/`each_pair`…/`loop` can't escape, so they run as loop bodies and may rebind locals |
| `@x = ...` in any method               | allowed: the method is *mutating* (like Swift's `mutating func`) and the caller rebinds the receiver: `cb.discard_a(e)` rebinds `cb` |
| a method mutates an argument (`list << x`, `cb.match(e)`) | the parameter is **inout**: its final value comes back and the caller's variable is rebound |
| `d = c; d.incr` changes `c` too        | `c` is untouched: no two variables share an object (the one place Ruby code behaves differently) |
| `h[k] << x`, `@grid[i][j] = v`         | same as Ruby: `t = h[k]; t << x; h[k] = t`, rebinding each container in turn |
| objects have identity                  | equality is structural; equal values are the same value (a bare `Object.new` sentinel is the exception: each is distinct) |
| reopen a class                         | adds to it (methods, `include`s); a redefinition replaces the earlier method, in load order, and `alias_method` copies the one current at that point (ActiveSupport's `alias_method :x_without_y, :x` chains). All resolved at compile time |
| redefine a basic operation of a core class (`Integer#+`, `String#==`, `Array#each`, `Hash#fetch`, `is_a?`), `equal?` in any class, or `==`, `!=`, `superclass` on a class (`def self.==`) | a `RuntimeError`, as in ZRuby: compiled code does these inline (list: `lib/corundum/sealed.ex`; `a.equal?(b)` is a match, 126 -> 7 ns). Any other core method can be redefined, and any class of the program's own can define them on its instances |
| `$globals`                             | don't exist, except read-only `$stdout`/`$stderr`/`$stdin` (and `STDOUT`/`STDERR`/`STDIN`), `$0`/`$PROGRAM_NAME`, and `$LOAD_PATH`/`$:` (the `-I` directories; changing it changes nothing loaded, as every require was resolved at compile time) |
| `LIST << x`, `RENDERERS.target = @all` on a constant | in its module body, part of the constant's value; elsewhere the changed value is written back, and every process sees it (each write makes the VM scan every process: not per request). A constant bound to a literal is inlined where it's read, so a change to it raises |
| `@@class_vars`, `@x` in a module body  | class-level state of their lexical owner, shared by every process like class ivars (see [ActiveSupport](#activesupport-and-compile-time-lowering)) |
| `status, headers, body = response = app.call(env)` | `response` reads as `[status, headers, body]` afterwards, so `headers[k] = v` shows in it (the one aliasing idiom rewritten) |
| `Proc#binding`, `eval`, `instance_variable_set` | don't exist (they would need a reified environment)   |
| Thread + Mutex                         | `spawn { }` → Future, `pmap`, all on BEAM processes. `Mutex`/`Monitor`/`Queue` exist; with nothing shared there's nothing to lock, so `synchronize` just runs its block |
| `attr_reader` + `initialize`           | `attr_reader` alone gives a Data-style constructor             |

Locals can still be rebound in their own scope, so `while` loops with `i += 1` work.

## The compiler

Value semantics is what makes compilation straightforward. A block can't reassign an outer
local, there's no `binding`, and classes are closed, so every variable can become a plain
BEAM variable and every method call target is known at compile time.

- **Locals are SSA.** `if`/`case`/`begin` return a tuple of the locals they rebind. A `while`
  loop becomes a tail-recursive closure carrying those locals. `break`/`next` are throws with
  static tags, emitted only when used. A guard clause like `return x if c` becomes an
  `if/else`, not a throw, also inside a `while` loop that is a statement of the method body: the
  loop closure returns `{:__rb_ret, value}` and the rest of the method runs in the other branch.
- **Closed world.** Each class becomes a module. Inherited methods become delegating
  functions and `super` is a static call. Call sites switch on the receiver's class and call
  the owning module directly, and so do class methods called on a class held in a variable
  (`klass = self.class; klass.strict_loading_mode`: 235 -> 141 ns, `klass.primary_key` 201 -> 123;
  names a core value answers, like `[]`, are left to their own fast paths). A plain `attr_reader` is inlined as a map match. Every method
  without `*rest`/keywords gets a positional entry point per accepted arity
  (`prb_dot(self, other, blk)`; optional parameters get one clause per arity that fills the
  defaults), so statically resolved calls build no argument list. An `initialize` that only
  assigns ivars builds the object in one step.
- **Static facts.** Constants bound once to a literal (`VALID = %w(+ -).freeze`,
  `IntClass = 1.class`) are inlined. `x.is_a?(K)` and `when K` against a known class compile
  to a type test or a match on the class and its subclasses (includes are tracked, so mixins
  count).
- **Arrays.** Locals indexed in loops are kept as vecs: a tuple up to 32 elements, then a
  32-way persistent vector (`lib/corundum/pvec.ex`, 2–3 `elem` calls per read). Vec-ness
  flows through calls to functions, module functions and methods with optional parameters.
- **Types.** A per-scope fixpoint infers `:int`/`:float`/`:str`/`:bool` for locals. Known
  integer arithmetic compiles to raw `:erlang.+`. Unknown operands get an inline
  `is_integer` fast path, with generic dispatch as the fallback.
- **Signatures.** rbs-inline comments are checked at runtime, and their types feed
  inference:

  ```ruby
  #: (Integer) -> Integer
  def fib(n) = n < 2 ? n : fib(n - 1) + fib(n - 2)
  ```

  This compiles to `def prb_fib(rb_self, r_n, rb_blk) when is_integer(r_n)`, a `TypeError`
  clause for anything else, and a check on the return value. Ruby sees an ordinary comment,
  so the file still runs under `ruby`.
- **Fallback.** Constructs the compiler doesn't handle yet raise `Compiler.Unsupported`, and
  the CLI runs the program on the interpreter instead (`CORUNDUM_VERBOSE=1` says why).
  Every test snippet runs on both backends and the output must match.

## Modules and `require`

- `require "a/b"` / `require_relative "x"` are resolved **at compile time**, like loading an
  Elixir module. The file is parsed once and its definitions spliced in. `-I dir` adds to the
  search path. A missing file is a compile-time error.
- `module` is a static namespace. `extend self` / `module_function` / `def self.x` /
  `class << Mod` give module functions (`Text::Levenshtein.distance`). Under `extend self` the methods
  a module includes are its functions too, `super` reaches them, and a class can still include the
  module (`test/fixtures/extend_self_includes.rb`). Classes and constants nest.
  Constants resolve lexically, then through the class's ancestors, as in Ruby.
- `include M` copies M's instance methods into the class at compile time (the class's own methods
  win). Modules nobody includes keep only their module functions. Copied methods resolve
  constants where they were written.
- `extend M` in a class body, and the `def self.included(base) = base.extend(ClassMethods)` hook,
  make M's methods class methods (`super` in them reaches the superclass's class method).
- `obj.extend(M)` on one object gives it another class: a hidden subclass of its own that includes M,
  made while compiling (`Compiler.Extends`, `test/fixtures/object_extend.rb`). `super`, `is_a?`,
  `M.extended` and `clone` work as in Ruby; `class`, `inspect` and `subclasses` don't show it. It is
  made for the class the object is seen to be made of (`x = C.new; x.extend(M)`), or, where that
  isn't known, for each class with the methods M calls on self or through `super`. Any other object
  raises when it's extended, saying what to do, and so does one whose state is shared
  (`Corundum::Holder`). `singleton_class` and `def obj.x` on an object aren't supported.
- `alias`/`alias_method`, `undef`, `private :name`, `module X; end unless defined?(X)`, and
  `unless 0.respond_to?(...)` backport guards are resolved statically.
- Modules are compiler-only: the interpreter still rejects them.
- A require that isn't on the load path is looked up like RubyGems does: the newest installed gem
  (`GEM_PATH`, else `ruby -e 'puts Gem.path'`) whose `lib/` has the file. Requires inside class
  bodies, methods and `begin/rescue` load up front. `require "x" if RUBY_VERSION < "3.5"` and
  `require_relative "m" unless defined?(Rack::Multipart)` are decided at compile time. Requires
  under a runtime condition stay unloaded.
- An autoloaded file goes where Ruby's lazy load would have run it: after the files it uses as it
  loads, including those that files it needs but that aren't loaded yet will use (each is parsed
  once more for that: about 7% more loading time). `ActiveSupport.on_load` blocks and
  `register_detail` blocks run later, so what they name doesn't count, but
  `run_load_hooks(:name)` uses what the `on_load(:name)` blocks before it name.
  `test/rails/boot_order.rb` names `ActionView::LookupContext` and `ActionDispatch::ParamBuilder`
  in the main script. What a script names of a library goes before its first statement that names
  the library: a method called there may use it already (`test/rails/aj_basics.rb`).
- `Struct.new(:a, :b, keyword_init:)`, `Forwardable` (`def_delegators`), `class X < Hash`/`Array`/`String`,
  `instance_eval`/`instance_exec` DSL blocks and static `defined?` are expanded at compile time.

## Rack and the HTTP server

Rack 3.2 runs **unmodified** from the installed gem: `Rack::Builder` (`use`/`map`/`run`, via
`instance_eval`), `URLMap`, `Request` (`params`, `GET`/`POST`, nested query parsing, cookies),
`Response`, `MockRequest`, `Utils` and middleware such as `ContentLength`
(`test/fixtures/rack_app.rb`, output identical to CRuby). One file of Rack is patched
(`shims/patches/rack/response.after.rb`: `Response#write` appended through a bound `Method`).

```
corundum serve [config.ru] [-p 9292] [-o 0.0.0.0]
```

`serve` turns `config.ru` into a `Rack::Builder` block at compile time (no `eval`) and runs it on
`Corundum::Server` (`require "corundum/server"`; also `Rackup::Handler::Corundum`). The server is
pure OTP (`lib/corundum/native/server.ex`): a `gen_tcp` acceptor per scheduler, a BEAM process per
connection, HTTP/1.1 keep-alive (and HTTP/1.0's `Connection: keep-alive`, answered in kind, as `ab -k` needs) and chunked request bodies, parsed by the VM's `http_bin` packet
mode. Because values are immutable, connections share nothing and need no locks. Each request runs
the app on its own copy, so state an app object keeps in ivars **doesn't carry over between
requests**. Constants and class-level state do.

`wrk -t4 -c64` on an M1 Pro, against the same `config.ru` (Builder + `map` + `ContentLength` +
`Rack::Request#params`):

| | req/s | avg latency |
|---|---|---|
| Corundum (`corundum serve`) | 61.5k | 1.2 ms |
| CRuby 4.0 YJIT + Falcon 0.57, 8 processes | 83.3k | 1.5 ms |
| Corundum, bare lambda app (no Rack) | 86.0k | 0.8 ms |

### A real gem: `text` 1.3.1

`./corundum -I path/to/text/lib script.rb` with `require "text"`. **The whole gem runs unmodified**
and gives CRuby's output for every algorithm (`gemtest/run_text.rb`, checked in the test suite).
Times are in-program seconds from `gemtest/bench_text.rb`, median of 7:

| algorithm | YJIT | corundum | |
|---|---|---|---|
| levenshtein | 0.009 | 0.011 | 1.2× |
| soundex | 0.041 | 0.064 | 1.6× |
| white_similarity | 0.013 | 0.028 | 2.2× |
| double_metaphone | 0.015 | 0.038 | 2.5× |
| porter_stemming | 0.009 | 0.024 | 2.8× |
| metaphone | 0.018 | 0.068 | 3.8× |

The regexp-heavy algorithms are slower mainly because `:re.run` costs ≈265 ns per call on the
BEAM, against ≈60 ns for Onigmo on short strings. Metaphone runs 25 `gsub!`s per word. Regexps
that are plain literals (`/th/`, `/^wr/`, `/mb$/`) skip PCRE and use `:binary.match`.

What the gem needed:
- iterator blocks compiled as loops; small arrays as tuples
- regexps (below)
- reopening `module Text` across files; `module_function :name`
- `BUGGY = STANDARD.dup; BUGGY[0] = …` (constants can be built inside their module body)
- `@cache[k] ||= …` memoization (a mutating method, see below)
- `String#chop`; `tr` with ranges and `^`

## Regexps

Ruby regexps compile to Elixir `Regex` (PCRE2), cached per literal:
- Ruby `^`/`$` are line anchors (PCRE `multiline`), Ruby `/m` is PCRE `dotall`, `\h` is a hex digit
- named groups turn plain groups non-capturing, as in Ruby
- `=~` `!~` `match` `match?` `===` (`case/when`), `sub`/`gsub` (string with `\1` `\k<n>`, hash,
  or block), bangs, `scan`, `split`, `index`, `slice`/`[]`, `Regexp.new/escape/union`, MatchData
- `\w`, `\d`, `\s` are ASCII as in Ruby, while `\b` and POSIX classes (`[[:alpha:]]`) are
  Unicode-aware; `\uXXXX`/`\u{…}` escapes work
- `$~`, `$1…`, `` $` ``, `$'` are frame-local as in Ruby: a compiled method that can match saves and
  restores its caller's last match; methods without regexps pay nothing. Nor does a method that never
  asks for the match (ZRuby's idea) and only tests literals: `s =~ /x/`, `!~`, `===`, `match` and
  `when /x/` then make no match data (`Compiler.quiet_match`; `if s =~ /json; (\w+)/` 686 -> 428 ns,
  what `match?` takes, a `case` of two regexps 1,049 -> 730 ns). `=~`, `===` and `match` of String and
  Regexp can't be redefined, as `match?` can't
- `xs.map(&:name)`, and the like for the methods that just call their block, compiles as
  `xs.map { |x| x.name }`: 4 elements 313 -> 138 ns (`Compiler.sym_block`). Neither this nor the
  above changes a Rails request measurably (`/posts` 545-560 µs before, 549-551 after; load average 6-8)

**Simple regexps skip PCRE.** On OTP 29 `:re.run` costs ≈250 ns a call before it looks at the
subject (≈500 with Unicode options); CRuby's whole `match?` takes ≈60. A regexp without groups,
alternation or `\b` (literals, `.`, `\s\d\w\h` and their negations, bracket classes with ranges and
`[:space:]`, `^ $ \A \z \Z`, greedy and lazy quantifiers, flags `i` and `m`) is compiled once into a
list of items (`lib/corundum/regexp_simple.ex`) and matched by a backtracking loop over the binary.
Start positions come from a loop over the bytes that tests the first item, and an `/i` literal
(`/XMLHttpRequest/i`) compares 7 bytes at a time with the case bit masked. A match it can't decide as
PCRE would (a non-ASCII subject under `/i`, which PCRE folds by Unicode's tables, or invalid UTF-8
where it must decode) goes to PCRE. Times per `match?`, PCRE in brackets:
`/[;,"\s]/` on `"text/html"` 106 ns (274), `/\A[[:space:]]*\z/` (`String#blank?`) 95 (303),
`/XMLHttpRequest/i` 152 (345), `/[^a-z]/` on 16 letters 117 (288). A request for `/posts` takes
698–708 → 678–680 µs, `/posts/3` 564–571 → 555–559 µs (load average 6–7). `test/regexp_simple_test.exs`
matches random patterns against PCRE at every offset. Not yet: groups and alternation, which most
`gsub`/`scan` rule tables have; and finding the regexp costs ≈40 ns (`persistent_term` keyed by
its source, which is hashed on every call).

## Mutation: Swift-style value semantics

Objects are values, but Ruby code that mutates them keeps working. A whole-program pass
(`lib/corundum/mutation.ex`, shared by both backends) works out, per method name:

- **mutating methods**: the method assigns ivars (`@hunk << e`, `@n += 1`, `@cache[k] ||= v`) or
  calls a mutating method on `self`. It returns `{value, new_self}`, and the call site rebinds
  the receiver variable (`cb.finish`, `@callbacks.match(e)`, or implicit self).
- **inout parameters**: the method mutates a positional parameter it never reassigns
  (`enum << x`, `callbacks.discard_a(e)`, or passing it on to another inout position).
  `p ||= default` doesn't count as reassignment. The final value comes back and the caller's
  argument variable is rebound.

So `traverse_sequences(a, b, callbacks)` followed by `callbacks.diffs` works as in Ruby. What
changes is **aliasing**: `d = c; d.incr` leaves `c` alone, because no two variables share an
object. Escaping blocks (lambdas, procs) hold a copy of `self` and can't mutate it
(`ImmutableError`, also for `@h[k] = v` or `@a << x` there; a holder keeps the change). Iterator blocks (`each`, `times`, `loop`…) run as loop bodies, so they can.

`dup` and `clone` of an object run its class's `initialize_dup` or `initialize_clone`, then
`initialize_copy`, on the copy, as in Ruby. A class without them pays only the lookup; a record, which has seven, takes 56-161 µs to `dup`.

### Instance variable types

(A name a core class changes its receiver with, like `push` or `delete`, keeps doing so when the
program defines it too: the program's methods add to what the core's does.)

The analysis goes by name, so if any class's `include?` changes its receiver, `@set.include?(x)`
returns `{value, receiver, inout args}` and `@set` is stored back, and so is `self`, which a block
has to box. `Compiler.IvarTypes` works out what each ivar can hold, per class: the classes of every
value assigned to it in that class, its ancestors and its descendants (literals, `X.new`, `dup`,
results of core methods like `Hash#merge`, other ivars), plus `nil`. When each of those classes
resolves the method to one that changes nothing (decided by a fixpoint together with the mutation
pass), the call compiles as a read: a direct call per class (`C_Set.prb_include?`, or the core
builtin for a Hash, Array or String) and nothing stored back.

An ivar written in a way the pass can't follow is untyped and keeps the protocol: `attr_writer`,
`obj.instance_variable_set`, `instance_eval`, its name in a string passed to `class_eval`, or an
assigned value of unknown class (a parameter, most method results). A `instance_variable_set` with
a computed name isn't seen; if it puts in something whose method does change it, the call raises
(`RuntimeError: @set.include? changed @set … compiled as a read`) rather than lose the change.
`CORUNDUM_DEBUG_IVAR=@a,@b` prints what each write of those ivars was typed as.

In Rails it removes the box and dynamic dispatch from `Mime::Mimes#valid_symbols?` (105 times a
request), but most ivars Rails reads are set from parameters, so the effect so far is small: 2.6%
fewer reductions for `/posts`, within noise in time. It adds about 1.4 s to an uncached compile
of the Rails app (the mutation pass: 3.2 → 4.6 s). `shims/set.rb` builds `@hash` from a literal so
that it types.

**RBS comments** (`Compiler.Rbs`), read as [ZRuby](https://github.com/tenderlove/zruby) reads them,
add types the assignments can't give. `#: (Array[String], TypeTable) -> void` above a def types its
parameters (one it never assigns), and an ivar assigned from one takes that type;
`@x = v #: T` and `attr_reader :x #: T` declare an ivar's type in its class, whatever else is
assigned it; a call on a typed value gets an `attr_reader`'s ivar type or the def's declared return
type. Calls on typed parameters compile as reads too, and the mutation pass uses them (so
`Context#type_at` in ActiveModel, which passes its `indexes` parameter on, no longer counts as
changing anything). A class named in a type includes its subclasses, but a core class is itself
alone: `Hash[String, Integer]` means a Hash, not every Hash subclass some gem defines. Rails master
has these comments on ActiveModel's attribute sets. A program's own signatures are checked when a
method is entered (`TypeError`); a library's aren't, so a wrong one in Rails shows up only if a call
compiled as a read changes its receiver, which raises (`… correct the comment`) instead of losing
the change. For `/posts` this is another 1.2% fewer reductions, not measurable in time yet: most of
what the protocol still costs there is `Type::Integer#deserialize(value)` and its kind, whose
parameters have no comment.

**self and constants** are typed too. In a method of a core value class (`class String; def
blank?`), self is that class or a subclass of it, so a bare `empty?` or `getbyte(0)` there is a read
when no such class of the program changes anything in it (a name the program never defines must
be the core class's own; a Kernel function like `format` stays untyped). A constant has the type of
what's assigned it (`BLANK_RE = /…/` is a Regexp), looked up from the class's namespace outward.
Neither shows in request time yet. ActiveSupport's `String#blank?` counted as changing self through
its rescue branch (`ENCODED_BLANKS[encoding].match?(self)`, an untyped receiver);
`shims/patches/active_support/core_ext/object/blank.after.rb` drops that branch, which only served
other encodings (a binary string beyond ASCII is never blank, as in CRuby; it raised here before).
`Hash#blank?` still counts, because some Hash subclass's `empty?` changes it. They matter once parameters are typed
from their callers, so that `Type::Integer#deserialize(value)` can see what `value.blank?` does.

`Hash.new(0)` / `Hash.new { |h, k| h[k] = [] }` work. A read of a missing key returns the default
**without storing it**, because reads never mutate. `h[k] << x` does store.

### A real gem: `diff-lcs` 1.6.2

`require "diff/lcs"`, gem source unmodified: `lcs`, `diff`, `sdiff`, `patch` and string LCS give
CRuby's output (`gemtest/run_lcs.rb`, in the test suite). The gem's core is mutable callback
objects passed by reference, which the inout inference above handles.

| call (`gemtest/bench_lcs.rb`) | YJIT | corundum | |
|---|---|---|---|
| `lcs` (400 elements) ×20 | 0.0166 | 0.034 | 2.1× |
| `diff` ×20 | 0.0205 | 0.040 | 2.0× |
| `patch` ×10 | 0.0104 | 0.023 | 2.2× |
| `sdiff` on strings ×20 | 0.0203 | 0.043 | 2.1× |

The first working version was 4.4–8× slower. The rest of the gap is mostly `replace_next_larger`'s
binary search: a persistent-vector read costs a few `elem` calls where YJIT reads a C array.

What it needed: mutation inference, mixins, `class << X`, aliases, `undef`, constants inherited
from superclasses, `Hash.new` with a default block, `h[k] << x`, enumerator chains
(`reject.with_index`), `loop do`, `flatten` through `to_ary`, and integer bit operators.

## Strings are UTF-8

Corundum follows [ZRuby](https://github.com/tenderlove/zruby)'s rule: a string is UTF-8 or binary,
and nothing else. There is no per-string tag; `encoding` is `UTF-8` for valid UTF-8 and
`BINARY (ASCII-8BIT)` otherwise. Other encodings exist only at the edges, through `encode`:

```ruby
text  = bytes.encode("UTF-8", "Shift_JIS")   # in: convert before doing anything else
bytes = text.encode("Windows-31J")           # out: bytes to write somewhere
```

Supported: UTF-8, US-ASCII, ASCII-8BIT, ISO-8859-1, UTF-16/32 (LE/BE), Shift_JIS, Windows-31J
(CP932, also `SJIS`) and EUC-JP. The Japanese tables (`priv/encodings`) were dumped from CRuby in
both directions, so every character converts as CRuby converts it (CP932's NEC/IBM duplicates
included). `invalid:`/`undef:`/`replace:` work, and failures raise CRuby's
`Encoding::InvalidByteSequenceError`/`UndefinedConversionError` with CRuby's messages.
As in ZRuby, one end of a conversion must be UTF-8 (`Shift_JIS` → `EUC-JP` raises
`ConverterNotFoundError`), binary bytes need a named source (`bytes.encode("UTF-8")` raises),
`Encoding::US_ASCII` is UTF-8, and `force_encoding("Shift_JIS")` raises `ArgumentError` pointing
at `encode`. Byte strings that CRuby would tell apart only by tag are equal here
(`sjis_bytes == raw` is `true` where CRuby says `false`). `test/fixtures/encoding.rb` is checked
against CRuby and `encoding_zruby.rb` against ZRuby's own tests. The Nokogiri shim's `encoding` argument converts its input the
same way, and a declared `encoding="Shift_JIS"` in the document is ignored.

## ActiveSupport and compile-time lowering

ActiveSupport's core extensions run unmodified (`test/fixtures/active_support_core.rb`: `blank?`/
`presence`, `index_by`/`index_with`/`many?`/`pluck`/`pick`/`sole`/`in_order_of`/`compact_blank`/
`maximum`, `Range#to_fs`, `suppress`, `Digest::UUID.uuid_v5` — same output as CRuby). Rails boots by
running metaprogramming, so the approach is the one Sam Ruby's [Roundhouse](https://intertwingly.net/blog/2026/04/18/Introducing-Roundhouse.html)
takes ([lowering](https://github.com/roundhouse-rb/roundhouse/blob/main/docs/pipeline/lower.md)): *no
metaprogramming over runtime data*. When a macro's arguments are literals, what it would generate at
boot is known, so `Corundum.Lower` generates it at compile time as plain definitions:

| at boot in Ruby | at compile time in Corundum |
|---|---|
| `mattr_accessor :level, default: 3` (and `cattr_*`, `mattr_reader`/`writer`, block defaults, `instance_reader: false`…) | `def self.level` / `def level` (and writers) over `@@level` |
| `thread_mattr_accessor :current` | the same over the process dictionary: a Ruby thread's state is a process's here |
| `@@x`, `@@x ||= v`, `@x = …` in a module body | class-level state of the lexical owner (persistent_term: cheap reads) |
| `delegate :a, :b=, to: :target, prefix:, allow_nil:` / `Delegation.generate(self, […], to: :@value)` / `delegate_missing_to` | `def a(...) = target.a(...)` etc. (generated as source, parsed) |
| `%w(year month).each { \|m\| define_method("#{m}!") { … } }`, `… { class_eval <<-RUBY … RUBY }` | unrolled; the folded heredoc is parsed as Ruby |
| `alias_method :at_without_coercion, :at` then `alias_method :at, :at_with_coercion` | resolved in load order: aliases copy the definition current at that point, a later `def` replaces an earlier one |
| `x.blank?`, `x.present?` (ActiveSupport's, on every core class) | answered inline for nil, true/false, numbers, String, Array, Hash and Symbol (`RT.blank?`); only an object calls its method. Done only while each core class's `blank?`/`present?` is still the one from `core_ext/object/blank.rb` |
| `Range.prepend(M)`, `prepend M` | M's methods win; the class's own move aside for M's `super` |
| `include Other` in a module | Other's methods copied in (own ones win), transitively |
| `undef_method :x`, `ruby2_keywords`, `silence_redefinition_of_method` | `undef x`; no-ops |

A macro with computed arguments stays a call, and fails as unsupported. A few files lean on CRuby
details and are patched (`shims/patches/active_support/`, each says why): the `remove_const` +
`singleton_class.prepend(const_missing)` shuffle in `enumerable.rb`, `$VERBOSE` in
`kernel/reporting.rb`, `UnboundMethod#bind_call` in `name_error.rb`, `DescendantsTracker` (the
hierarchy is closed: `Class#subclasses`/`descendants` come from the program), the `module_eval`
generators in `module/attribute_accessors*.rb` and `delegation.rb` (replaced by the lowering above),
ERB::Util's prepended modules, and OptionMerger's undef-everything loop. tzinfo's string deduper
(identity interning) is the identity function.

Stdlib pieces that are C in CRuby are shims: `date` (a Julian Day Number; civil math on OTP's
`:calendar`, `Date`/`DateTime` parse/strftime/arithmetic/`>>`, `Date` ranges), `yaml`/`psych`
(a YAML 1.1 subset in Ruby: block and flow collections, Psych's scalar resolution, block scalars,
anchors/aliases/`<<` merges, `permitted_classes`/`aliases:` checks, and Psych's emitter layout),
`json`, `digest`, `openssl` (digests, HMAC, PBKDF2 and AES-128/192/256 in GCM and CBC, on `:crypto`), `securerandom`,
`socket` (constants only), `thread`/`monitor`, `singleton`, `delegate`, `weakref`, `concurrent-ruby`'s `Map`/atomics.
`Array#pack`/`String#unpack` cover integer (`C S L Q n N v V`, `<`/`>`), `U`, `a A Z`, `H h`, `m`, `x`.

`class_attribute` is lowered (each class keeps its value in a class-level box, and the reader walks
up to the defining class; `test/rails/class_attr.rb`). Not there yet: `ActiveSupport::Concern`'s `included do`/`class_methods`, TimeWithZone
(`super` into builtin class methods, `SafeBuffer`'s loops over `String` methods), BigDecimal.

## ActiveRecord on SQLite

ActiveRecord (Rails master) creates tables, saves, queries, updates and destroys on SQLite through
exqlite (`test/rails/ar_basics.rb`). Its connection pool sits on Ecto's `DBConnection`, which owns
the connections and replaces one whose process died; callers wait in order of arrival, up to
`checkout_timeout`. `Thread` is a BEAM process (`test/rails/ar_pool.rb` runs several against one
pool). Not supported: async queries, `pin_connection!`; a `Queue` is a value, so pushes from another
thread aren't seen.

**Objects with identity.** A few Rails objects (a connection, a request, a route set) are shared by
everyone who holds them. `include Corundum::Holder` keeps such an object's state in the process
instead of in the value; `publish` makes it readable from every process. A run of ivar writes of plain
values (an `initialize` setting 32 of them, as `QueryIntent`'s does) stores the state once, not once
per write: 1% fewer reductions per request. So does a value that calls a method of the object that
can't see its state (`@time = now` in `Notifications::Event#start!`: no ivar, self, block or `yield`
in any definition of `now` in the class or a subclass): 388 -> 324 holder writes in a `/posts`
request, too few to time. Keeping each ivar under its own process-dictionary key, instead of one map
a holder, was tried: reads and writes in a loop got 3-20x faster, but `/posts/3` got slower (564-569
-> 581-584 µs, load average 5-11), as most writes in a request are a new object's first, and every
dictionary entry is scanned at each collection. A mutating call on a holder hands back the same handle, so the
caller doesn't store its receiver back (0.5%).

Active Record models are holders too (`shims/patches/active_record/base.after.rb`): a record's
associations keep it as their owner, so `post.author = a` writes `author_id` into the post, and
`a.posts` builds its scope from `a`'s id. As values, those writes went to the association's copy and
were lost. It costs about 2% on a page that lists records (`/posts` 1062 -> 1087 µs, best of four
alternating rounds; `/posts/3` unchanged). A record's state lives in the process that made it:
`give`/`take` move it to another.

**Change tracking.** In Ruby a record and its mutation tracker share one set of attributes. Here
the tracker held a copy, so what was assigned after anything had asked `changed?` was left out of
the SQL of `save`: `post.comments.create!(…)` saved a nil `post_id`.
`shims/patches/active_model/dirty.after.rb` makes the tracker from the attributes as they are at
each use, and keeps only the forced changes (`test/rails/ar_dirty.rb`). `/posts` (717 µs, `main`
716), `/posts/3` (596, `main` 591) and `create!` (721, `main` 671; the ranges overlap) time the same,
best of four alternating rounds. Finding and updating a record went from 782-983 to 1025-1097 µs: it
now reads the old `updated_at` and writes the new one, which it used to leave out (load average 7-15).

A method made at run time (`define_method`, a `class_eval` string, `delegate`) can't replace one
the class inherits compiled: its objects call their module's functions directly. That raises at
boot, naming the class and method; the fix is to define it in the class's source, in a patch.
`CollectionProxy`'s delegations to its scope (177 query methods, computed by Rails at load time)
are written out in `shims/patches/active_record/associations/collection_proxy.after.rb`, which
checks its list against the one Rails computes and raises if Rails has changed it.

A method defined on a core class at run time (`String.define_method(:shout) { … }`, or in
`Array.class_eval { … }`) is found before the builtin of that name, as in Ruby, whether it's
called by name, with `send` or through `method`. Calls on core values look for one only once a
core class has changed since compiling. That flag is a function's code (`Corundum.CoreChanged`,
reloaded when it turns true): a persistent term would cost 24 ns on about 250 calls a request.
Rails' boot changes no core class, and requests time the same (`/posts` 799 µs both, best of
three alternating rounds).
After boot, strict mode raises instead (see `respond_to?` below). A block that uses `self`,
nested in a block run with another `self` (`class_eval`, `instance_exec`), is compiled with
`self` as a parameter too, since it may be a method's body itself.

## Routes, compiled as Phoenix compiles them

ActionDispatch's routing DSL runs as it is (`resources`, `namespace`, `constraints`, `concern`,
`direct`, `mount`, `redirect`, …). Journey's automaton is replaced: when a route set is drawn, each
route becomes function clauses, and the BEAM's pattern matching finds the route.

```elixir
def match(from, "GET", [{"users"}, {id}]) when from <= 3, do: [3, [["id", id]]]
```

What a pattern can't say (a requirement like `/\d+/`, a glob) is checked by the route's regexp
afterwards. `routes.set.clause_source` prints the clauses. Phoenix does this when the application
compiles; here it happens at boot, about 1.5 ms per route (drawing it included). Splitting and
matching a path takes about 0.5 µs, with 400 routes as with 1,600.

`test/rails/routes_basics.rb` and `routes_dsl.rb` (195 lines of routes, matches, redirects and URL
helpers) print what CRuby prints. URL helpers are methods of `routes.url_helpers`; including that
module into a class isn't supported yet, and dispatch to controllers is untested.

## Views: ERB compiled with the program

Rails compiles a template the first time it's rendered: Erubi turns it into Ruby source, and
`module_eval` makes that a method of the view class. Here every `.erb` file under `app/views`
(next to the main file or `config.ru`) and under each `--views DIR` is translated while the program
loads, and becomes a method of `ActionView::Base` compiled with everything else.
`ActionView::Template` runs that method instead of compiling (`lib/corundum/views.ex`). The
translation follows Erubi as Rails sets it up, so pages are byte for byte what CRuby renders.

Output is iodata, as in Phoenix. Template text and `<%= %>` values go straight to the output
buffer through natives, and the buffer's content is a nested list that is joined once.
`ActionView::OutputBuffer` is one object however many copies refer to it (`Corundum::Holder`), so
`capture`, `content_for` and `with_output_buffer` swap and restore it as in Rails. Views are
holders too: an `@title` set in a template is seen by the layout.

Rails compiles a template once per set of local names. Here there's one method: a bare name the
template doesn't assign (`post`) is read from `local_assigns` when it's there, and is a method
call otherwise. Classes are closed, so there's no view class per controller. The app's own
`…Helper` modules and the modules given to `helper` are included into `ActionView::Base`, as
Rails' default `helper :all` would have them on every controller. Each `helper_method` becomes a
view method that calls the controller, and so do the flash types (`alert`, `notice`, those of
`add_flash_types`). A controller's layout is found by a method reading
`layout`, its conditions and the implied name, instead of one generated per class.

The flash is a holder (`shims/patches/action_dispatch/middleware/flash.after.rb`), so what a
controller puts in it is what the view and the session see (`test/rails/flash_types.rb`). Methods
from `class_eval`'d text keep the visibility the text gives them (`private def x`), as far as
visibility goes here: private methods aren't listed, answered for, or actions, but calling one
doesn't raise.

Sessions are kept in cookies, encrypted (`ActionDispatch::Session::CookieStore`), and CRuby and
Corundum read each other's: `test/rails/sessions_cookies.rb` has a session CRuby wrote. `env` is a
value, so what an action puts in it isn't seen by the middleware around it. The session, its options
and the cookie jar are holders, and `ActionDispatch::Cookies` makes the jar before it calls the app
(`shims/patches/action_dispatch/`). A controller stores its CSRF token itself, as the middleware
can't find the controller in its `env`. Signed, encrypted and permanent cookies and CSRF tokens work
as in Rails. A decrypted cookie comes out in one piece, once its tag is checked: `Cipher#update`
returns an empty string and `final` all the data. Untested: sessions in a cache or a database.
A request that doesn't touch the session takes 204 µs, one that reads it (and the flash) 549 µs and
one that changes it 439 µs. CRuby with YJIT takes 78, 158 and 134 µs (load average 11).

`test/rails/views_basic.rb` renders pages with a layout, a partial collection, `link_to`, escaping
and `<%==` as CRuby does. Not yet: URL helpers in views, strict locals (`<%# locals: %>`), template
error line numbers, and templates added while the server runs. A template outside those
directories, or `render inline:`, is compiled at run time as Rails does (Erubi, then
`module_eval`), into an `Eval` module (`test/rails/views_runtime.rb`), once a run: the module is
every process's, and the source's hash finds it (`Corundum.Cache`; before, each request compiled its
templates again, `/posts` 873 ms -> 3.4 ms in an app whose views weren't next to it). An inline template's method
is never removed: Rails removes it with a finalizer when the template is collected, and a value
has no identity to be collected on its own (`shims/patches/action_view/template/inline.after.rb`).

## Active Job, Active Storage, Action Text

The parts of these that [Campfire](https://github.com/basecamp/once-campfire) needs, being added one
by one. Each has a script in `test/rails/` that prints what CRuby does:

- **Active Job** (`aj_basics`): the inline and test adapters, callbacks, `discard_on`, `rescue_from`,
  `after_discard`, arguments and GlobalIDs. A job is a `Corundum::Holder`, since its callbacks and
  handlers change it, and so is the test adapter. An Array carries no `ruby2_keywords` mark, so a
  job's last symbol-keyed Hash is passed as keywords when its `perform` takes some, and as a Hash
  when it takes none.
- **Active Storage** (`active_storage_disk`): the disk service, and content types by `marcel`. The
  attachment and blob models are untested.
- **Action Text** (`action_text_fragments`): fragments. The rich text model is untested.
- **Action Cable** (`cable_basics`): broadcasting, connections and channels (subscribe, stream,
  perform, reject, unsubscribe) with the inline adapter, given an object where the WebSocket would
  be. `shims/patches/action_cable.rb` declares the files that Zeitwerk finds in Rails. The server,
  connections, channels and adapter are `Corundum::Holder`s, so they live in one process, and tasks
  Rails gives to a thread pool run in place. Not yet: WebSockets themselves, timers
  (`periodically`), and subscribers in another process than the broadcaster; the first two raise.

They need `Enumerator::Lazy` (`shims/lazy.rb`, infinite ranges included) and `IO.copy_stream`, each
loaded when a program mentions it. Request times are as before (`/posts` 545-595 µs against 540-676,
`/posts/3` 461-501 against 461-498, seven alternating rounds, load average 7-30).

## Rails performance

`bench/rails/` is a small HTML app: a layout, a list of 10 posts with a partial per row, and one
post, from routes through ActionController::Base and ERB to ActiveRecord on SQLite.
`bench/rails/request.sh` times one request, each in a fresh process as the server runs them.
`bench/rails/load.sh` serves it and loads it with `wrk` (`BIN=ruby` for CRuby with YJIT under
Falcon). Both return the same bytes. Apple M1 Pro, December 2026:

| | Corundum | CRuby 4.0 YJIT |
|---|---:|---:|
| `/posts`, one request | 0.55 ms | 0.18 ms |
| `/posts/3`, one request | 0.46 ms | 0.14 ms |
| `/posts`, 8 cores, 32 connections | 7,500 requests/s | 11,400 requests/s (8 processes) |
| `/posts/3`, 8 cores, 32 connections | 8,900 requests/s | 15,900 requests/s |

A request takes about 3× as long here as on YJIT, and a loaded server answers 1.5–1.8× fewer
(load average 6-17). Little of that is one place: when first counted, a request made about
2,600 calls of compiled Ruby and about 10,000 calls into the runtime. Most of the latter come
from value semantics: a call to a method whose name may mutate returns
`{value, receiver, inout args}`, the receiver is stored back, and objects with identity
(controller, view, output buffer) read and write their state in the process dictionary. What's
been done so far:

- **Reads of a Hash or Array where some `[]` may mutate.** About 40 of Rails' `[]` methods count
  as mutating (several memoize, and the analysis goes by name), so every `h[k]` went through the
  mutating protocol. Where the receiver is a plain Hash or Array, `[]`, `size`, `key?` and `empty?`
  are now read inline.
- **SQLite rows a chunk at a time.** Each exqlite call runs on a dirty scheduler (about 1.6 µs to
  switch), and stepping row by row cost more than the rows. A query of 10 rows: 160 → 68 µs.
- **Storing back only what changed**, which also fixed `Notifications.instrument` rebuilding its
  subscription snapshot on every call (6.8 → 1.3 µs).
- **Notifications without a Handle.** An action fires three events (`start_processing`,
  `process_action`, `render_template`), each to a `StructuredEventSubscriber` that re-emits it
  through the EventReporter: 13, 13 and 21 µs here against CRuby's 2.5, 2.5 and 4.5, about a
  fifth of an empty action. `Instrumenter#instrument` now starts and finishes Rails' four
  built-in group kinds itself, keeping what each needs between the two (an Event, a start time)
  in locals instead of a Handle and an object per group: about 1,000 → 625 calls an event, the
  empty action 221 → 213 µs (`bench/rails/callbacks.rb`, load average 7-10). Finish now gets the
  payload as the block left it: subscribers never saw `payload[:status]` or the exception the
  block raised (`test/rails/notifications.rb`). Most of what's left is the EventReporter's filters
  and `consumes?` checks (3.2 µs a `notify` against 0.6).
- **Constant hashes, Strings.** A constant Hash of 16 pairs or more keeps a map of them beside
  it, written where constants are written, and `CONST[key]` reads that
  (`Rack::Headers::KNOWN_HEADERS`, 150 pairs, read 8 times a request: 0.46 -> 0.11 µs, CRuby
  0.07). So do `fetch`, `key?` and the like, and reads where the receiver's type is known
  (`RT.const_hash`, which checks that the value is still the constant's): `Rack::Mime.mime_type`,
  a `MIME_TYPES.fetch` over 650 pairs called twice a request by `ActionDispatch::Static`, 5.2 ->
  0.26 µs, and `FileHandler#attempt` 36 -> 27 µs (CRuby 10). Two Strings compare inline where the left operand's type isn't known (`String#==` is
  sealed). A core method the compiler couldn't resolve statically is called by its atom, without
  the extension lookup when no core class has one of that name. `ascii_only?` scans 8 bytes
  at a time (`String#blank?` asks it). The empty action 226 -> 219 µs, /mixed 244 -> 217
  (load average 11, best of three alternating).
- **Builtins of a value self.** In a Hash, Array or String subclass, a call without a receiver
  to a builtin of the base (`default_proc`, `key?`) that no class self may be defines, and with
  no `method_missing` among them, calls the builtin. It doesn't look the name up first, but
  still checks for methods defined at run time (`RT.static_rest/7`;
  `test/fixtures/value_self_builtin.rb`). `HashWithIndifferentAccess#dup` 4.4 -> 3.9 µs, CRuby
  0.31.
- **Controller config inherits live.** A controller class's config is an InheritableOptions over
  its superclass's. In Ruby the parent is that object; here it was a copy made with the subclass,
  so a setting made on `ActionController::Base` later (a logger, `config.x = v`) never reached
  controllers already loaded. The options now keep the parent's class and read its config as it
  is (`shims/patches/abstract_controller/base.after.rb`, `active_support/ordered_options.after.rb`).
  And `config.x = v` was lost on any InheritableOptions with a parent: its Hash has a default
  proc, which the runtime didn't count as a Hash, so `x=` went to `method_missing` as a read
  (`test/rails/controller_config.rb`). A config read costs 1.8 µs against CRuby's 0.16 (each
  level a Hash miss and a block); an action makes two.
- **Extension lookup by name.** A call on a core value that isn't compiled inline asks whether
  the program added a method of that name to the value's class (`class String; def squish`):
  about 150 times an empty action. The table was by class, each class's holding every name its
  ancestors added (Object's, which ActiveSupport fills, included), found among 25 by comparing
  strings; it's now by name first, so a name nobody added is one lookup. Empty action 213 → 210 µs,
  `/mixed` (before, after and around callbacks) 225 → 216 µs (load average 7-10).
- **Method lookup.** A method defined at run time (`define_method`, `class_eval`: Rails' attribute
  readers) is kept by the process that looked it up: 400 → 170 ns a call. Each request is a new
  process, so that copy started empty every time (about 360 lookups a request copied a row out of
  the shared table and stored it again); the table is now also published as one persistent term
  once lookups stop adding rows, read without copying: `/posts` 8% faster. Calls on objects of
  compiled classes are direct module calls (35 ns, YJIT's level).
- **Where a request's time goes.** `bench/rails/phases.rb` times each piece alone, each in a fresh
  process (µs, best of 3×300; CRuby with YJIT on the same file):

  | | Corundum | CRuby |
  |---|---:|---:|
  | `Post.find(3)` | 252 | 75 |
  | `Post.order(:id).to_a`, 10 rows | 497 | 119 |
  | routing + controller, `render plain:` | 356 | 78 |
  | `GET /posts/3` | 866 | 143 |
  | `GET /posts` | 1,545 | 190 |

  A loaded row costs about 27 µs here against 5 µs, and calls into core methods were part of why:
  `Builtins` matched a method's name, a string, against one clause after another, so reaching
  `size` on an Array cost about 180 ns (`each`, near the top, 15). The calls Rails makes most are
  answered first (`first`, `any?`, `nil?`, `to_s`, `Hash#[]`/`key?`/`fetch`: 180 → 30 ns), and the
  per-type functions (`arr`, `string`, `num`, `hsh`, `klass`, `generic`, …) select their clause
  on the name as an atom, which the VM jumps on: any method 55–80 ns (`join` 580 → 300), the
  conversion (`binary_to_existing_atom`, about 35 ns) included. Bodies still get the name as a
  string. Compiled code passes the atom along where it names the method literally
  (`obj_value_mcall`, inlined core reads), and `Builtins.call` hands it on to the per-type
  functions, so those calls skip the conversion. Together, `/posts` 6–9% faster.

- **What a call is known to need, decided when compiling.** Counted exactly, an empty action
  (`head :ok`) ran 1,236 compiled Ruby functions and 5,100 runtime functions: the runtime calls,
  not the Ruby code, were the time. Several layers did at run time what the compiler knows:
  - the name's atom is passed to `RT.call`/`RT.core_call` too (not only `obj_value_mcall`);
  - a name no core class has a compiled method of (`Compiler.ext_names`) skips the look for one
    (`RT.call_plain`; the look, `ext`, was about 110 ns);
  - a call on an object of a class the compiler can't tell calls the class module's function
    where it is, not through `obj_value_mcall`'s `apply` (about 70 ns a call). It's applied to the
    finished code, as `core_read` and `core_blank` find the calls they rewrite by matching them;
  - `Process.clock_gettime(…)` and other builtin class methods go to `Builtins` directly, and a
    bare `super()` in a Hash or Array subclass's `initialize` (HashWithIndifferentAccess) returns
    the object instead of building an empty one to merge;
  - a patch's RBS comments are read: an appended patch is a file of its own (its lines were the
    gem file's, so its comments were looked for there). `Response#__headers=` declares
    `Rack::Headers`, so `@headers` is typed and `@headers[k]` calls `Rack::Headers#[]` directly.

  Reductions per request: empty action 14,348 → 13,662, `/posts/3` 38,343 → 36,691, `/posts`
  55,031 → 52,650 (about 4–5%). Not timed: the machine's load average stayed above 9.

- **Dispatch sites, counted.** `CORUNDUM_PROFILE_SITES` counts the runtime's dispatches from
  compiled code by site and receiver class. An empty action makes 303, at 154 sites; 287 only ever
  see one class there, mostly a String, Hash or Array that came in as a parameter, an untyped ivar
  or another method's result, so type inference of locals would reach a fifth of them. Sending
  those core values straight to their builtin at each site (a clause per core class having the
  name) was tried: dispatches fell to 276, but reductions didn't, as the clause has to check first
  that no core class changed at run time, and that check costs what the dispatch did. Typing
  `Rack::Request`'s `@env` as a Hash (an RBS comment in a patch) changed nothing either: the typed
  path only takes calls that change nothing, and `@env[k] = v` changes `@env`. `RT.core_call` sends
  a Hash straight to its builtin, as it did a String or Array.
- **A method a core class gets at run time is found on every path.** `Array.define_method(:none?)`
  wasn't, where some class's `none?` changes its receiver: the mutating protocol's call on a core
  value (`RT.obj_value_mcall`) went to the builtin without looking. It looks now, as `RT.call` and
  `RT.core_call` did; until a core class changes, that's one call answering a constant: about 200
  reductions a request (empty action 13,662 → 13,863, `/posts` 52,594 → 53,086), a few ns each.
- **`IsolatedExecutionState` is the process's own state.** Rails' per-thread state (the
  connection's owner, the notifications registry, the handle stack) was one Hash in the process
  dictionary: each write built a new Hash and stored it back. Each key is now an entry of its own
  (`Corundum.Native.ExecutionState`, through `__native__`); `key?` answers nil before the first
  write, as Ruby's does before it makes the Hash. Reductions: `select_all` 7,545 → 7,237,
  `/posts/3` 36,741 → 36,405, `/posts` 53,086 → 52,544 (about 1%). `Fanout#start` pushed its handle
  onto the stack there through a local, a change to a copy: `Instrumenter#finish` popped nil. It
  stores the stack back (`test/rails/execution_state.rb`).
- **A block knows its parameters; an `attr_accessor` writer is a function.** A compiled block is
  a bare function, so `Proc#arity` was -1 and `#parameters` didn't exist: Rails, which picks a
  notification subscriber's kind by them, gave `subscribe(name) { |event| … }` the event's name, not
  the Event. The block's function now has a second clause: called with `:__corundum_params__`
  (never an argument list) it answers its parameter list, and `arity`/`parameters` ask it for a
  function compiled from Ruby. And a class module had its `attr_accessor`'s reader but no writer:
  `event.payload = p` (each notification) went through `$handle_undefined_function` and
  `RT.missing_method`. The writer is compiled now. `/posts` 52,544 → 52,107 reductions.

- **`class_attribute` readers walk natively.** A reader looks for a value on its class, then each
  superclass up to the one that defined it. Lowered as Ruby, each step was a call to the class's
  `__ca_x_box` through the method cache, plus `==` and `superclass`. Records read several of these
  as they are built (`strict_loading_by_default`, `inheritance_column`), so they took about 18% of
  `Post.instantiate`. `RT.class_attr` reads each class's box from its `persistent_term` key:
  `instantiate` 9.8 → 7.8 µs, `Post.new` 19 → 16 µs, `Post.order(:id)` 34 → 29 µs, and 5% fewer
  reductions for `/posts` (measured at a load average of 7, so the times are rough).

- **Class-level memos kept.** `@h[k] ||= v` in a class method compiled as a read, as it does in an
  instance method that can't change its object, so the write was lost: every
  `Ractors.store_if_absent(:k) { Concurrent::Map.new }` built its map (and the caches in it) again
  on each request. It now stores the class-level state, once per key. Calls on a class named by a
  constant also skip the method cache where the compiler knows the method: `Klass.new` under the
  mutating protocol, `St[k] = v` and `St[k] ||= v` on a class with its own `[]`/`[]=`, and the
  sentinels of hoisted defaults, which went to `method_missing` in Hash subclasses. Lookups per
  `/posts/3` request: 455 → 318; `/posts` 1.58 → 1.38 ms, `/posts/3` 0.91 → 0.78 ms.

- **SQL kept by Arel tree.** An Arel tree is a value here, and the SQL compiled from it follows
  from it, the adapter's class and whether statements are prepared. `QueryIntent#compile_arel!`
  (patch) looks it up in `Corundum::Native::Memo`, an ETS table keyed by value, before compiling.
  Only SQL without bound values is kept (`Post.find` has them, and Rails' own statement cache), and
  nothing with identity (a holder, a function) is stored. `Post.order(:id).to_a` 284 -> 246 us,
  `/posts` about 3.5% faster.

- **Queries kept by how they're written.** In `Post.where(id: x).order(:id).to_a` only `x` changes
  from run to run. The compiler (`Corundum.KeptQueries`) passes the values and, in a block, the chain
  to `__kept_query` (`shims/patches/active_record/querying.after.rb`), which keeps the statement in
  the model's own statement cache, as `Post.find` does: later runs bind the values and build no
  relation or Arel tree. It takes the application's chains on a constant that end in `to_a`, of
  `where(column: value)`, `order` by literal symbols and `limit` with a literal number. The chain
  runs as written when the SQL depends on more than the values: a default scope or `scoping`, a value
  that isn't a number, string, symbol or boolean (nil, an array, a range, a record), a key that isn't
  a column, encrypted attributes, or a model with its own `where`, `order`, `limit` or `all`. A gem
  that changes those methods on `ActiveRecord::Relation` isn't seen. Not yet: a relation loaded later
  (`@posts = Post.order(:id)`). `Post.where(id: 3).to_a` 213 → 155 µs, `Post.order(:id).to_a` 220 →
  176 µs, `/posts` 770 → 700 µs, each in a fresh process (load average 4-10).
  `test/rails/ar_kept.rb` compares the queries sent with CRuby's. Without prepared statements
  (`disable_prepared_statements`, which query log tags turn on in a Rails app) the statement is built
  from parts by `StatementCache::PartialQueryCollector`, a holder for the same reason as Arel's
  collectors: Arel's visitors append to it through chained `<<`s (`test/rails/ar_unprepared.rb`).
- **The query cache**, which Rails' executor turns on for every request, answers a query asked again
  with the same values until something is written: a save, `update_all`, SQL given to `execute`, a
  rollback (`test/rails/ar_query_cache.rb`). Rails writes the methods that clear it in a hook,
  `QueryCache.included`, that isn't run here; they are written out in
  `shims/patches/active_record/connection_adapters/abstract/query_cache.after.rb`.
  `Post.where(id: 3).load.to_a` 180 µs, 102 µs from the cache (CRuby with YJIT: 21 and 19 µs; load
  average 8-10).

- **SQL built natively from an Arel tree.** `to_sql_and_binds` (patch) hands the tree to
  `Corundum::Native::Arel` when statements are prepared and the visitor is SQLite's own: it walks
  the tree as a term and writes the SQL, `?` for each bind, and the binds, as Rails' visitor does
  with the adapter's collector. It knows the nodes of common reads (select, joins, where with
  comparisons, `AND`/`OR`, order, group, having, limit, offset, distinct, aggregates) by exact
  class, and answers `:fallback` for any other, and for anything whose SQL depends on Ruby code
  (quoting values, type casts): Rails' visitor then does the work. A bind that is nil or out of its
  type's range (where Rails writes `IS NULL` or `1=0`) sends it there too. The native mirrors
  `arel/visitors/to_sql.rb` and `sqlite.rb`: a change there to one of its nodes must be made in it,
  and a program that redefines a visitor method of SQLite's visitor isn't seen. `test/rails/ar_sql.rb`
  compares the SQL and binds of common queries with CRuby's. `Post.where(id: 3).to_a` 288 → 248 µs,
  `Post.where(title: t).order(:id).to_a` 339 → 280 µs; the bench pages don't change (`/posts` hits
  the SQL kept by tree, `/posts/3` Rails' statement cache).

- **Records built from a template.** A record a query loads differs from the others of its class
  only in `@attributes`: everything `init_with_attributes` sets besides comes from the class.
  `instantiate_instance_of` (patch) builds the first one as Rails does, keeps its state as the
  class's template (`Corundum::Native::Record`, in `persistent_term`), and builds the rest as the
  template with their own attributes: one map write instead of eleven `init_internals` levels and
  two callback runs (4 µs a record). The template's key is what that state depends on (the primary
  key, strict loading); a model with `after_find` or `after_initialize` callbacks, or a block, goes
  Rails' way. A model whose own `init_internals` reads its attributes isn't seen. Loading 10 rows
  53 → 27 µs, one row 13.4 → 8.6 µs.

- **A receiver read through a reader goes back only when it changed.** `klass._find_callbacks.empty?`:
  some class's `empty?` changes its receiver (a `Relation` loads its records), so the call returns
  the chain, and it was written back through `_find_callbacks=` every time, 2.5 µs. The receiver is
  kept and compared first. With the templates: `/posts` 1097 → 1002 µs, `/posts/3` 664 → 618 µs
  (best of three alternating rounds).

- **Attributes read natively.** A generated reader (`def title = _read_attribute_at!(1)`) reads
  its slot through `Corundum.Native.Record.value_at` (patch in
  `active_record/attribute_methods/read.after.rb`). Rails casts the row's value on the first read
  and caches it in the attribute set. Under value semantics, that cache write changes the set,
  which then went back into the record. For integer, string, float and boolean columns (types
  matched by exact class, whose cast from the database the native copies), the value is cast
  each time and nothing changes. Any other type, a set with attributes already built (after a
  write), or a slot the row lacks goes through Rails. A first read 1.7 → 0.8 µs.

- **Methods made at run time resolved once for every process.** A call on an object to a method
  its class's module lacks (Rails' `*_values` accessors, attribute readers) goes through
  `$handle_undefined_function`. What that finds was kept in each process's dictionary, and a
  request's process found its 39 again (0.7 µs each). Each one is now kept in `persistent_term`
  when first found. A key is never rewritten; one made stale by a method defined later goes back
  to the per-process copy. With the native reads: `/posts` 1009 → 970 µs, `/posts/3` 618 → 606 µs
  (best of three alternating rounds).

- **I18n's translations loaded once.** `I18n.backend` lives in a class variable, and
  `init_translations` stored the loaded translations on a copy of it, so every lookup parsed the
  locale YAML files again: 5.9 ms an `I18n.t`. The backend is now a holder, published to every
  process once loaded, and again when translations are stored after that (stored at boot, as
  initializers do; each publish makes the VM scan every process). `I18n.t` 5.9 ms → 8 µs.
  `test/rails/i18n_basics.rb` looks translations up from threads as CRuby does.

- **HTML escaping natively.** `CGI.escapeHTML` (shims/cgi/escape.rb) was a `gsub` with a Hash,
  2.8 µs a call; it is `Corundum.Native.View.escape_html` for a string or a `SafeBuffer`.
  `ERB::Util.xml_name_escape` returns a plain ASCII name (letters, digits, `@ : _ - .`) after a
  native check instead of its Unicode regexp. `:sym == x` compiles to plain equality
  (`Symbol#==` is sealed), not a dispatch. `/posts` 969 → 943 µs (best of three alternating
  rounds).

- **Tag attributes natively.** The escape is one pass over the binary that returns the string
  itself when nothing needs escaping (1.4 → 0.18 µs). `TagBuilder#tag_options`
  (shims/patches/action_view/helpers/tag_helper.after.rb) writes a tag's attributes in one
  native call (`Corundum.Native.View.tag_options`) when the keys are symbols or strings and the
  values are strings, `SafeBuffer`s, symbols, integers, booleans or nil. Each attribute had taken
  a dozen method calls and two escapes. Nested `data:`/`aria:` hashes, class arrays and anything
  else go back to Rails' method. `link_to` 7.9 → 4.3 µs, `content_tag` 10 → 6 µs (CRuby: 1 µs).
  `/posts` 942 → 856 µs (best of three alternating rounds); `/posts/3` has no links and doesn't
  change. `test/rails/tag_helpers.rb` compares the attributes with CRuby's.
  It found three bugs, now fixed:
  - `**options` put symbol keys ahead of string keys.
  - `split` ignored its block.
  - A constant changed in its module body by a method without `!` lost the change
    (`BOOLEAN_ATTRIBUTES.merge(…)` on a Set).

- **`send` to a compiled method.** `obj.public_send(m, …)` looked `send` up as a method of
  the program's, then as `method_missing`, then as a builtin, before looking up `m`, and
  then built the function's name with `String.to_atom` and looked it up again. Now an
  object's `send` goes to the named method, and a compiled method, once found, is kept per
  process (it can't be replaced at run time). 430 → 115 ns (CRuby: 68–113); the bench app's
  partial row 10.3 → 8.4 µs.

- **Whole tags natively.** `TagBuilder#content_tag_string` writes the tag
  (`<a href="…">text</a>`) in one native call for a name and content of the common kinds
  (strings, SafeBuffers, symbols, integers, nil); a textarea or other content goes to Rails.
  The real cost had been `TAG_TYPES`: a 106-pair list, scanned for every attribute (most aren't
  in it); it's a map in persistent_term, loaded once. `Regexp#match?` and `String#match?` with
  a literal are sealed and run without building match data (0.44 → 0.36 µs). `link_to` 4.0 →
  2.6 µs (CRuby: 2.2), `/posts` 794 → 781 µs (best of three alternating rounds).

- **Partial collections set up once.** For every item of `render partial:, collection:`,
  `Template#render` and `Base#_run` checked for `!render_template` listeners, ran `compile!`,
  checked strict locals, passed keyword arguments, and saved and restored three of the view's
  ivars. When the template was compiled with the program and there's no block or spacer,
  `shims/patches/action_view/renderer/collection_renderer.after.rb` does that once and, per
  item, only sets the locals and calls the template's method. An empty partial costs 5.5 → 2.65
  µs a row (CRuby: 1.5), the bench app's row 13.8 → 10.3 µs. `/posts` 858 → 828 µs (best of
  three alternating rounds). `test/rails/views_basic.rb` checks the counter and iteration
  locals, a spacer and an error in an item against CRuby. For a `SameCollectionIterator` (every
  item has the same locals) the local names are read once and the items are rendered by a
  native (`View.run_collection`) that sets the locals and calls the template's compiled
  function directly: an empty partial 2.4 → 1.66 µs a row (CRuby: 1.5).

- **A view's setup.** `I18n.fallbacks[locale]` stores what it computes in the Fallbacks hash,
  a value read from a class variable, so the store was lost and every lookup context computed
  the fallbacks again; they're kept in the shared memo table
  (shims/patches/i18n/locale/fallbacks.after.rb). `Array#-` compared every pair through
  closures (`instance_variables - _protected_ivars` in `view_assigns`); it uses the VM's member
  scan. A template's locals are looked up once, at the top of its method. `view_context` 20.5 →
  14.1 µs (CRuby: 5.3), `/posts/3` 598 → 582 µs.
  `I18n::Locale::Fallbacks` is now native (shims/patches/i18n/locale/fallbacks.rb,
  `Corundum.Native.I18nFallbacks`): an object holds an id, and its mappings, defaults and
  computed chains live in persistent_term, so `I18n.fallbacks.map(…)` is seen through every
  copy and process, as in Ruby, and a chain once computed is kept, as the gem keeps it.

- **A render's formats, kept.** Every render prepends its format to the lookup context's
  formats, which hold every registered MIME type (35), and `formats=` deduplicates and
  validates the list: 55 µs per render (CRuby: 3.4). Three causes: `Array#uniq` built a small
  Elixir map, whose insert compares the new key with each key in it, slow for `{:sym, "html"}`
  tuples (35 symbols: 19 µs; now keyed by `phash2`, 3.3 µs, which also serves `|`, `&` and
  `union`); `Mime::Mimes#valid_symbols?` called `Set#include?` per format (now one native pass);
  and Rails' `formats=` appends to its copy of the list, which made it a persistent vector and
  back. shims/patches/action_view/lookup_context.after.rb and renderer/abstract_renderer.after.rb
  keep a validated list and a union natively (`Memo`, keyed by the lists), as the lists repeat
  from render to render: `prepend_formats` 55 → 3.5 µs, `render plain:` 106 → 54 µs (CRuby: 33),
  `/posts` 791 → 736 µs, `/posts/3` 582 → 554 µs.
- **`respond_to?` from the class table, kept.** `x.respond_to?(:name)` compiles to
  `RT.respond_to`, which keeps, per class and name, in MethodCache (shared by every process,
  dropped when a method is defined at run time), whether the class answers and whether it defines
  `respond_to?` or `respond_to_missing?` itself (those are still called each time). A view asks
  its controller twice as it's made: 1.2 → 0.55 µs a call in Rails (CRuby: 0.1), 0.39 → 0.12 µs
  in a small program, `view_context` 7.1 → 5.8 µs (CRuby: 2.8). Requests: no change measurable.
- **`respond_to?` on core values decided by the compiler.** For a String, Array, Hash, number,
  Symbol, nil, true or false, what `x.respond_to?(:name)` answers follows from the core's method
  tables and the program's own reopenings, so each call site carries those answers
  (`Compiler.core_answers`) and picks by the value's shape. They hold until a method is defined
  in, or a module included into, a core class (or Object, Kernel…) at run time; Rails' boot does
  neither. `Response#body=` asks its String body three times: 0.38 → 0.08 µs a call (CRuby: 0.06).
- **Literal keywords go straight to the method.** A method whose parameters are required ones and
  keywords only (no optional positionals, splats, `**rest`, signature or zsuper) also gets a keyword
  entry, `krb_x(self, a, …, kw values in the parameters' order…, blk)`
  (`Compiler.kw_def`); a call site that names the class's method and passes literal keys
  (`area(scale: 2)`) calls it with each value, or `:__corundum_nokw__` for an optional keyword it
  doesn't pass, whose default the entry evaluates. Otherwise the keywords are a list that
  `RT.bind`, `check_kw` and `kwget` take apart: 136 → 17 ns a call (CRuby: about 1). Unknown or
  missing keywords, and `**opts`, take the list path, which raises as Ruby does.
- **attr_accessor writes at the call site.** `o.y = v`, where the classes whose `y=` is an
  `attr_accessor`'s are known, writes the ivar (`Holder.put`) in a clause per those classes instead
  of `RT.mutating` looking the method up: 177 → 71 ns in a loop that also writes `o` back.
  Together: `/posts` 52,491 → 52,050 reductions, `/posts/3` 37,255 → 36,941.
- **Methods defined at run time, found once per process.** A call the compiler can't bind (an
  ActiveRecord attribute's reader, a `class_eval`'d or `define_method`'d method: `post.votes` in a
  view) asked the method cache each time, under a key holding the class's and the method's names
  as strings, hashed at each lookup. `RT.core_call`/`RT.call` on an object of a compiled class, and
  `respond_to?` on one, now keep the answer in the process dictionary under the class's module
  and the name's atom, with the cache's version: 196 → 93 ns a call (`class_eval`), 166 → 67 ns
  (`define_method`), `respond_to?` 91 → 61 ns (CRuby: about 1 each). `/posts` makes 60 such calls.
- **Fewer names mutate; core values skip the mutating path.** Whether a call may change its
  receiver goes by the method's name, across every class, so one memoizing `each` makes every
  `xs.each` a mutating call. The analysis now knows self's class in an instance method (the class
  and its subclasses), so `tag` in `def to_sym = tag` is that class's reader and not every `tag`;
  and a call on what a computed reader returns (`to_a.any?` in Set) doesn't change self, as
  nothing can be written back through it. 6,821 → 6,376 names of the Rails app mutate (`class`,
  `all?`, `flat_map`, `group_by` no longer do). Most hot names still do: `Relation#each`/`any?`/
  `length` load records, `Parameters#fetch`, `Session#empty?` and 50 classes' `call` change
  state. So a mutating-by-name call on an Array, String or Hash that it doesn't mutate goes to
  the core class's own dispatch, as a plain call does: `xs.any?` 94 → 46-60 ns, `xs.each`
  55 → 31-42, `h.fetch` 107 → 68-85 (plain call: 22, 22, 41; machine at load 8-10). A block
  writes its captured variables back only when one changed.
- **Strict mode: core classes close when the app serves.** From the server's start until it stops,
  defining a method in a core class (or Object, Kernel, Comparable, Enumerable…) or including a
  module into one raises, saying to do it at boot, so what the compiler decided about core
  classes holds for every request. `CORUNDUM_STRICT=0` turns it off.
- **No body, no body parsing.** A GET or HEAD with no body has no request parameters, but Rails
  found that out by having Rack parse the empty form, building parameters from no pairs and
  looking up the action's `param_encoding`. shims/patches/action_dispatch/http/request.after.rb
  gives such a request the empty Hash directly (Rack's own `rack.request.form_*` keys aren't set
  for it): `request_parameters` 12 → 2 µs. With the `respond_to?` change, `/posts` 737 → 709 µs
  and `/posts/3` 545 → 527 µs.
- **A query in one native call.** Rails' SQLite adapter ran a statement in about eight NIF calls,
  each on a dirty scheduler: `total_changes` before and after (two each), `reset!`, a step per
  chunk, and Ruby around each. `perform_query` (patch) hands the prepared statement and its binds
  to `Corundum.Native.SQLite.run`, which resets, binds, steps every row and counts changed rows in
  two calls for a SELECT (which can't change rows here: a connection can't call Ruby functions).
  Batches, and binds it doesn't take (a `SQLite3::Blob`, named binds), run Rails' code.
- **A log file belongs to a process of its own.** A file closes when the process that opened it ends,
  and each request is a process, so `Logger.new(path)` keeps its file in one that lasts
  (`Corundum.Native.LogFile`, `shims/patches/logger/log_device.rb`). Every copy of the logger writes
  through it, so rotation (by size or period) and `reopen` in one request hold for all. A line takes
  13 µs (CRuby 5; load average 6) and is with the system when the call returns
  (`test/rails/logger_devices.rb`).
- **A Rails app boots with the logger Rails makes** (`test/rails/railtie_logger.rb`): `log/<env>.log`,
  tagged and broadcast. The tags are kept for each thread under a number of the logger's own
  (`shims/patches/active_support/tagged_logging.after.rb`). A line takes 14 µs, in a `tagged` block
  18 (CRuby 5 and 6; load average 10).
- **Events nobody would hear aren't built.** Each action, template and query makes a notification,
  which Rails' structured subscribers turn into an event for the event reporter; whether any
  reporter subscriber takes that one (a logger, at its level) was asked once it was built.
  `Fanout#groups_for` now asks first (`shims/patches/active_support/structured_event_subscriber.after.rb`).
  `listening?`, other subscribers and what is logged are as in Rails
  (`test/rails/event_silencing.rb`). `/posts` 603-610 -> 542-552 µs, `/posts/3` 509-514 -> 457-467
  (four alternating rounds, load average 10-24). With a logger at info, the two events of the
  action are still built.
- **Reads go straight to SQLite.** Rails makes a `QueryIntent` for each query, with a log handle, a
  retry budget and checks for async and reconnecting. A SELECT on an open connection now skips it
  (`__direct_select`, `shims/patches/active_record/connection_adapters/`), below the query cache;
  what it doesn't take (no prepared statements, query log tags) goes through Rails' code. Events, their payloads and errors are Rails'
  (`test/rails/ar_direct_reads.rb`). exqlite's calls run on dirty schedulers, which sleep between
  queries: a call takes about 2 µs while they're awake and 5-15 after a pause. The `reset` before each
  run was one such call, and exqlite has reset a finished statement already, so only one left partway
  is reset. The columns' types are kept with the statement. `Post.find` 175 -> 130 µs,
  `Post.order(:id).to_a` 195 -> 142, `/posts/3` 598 -> 544, `/posts` 719 -> 647 (best of four
  alternating rounds, load average 12-20).
- **Prepared statements kept.** `StatementPool` keeps a Hash per `Process.pid`, and its `[]=`
  wrote into the Hash that `cache` returned: a copy here, so no statement was kept and every query
  prepared its own. The patch keeps one Hash (a Corundum program can't fork). With the native
  call, `Post.find(3)` 144 → 115 µs and `select_all` 104 → 78 µs in fresh threads (CRuby: 51 and
  35). The pool hands out its five connections in turn, so each prepares its own statements once.
- **Rails' event subscribers run, as in CRuby.** `ActiveSupport.event_reporter.subscribe(s)` at
  load time changed the reporter that the reader returned, and the change was lost: with no
  reporter subscriber, every structured event subscriber counted as silenced, and SQL, controller
  and view events had no listener. A mutating call through a reader chain that starts at a
  constant now goes back through the class's writer, as one starting at a variable did. Two copies
  then showed: `Fanout::Handle#start` kept a group's start state (its `Event`, its start time) in
  a copy, and an event-object subscriber crashed on a nil event; and the adapter fills in its
  copy of a query's payload (`row_count`, `affected_rows`) after the handle took its own. Both are
  patched (`active_support/notifications/fanout.after.rb`, `finish_intent_log`), and so is a
  third: an `Instrumenter` kept a copy of the notifier it was made with, so an adapter's never saw
  a subscription made after the connection opened; one made for the global notifier now reads it
  when it instruments. `test/rails/ar_events.rb` compares what subscribers see with CRuby. The subscribers
  cost what they cost in CRuby: `start_processing` and `process_action` 11 → 42 µs together
  (CRuby: 40), and requests went from `/posts` 700 and `/posts/3` 520 µs to 800 and 589.
  ActiveRecord's `sql` subscriber now builds its debug event only when a reporter subscriber would
  take it (`emitting?`, as ActionController's subscribers do): 10.5 → 4.8 µs a query.

- **The process dictionary through the VM's own calls.** Elixir's `Process.get/1` calls
  `Process.get/2`, which calls `:erlang.get/1`; `put` and `delete` wrap theirs too. The runtime
  uses `Corundum.PD`, macros that expand to the VM's call with Elixir's answers, and generated code
  has its `Process` calls rewritten the same way (`Compiler.pd_inline`). 10% fewer reductions per
  request, and no measurable change in time: the wrappers were cheap calls.

- **Core methods on objects skip the method cache.** A call whose compiled clauses (one per class
  with a method of that name) don't match, or of a name no compiled method has, found the builtin
  only after a method-cache lookup, for methods defined at run time. Every such definition passes
  `RT.put_dyn`, which keeps the set of their names: a name not in it goes to the builtin directly
  (`RT.static_rest`, `RT.core_call`). `x.nil?` 163 → 100 ns, `Process.clock_gettime` likewise;
  0.5–0.7% fewer reductions per request. Class methods' and `attr_writer`s' names, which the
  clauses don't cover, keep the lookup.

- **`blank?`/`present?` lowered** for core values. A Relation's `blank?` loads its records, so the
  name mutates and every `x.blank?` went through the protocol: 4% fewer reductions and 2–3% less
  time for `/posts`.
- **Instance variable types** ([above](#instance-variable-types)): a call on an ivar that every
  class it can hold reads compiles to a direct call. 2.6% fewer reductions for `/posts`; most of
  Rails' ivars are set from parameters, which aren't typed yet.
- **A controller's logging, cheaper.** An action of a railties app logs through four
  `EventReporter::LogSubscriber`s, each asking its logger's level and the options of its class, and
  formats its "Completed" line with `String#%`. Measured alone against CRuby (ns, CRuby in brackets):
  `format("%.1f")` 5,500 → 830 (335): the format is scanned as bytes, not split by one regex and
  matched by another, and `String#%` is sealed and compiled inline on a String; `Float#to_s`
  824 → 162 (Erlang's shortest form where it is Ruby's); `super(k)` from a Hash subclass's `[]`
  (`OrderedOptions#[]`) 463 → 120 (49), read in place and not through the mutating protocol;
  `method_missing` 460 → 350 (134), the method found is called, not looked up again;
  `Fiber.current` 320 → 47 (one object a process); `Ractors.store_if_absent` 635 → 104 (54), a
  read without the Mutex (patch). `PingController.action(:index)` 340 → 296 µs (CRuby 44), load
  average 4–8; the bench app's `/posts`, which has no log subscribers, is unchanged.

- **`self.class` and class methods that subclasses override, called directly.** A few classes
  define `class` and `nil?` (`ActiveRecord::Promise`, the deprecation proxies), so every
  `x.class` and `x.nil?` had clauses for them and sent any other receiver through the runtime;
  any other object now gets Object's answer at the call site, unless a method of the name was
  defined at run time (`RT.obj_class`). Classes below `BasicObject` only are still left to the
  runtime, which doesn't send these names to their `method_missing` yet. `self.class` 232 → 111 ns
  (CRuby 41). And `default_logger` called from `def self.logger`, which subclasses override,
  went through `RT.call` and the method cache; it now switches on self over the class and its
  subclasses, as `klass.primary_key` does, with `RT.call` left for classes made at run time.
  `sub.info` (a log line from a `LogSubscriber`) 3,943 → 3,670 ns; `PingController.action(:index)`
  303–310 → 296–303 µs, load average 4–6.

Next: types for parameters and method results, so that more ivars type.

## Native shims: gems with C extensions

A Ruby C extension is written against libruby (mutable objects with identity, Ruby's GC, calls
back into the VM), so it can't be loaded on the BEAM. Corundum replaces the gem instead
(`lib/corundum/native.ex`):

- `shims/<gem>.rb` is the gem's public Ruby API written in Corundum. It is compiled into
  Corundum, and `require "<gem>"` picks it ahead of the load path.
- It calls Elixir with `__native__(:Mod, :function, args...)`, which reaches only the modules
  registered in `Corundum.Native` (`Corundum.Native.<Mod>`). Native functions take and return
  Corundum values plus opaque handles, built on OTP first and a NIF only where nothing on the
  BEAM fits.

Pure-Ruby stdlib pieces whose CRuby versions are C or rely on identity are shims as well:
`set` (`Set`, Hash-backed, CRuby 4.0's `inspect`; mentioning `Set` loads it, as in Ruby 3.2+),
`strscan` (`StringScanner`, matching in place on a sub-binary), and `cgi/escape`.

A gem file that leans on aliasing can be patched without editing the gem:
`shims/patches/<gem>/<file>.rb` replaces the file whose path ends in `lib/<gem>/<file>.rb`, and
`<file>.after.rb` is appended to it (as a file of its own, `<path> (corundum patch)`, in errors and
for its RBS comments). Besides the ActiveSupport and tzinfo ones above, three are for Loofah's stack: crass's parser
(`input.collect { ... input.consume ... }` inlined), Loofah's
`const_set` of a mutated Set, and Loofah's per-document node decorators.

### Nokogiri

`require "nokogiri"` gives `Nokogiri::XML`/`HTML`/`HTML4`, `Document`, `DocumentFragment`,
`Node`/`Element`/`Text`/`Comment`/`CDATA`/`DTD`, `NodeSet`, `Attr`, `Namespace` and
`ParseOptions`, with no libxml2:

- XML is parsed with OTP's `xmerl`. Like Nokogiri's default RECOVER mode, a broken document is
  repaired and the error goes to `doc.errors`; `{ |config| config.strict }` raises
  `Nokogiri::XML::SyntaxError`.
- HTML goes through a tolerant parser (`native/html.ex`): void elements, implied end tags for
  `p`/`li`/`td`/`tr`/…, raw `script`/`style`, character references, an `html`/`head`/`body`
  wrapper. It is not the full HTML5 tree-construction algorithm, so badly misnested markup can
  come out shaped differently.
- XPath 1.0 (`native/xpath.ex`) and CSS selectors (`native/css.ex`) run on Corundum's own node
  table: all axes but `namespace`, the core function library, `tag#id.class[attr^=v]`,
  combinators, and `:nth-child`/`:not`/`:first-child`/….
- Namespaces work as in libxml2: `xmlns` declarations put elements in a namespace; XPath names
  are (namespace, local name), with the root's prefixes (`xmlns:` for the default) or a given
  hash as bindings; CSS `dc|creator`; `namespace`, `namespaces`, `namespace_definitions`,
  `remove_namespaces!`.
- Output follows libxml2's formatting: XML indentation, newlines around HTML4 block elements,
  the HTML4 DOCTYPE and `<meta charset>` that libxml2 adds to HTML documents.

**Documents are shared, editable resources.** Ruby code edits nodes in place
(`doc.css("a").each { |a| a["rel"] = "nofollow" }`, and Loofah's scrubbers depend on it), so
a document is the one thing in Corundum with identity: the native side keeps it, a `Node` is a
handle (document + node id), and edits through any handle are seen through all of them. The rest
of the program still has value semantics. The editing API is supported: `[]=`, `remove_attribute`, `name=`,
`content=`, `inner_html=`, `children=`, `add_child`/`<<`, `prepend_child`, `add_next_sibling`/
`after`, `add_previous_sibling`/`before`, `replace`, `swap`, `wrap`, `unlink`/`remove`,
`add_class`/`remove_class`, `create_element`/`create_text_node`/…, `fragment`, `dup`, and the
same on `NodeSet`. Like libxml2, adjacent text nodes merge, and nodes from another document are
imported.

Six scripts (`test/fixtures/nokogiri_*.rb`: parsing, 76 XPath expressions, encodings, editing,
namespaces) give output identical to the real gem (1.19.7, libxml2), recorded in the test suite.
Corundum floats have no NaN/Infinity, so those XPath results come back as `nil`, and nodes have
no `0x…` address in `inspect`.

**Loofah runs unmodified.** `loofah` 2.25.3 with `crass` 1.0.8 (its CSS parser), straight
from the installed gems: every built-in scrubber (`:strip`, `:prune`, `:escape`, `:whitewash`,
`:nofollow`, `:noopener`, `:noreferrer`, `:unprintable`, `:targetblank`,
`:newline_block_elements`), custom `Loofah::Scrubber`s (block or subclass), `style` attribute
sanitizing through crass, `text`/`to_text`, fragments and documents. The output is
byte-identical to CRuby + Nokogiri (`test/fixtures/loofah_sanitize.rb`). Besides the three patches
above, this took `included`/`extend` hooks, additive class reopening, chained `<<`, and a
fix to the loop-accumulator optimization when a user class also defines `<<`. Compiling Loofah,
crass and the shim takes about 6 s. It took 100 s before class modules stopped each carrying a copy of the
program's class table and a stub per method name.

| 500-row HTML table | Nokogiri | corundum |
|---|---|---|
| parse | 2.4 ms | 13.6 ms |
| `css("tr.r1 td.price")` + text | 1.5 ms | 5.0 ms |
| `css("#t a")` + `["href"]` | 1.3 ms | 1.2 ms |
| `xpath("//tr[@class='r2']/td/a")` | 0.3 ms | 4.7 ms |

## Benchmarks vs Ruby 4.0 YJIT

`bench/run.sh` (needs `hyperfine`). Apple M1 Pro, OTP 28 with JIT, Ruby 4.0.10. Every benchmark
is valid Ruby, and its output is checked to be identical to CRuby's before timing.

In-program time in seconds (median of 5; excludes VM boot and compilation):

| benchmark       | ruby --yjit | ruby  | corundum | corundum --interp |
|-----------------|------------:|------:|---------:|------------------:|
| fib(32)         | 0.030       | 0.185 | **0.031** | 21.9 |
| fib(32), typed  | 0.029       | 0.185 | **0.023** | 22.0 |
| integer loop    | 0.428       | 1.084 | **0.275** | – |
| value objects   | **0.188**   | 0.557 | 0.374    | 50.5 |
| collections     | **0.299**   | 0.332 | 0.693    | – |
| strings / tally | 0.215       | **0.190** | 0.418 | 2.3 |
| `<<` in a loop  | **0.001**   | 0.001 | 0.795    | 1.0 |

- **Compiled code is at YJIT's level or faster on calls and integer work.** A typed `fib`
  beats YJIT, and so does the integer loop. Loop benchmarks put the hot loop in a method
  called 100 times: YJIT has no on-stack replacement, so a single top-level loop would never
  be JIT-compiled and the comparison would be unfair to it.
- **Objects are ~2× slower.** Every `Vec.new` allocates a struct plus an ivars map.
- **Collections and strings are 2–2.5× slower.** The core library still goes through the
  interpreter's generic dispatch, which looks up method names as strings.
- **Arrays in loops.** Arrays are immutable linked lists, which is good for pipelines and
  bad for `a[i]` (O(n)) and `a << x` (O(n) copy). The compiler handles the two loop patterns
  ported Ruby code uses:
  - **append-only accumulators:** prepend in the loop, reverse once on exit.
  - **locals indexed inside a loop (`a[i]`, `a[i] = v`, `a.pop`):** kept as an OTP `:array`
    for that scope. This gives O(log n) get/set/push. Any other read converts back to a list,
    so a vec never leaves its variable.

  `bench/weakness_push.rb` (20k appends + 20k `a[i]`) went 0.80 s → 0.004 s (YJIT: 0.001 s).
  The table above predates this. Parameters take part too, through a whole-program fixpoint.
  A parameter indexed or forwarded *in a loop* is converted once on entry. One indexed or
  forwarded elsewhere is "tolerant": it accepts a vec as-is and still works on lists. At
  implicit-self call sites (top-level helpers, `self` methods), where every target is known
  statically, vec locals are passed to accepting parameters without conversion. A loop calling
  `step(a, i)` → `get(a, i) = a[i]` over 20k elements went 3.7 s → 0.9 ms (YJIT: 2.8 ms). Calls
  on other receivers (`obj.m(a)`) still convert, since they may reach builtins.
- **Startup.** `./corundum` takes ~290 ms for an empty program: ~190 ms of BEAM boot, the rest
  mostly loading the Elixir compiler. Ruby takes ~110 ms. Wall-clock results are in
  `bench/results/`. On short programs startup dominates, which matters for scripts and not
  for servers.

## Layout

- `lib/corundum/lexer.ex`: Ruby lexer (heredocs, `%w`, interpolation, regex/division disambiguation)
- `lib/corundum/parser.ex`: recursive descent + Pratt parser; tracks locals like Ruby does; collects `#:` signatures
- `lib/corundum/compiler.ex`: AST → Elixir quoted modules
- `lib/corundum/compiler/types.ex`: signature parsing, guards, local type inference
- `lib/corundum/runtime.ex`: helpers called by compiled code (slow paths, binding, errors)
- `lib/corundum/interpreter.ex`: `ev(node, env) :: {value, env}`; also the slow-path dispatcher
- `lib/corundum/builtins.ex`: core library + the copy-on-write `mutate/5` table
- `lib/corundum/values.ex`: value representation (symbols are `{:sym, s}`, ivars are atoms)
- `lib/corundum/pvec.ex`: persistent vector, the large form of vec-mode arrays
- `lib/corundum/encoding.ex`, `priv/encodings/`: `String#encode` (UTF-8 only inside)
- `lib/corundum/mutation.ex`: mutating-method and inout-parameter inference
- `lib/corundum/native.ex`, `lib/corundum/native/`, `shims/`: native shims (Nokogiri, Set,
  StringScanner, CGI, Time, StringIO, URI, the HTTP server) and `shims/patches/` (gem file patches)
- `lib/corundum/compiler/structs.ex`: `Struct.new` and `Forwardable` expansion
- `lib/corundum/lower.ex`: compile-time lowering of class-level state and ActiveSupport macros
- `lib/corundum/pack.ex`: `Array#pack` / `String#unpack`
- `lib/corundum/native/files.ex`: `File`/`Dir` class methods; `lib/corundum/method_tables.ex`: builtin `respond_to?`
- `lib/corundum/views.ex`, `lib/corundum/native/view.ex`: ERB templates compiled with the program, iodata output
- `lib/corundum/holder.ex`: objects with identity (state in the process dictionary)
- `lib/corundum/cache.ex`, `lib/corundum/fresh.ex`: compiled programs on disk, and the stable names that let unchanged classes be reused
- `lib/corundum/method_cache.ex`: dynamic dispatch's lookups; `lib/corundum/sealed.ex`: core methods that can't be redefined
- `lib/corundum/timing.ex`: `CORUNDUM_TIME`, `CORUNDUM_PROFILE`, `CORUNDUM_PROFILE_CALLS`
- `test/rails/`: Rails scripts and CRuby's output for them (`run.sh`); `bench/rails/`: the HTML app benchmark

## Booting a Rails application

`bench/rails_app/app.rb` is an application as `rails new` would make one, cut to one file: a
`Rails::Application` subclass, the ActiveRecord and ActionController railties, `initialize!`, a
route. It boots through railties' initializers. What railties needs that a script didn't:

- **Railtie configuration through `method_missing`.** `config.x = …` on a `Railtie::Configuration`
  or an `OrderedOptions` goes to `method_missing`, and the change goes back through the reader that
  returned it (`Runtime.write_through`: the `x=` that `method_missing` answers, or a hidden
  `__back_x=` writer that `delegate :config, to: :instance` gets in a `class << self`). A class's
  own `method_missing` (`Rails::Railtie.method_missing` → `instance`) is called for class methods.
- **Railties are compared by class** (`shims/patches/rails/railtie.after.rb`): Rails asks
  `r == self` to find the application among the railties, and the application there is a copy.
  Each railtie is its class's one instance, so the class says which it is.
- **`caller_locations`/`caller`** read the BEAM stack (`Native.Thread`): frames of compiled Ruby,
  with the tagged line of each, else the line the method was defined on, else the top-level
  statement running. `Rails::Engine.inherited` finds the application's root by it.
- **No Zeitwerk** (`shims/patches/rails/autoloaders.rb`): every file is loaded at compile time, so
  the loaders are stubs, and `enable_reloading` raises. The application's `Executor`/`Reloader`
  are named classes, not `Class.new(…)` (`rails/application.after.rb`), and one process holds one
  application. `Rails::Paths` keeps only its root's path in each path, not the root
  (`rails/paths.after.rb`): back references made every copy of the tree hold the whole tree.
- **Tooling stays in CRuby.** A `require` of rake, thor, irb, minitest or the rails commands inside
  a method raises `LoadError` saying so; at the top of a file it is followed as any other.
- **What Rails loads at run time is loaded at compile time.** A `require` at run time of a file the
  program has loaded returns false; of any other, it raises saying to require it at the top of a
  file. Patches load what Rails would find by name or autoload late: the cache stores, the session
  stores (`config.session_store :cookie_store`), `rails/application/bootstrap` and `finisher`
  (autoloaded where `initialize!` first asks for them, they could land after a class that needed
  them as it loaded).
- **Run-time `include`, `extend` and `attr_accessor`** of a class are no-ops when it already has what
  they'd add, declared in its body (a patch, for a library: `ActionController::Base` gets the routes'
  helper modules that way, `Application::Reloader` its `routes_reloader`); otherwise they raise.
- **Load hooks** (`ActiveSupport.on_load(:action_dispatch_request) { include … }`) that declare
  something are reopenings of the class that runs them, placed after its definition (`Lower`).
  Cookies, flash and the permissions policy reach `ActionDispatch::Request` so.
- **Callbacks run inside their target** (`shims/patches/active_support/callbacks.after.rb`):
  master runs each through a lambda given the target, which here would change a copy. Symbol
  callbacks are `send`s on self, blocks `instance_exec`s, callback objects get self. Each chain's
  plan (master's callback sequence, with each callback's scope and how to call it) is built when
  the chain is stored, at boot; a request only walks it, which took the `Executor` from 78 to
  31 µs. An around callback that changes the object and also yields to callbacks that change it
  keeps only its own changes.
- **The executor's hook state is a cell** (`active_support/execution_wrapper.after.rb`): run
  hooks store what `hook.run` returned for the complete hooks in a hash on the wrapper, changed in
  place; on a copy, complete hooks never ran.
- **Identities kept as holders:** railties, `ActiveSupport::Deprecation` (the application's
  `deprecators.behavior = :silence` must reach `ActiveRecord.deprecator`). `initialize!` publishes
  the application, so every request's process reads its state without copying it.

`app.rb` builds the same 18 middlewares as CRuby and serves `/ping` through them
(`zsh test/rails/run.sh` doesn't run it yet: it needs railties' `-I`).

`bench/rails_app/stack.rb` times `/ping` through the stack from each middleware down, each request
in a fresh process; a middleware's own cost is its row minus the next. Load average 2-6, best of 5
rounds of 300-500:

| | Corundum | CRuby 3.4 + YJIT |
|---|---|---|
| whole stack | 512 µs | 165 µs |
| routes and the action | 333 µs | 85 µs |
| `Static` (stat(2)s for `/ping`, `ping.html`, compressed variants) | 79 µs | 59 µs |
| `Executor` (the executor's run and complete hooks) | 31 µs | 8 µs |
| each of the other 15 | 0-13 µs | 0-4 µs |

(CRuby's rows include ~32 µs of thread start; Corundum's process start is ~3 µs.) The action costs
22,700 reductions, the bench app's empty action (no railties) 13,900: the railties' subscribers
(structured events, log subscribers, controller and view runtimes) are the difference. Each
structured event asks `caller_locations(depth, 1)` for its source location; Corundum works out
those few frames only (`Native.Thread.caller_locations` reads 32 BEAM frames first and walks only
as far as it must, parsing function names without regexes, which OTP 28 compiles again at each
use), which took the action from 726 to 301 µs, and one call from 5.8 to 2.1 µs. File tests (`exist?`, `file?`, `directory?`) ask the file driver directly, not Elixir's file
server process.

### Rack's response idioms

Middlewares change the response they pass on through aliases: `_, headers, _ = response =
@app.call(env)`, then `headers[k] = v` and `response` returned (Rack::Runtime, ContentLength). A
destructured array whose variable is then only read, or written at a literal index, is read back
from its parts (`Desugar.alias_destructured`), so a change to `headers` shows in `response`. A
repeated target (`_, _, body`) and a target assigned again (`body = BodyProxy.new(body)`) get slots
of their own. `response << BodyProxy.new(response.pop)` evaluates the argument first, as an argument
that changes its receiver's variable always is. Two names for one array (`returned = response =
x`, then `response.pop`) still aren't one array.

## Not yet

- Chaining calls on what a changing method returned (`builder.add(1).add(2)`, where `add`
  returns `self`) changes the copy the first call returned: `builder` gets only the first
  change, unless it's a holder. Write the calls as separate statements.

- `break` out of a block given to a method whose name may change its receiver ends the call
  with the receiver as it was before the call: changes the method made before the break are
  lost for a plain object (a holder keeps them).
- Changing an attribute's value in place through its reader (`comment.body << "!"`) isn't seen by
  the record, and isn't saved. Assign it: `comment.body += "!"`.
- `ENV` is read as a Hash and changed in place (`ENV["X"] = "y"`, `delete`, `update`); a copy of it
  (`e = ENV; e["X"] = "y"`) is a Hash of its own, which doesn't change the environment.
- Two programs rotating the same log file at the same moment aren't kept apart (CRuby uses `flock`).
- A class that includes a module with a bare `module_function` doesn't get its methods.
- `File.mtime` returns an Integer, not a Time. `FileUtils` has only `mkdir_p`, `rm_rf` and `mv`.
- The VM keeps every atom, 1,048,576 at most. Compiling ActiveRecord, Action Pack and 50 models and
  controllers makes 119,000: it was 970,000 before methods shared the names of their temporaries and
  a tag to throw was made only where something throws it (`Corundum.Fresh`). Running it from the
  cache takes 60,000, of which a model with its controller is about 60. `CORUNDUM_TIME=1` prints the
  count.
- SQLite's error messages don't show the place in the SQL, as CRuby's do.
- A model's first query reads its table's structure from SQLite three times, where CRuby does twice.
- `ActiveSupport::Subscriber.subscribers` stays empty: `subscribers << s` appends to what
  `@@subscribers ||= []` returned. The subscriptions themselves are made.

Persistent vectors for every `Array` (only vec-mode locals have them) and a map-backed `Hash`, static type errors at compile
time (signatures are only checked at runtime), `case/in` pattern matching, modules in the interpreter,
inout inference through `send`/`method`, streaming Rack bodies (`body.call(stream)`),
an app server that keeps app-object state across requests,
ahead-of-time `.beam` output to cut startup (compiling Rack takes ~15 s, ActiveRecord over a minute), NaN floats, more native shims,
and `Nokogiri::HTML5` (gumbo's spec parser).

`author.posts` is an `ActiveRecord::AssociationRelation` where Rails makes a per-model subclass
(`Post::ActiveRecord_AssociationRelation`), as every relation class is (see `DelegateCache`).

## License

MIT (`LICENSE`). Some shims are adapted from Rails and other gems, under their own licenses:
`THIRD_PARTY_LICENSES.md`.
