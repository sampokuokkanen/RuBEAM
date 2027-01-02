# How the compiler works

From Ruby source to BEAM modules, and what is kept between runs.

- [The compiler](#the-compiler)
- [Instance variable types](#instance-variable-types)
- [Modules and `require`](#modules-and-require)
- [The parser](#the-parser)
- [The compile cache](#the-compile-cache)
- [Where things are](#where-things-are)

## The compiler

Value semantics keeps compilation simple. A block can't reassign a local variable behind the program's back, there's no
`binding`, and classes are closed. So every variable can be a plain BEAM variable, and the methods a call can reach are
known at compile time.

- **Locals are SSA.** `if`/`case`/`begin` return a tuple of the locals they rebind. A `while` loop becomes a
  tail-recursive closure carrying those locals. `break`/`next` are throws with static tags, emitted only when used. A
  guard clause like `return x if c` becomes an `if/else`, not a throw, also inside a `while` loop that is a statement of
  the method body: the loop closure returns `{:__rb_ret, value}` and the rest of the method runs in the other branch.
- **Closed world.** Each class becomes a module. Inherited methods become delegating functions and `super` is a static
  call. Call sites switch on the receiver's class and call the owning module directly, and so do class methods called on
  a class held in a variable (`klass = self.class; klass.primary_key`). A plain `attr_reader` is inlined as a map match.
  Every method without `*rest`/keywords gets a positional entry point per accepted arity (`prb_dot(self, other, blk)`;
  optional parameters get one clause per arity that fills the defaults), so calls build no argument list. One with
  `*rest` or keywords matches each count of arguments it takes as a pattern (`RT.bind_posts` sorts them out if it has
  parameters after a splat or an optional one). One with keywords and only required parameters has an entry for them
  too, which a call that gives none goes to. An `initialize` that only assigns ivars builds the object in one step.
- **`x.send(:name, …)`** with the name written out is the call `x.name(…)` that may reach a private method
  (`RuBEAM.Sent`), unless a class of the program has a `send` of its own (a def, an alias, a macro given the
  name). Left as they are: names of Kernel's and Module's own methods, of methods that Object has from the program,
  writers and operators, a name that's in the arguments or the block again, and `public_send`.
- **Static facts.** Constants bound once to a literal (`VALID = %w(+ -).freeze`, `IntClass = 1.class`) are inlined.
  `x.is_a?(K)` and `when K` against a known class compile to a type test or a match on the class and its subclasses
  (includes are tracked, so mixins count).
- **Arrays.** Locals indexed in loops are kept as vecs: a tuple up to 32 elements, then a 32-way persistent vector
  (`lib/rubeam/pvec.ex`, 2-3 `elem` calls per read). Vec-ness flows through calls to functions, module functions and
  methods with optional parameters.
- **Types.** A per-scope fixpoint infers `:int`/`:float`/`:str`/`:bool` for locals. Known integer arithmetic compiles to
  raw `:erlang.+`. Unknown operands get an inline `is_integer` fast path, with generic dispatch as the fallback.
- **Signatures.** rbs-inline comments are checked at runtime, and their types feed inference:

  ```ruby
  #: (Integer) -> Integer
  def fib(n) = n < 2 ? n : fib(n - 1) + fib(n - 2)
  ```

  This compiles to `def prb_fib(rb_self, r_n, rb_blk) when is_integer(r_n)`, a `TypeError` clause for anything else, and
  a check on the return value. Ruby sees an ordinary comment, so the file still runs under `ruby`.
- **The top level.** What a program's files do as they load compiles to functions of `Main`, split by source file into
  up to 64 modules, so that a change makes one of them anew.
- **Blocks with another self.** A block whose bare calls don't resolve where it's written (`routes.draw do … end`) is compiled
  twice: as a plain function, and as one that takes `self`, for `instance_exec`. A block nested in the second is compiled once,
  its plain form calling the other: otherwise the code doubled with each level (six levels: 7.2 MB, now 0.8). What such a block
  changes of the locals around it is handed back when it ends.
- **Fallback.** Constructs the compiler doesn't handle yet raise `Compiler.Unsupported`, and the CLI runs the program on
  the interpreter instead (`RUBEAM_VERBOSE=1` says why). Every test snippet runs on both backends and the output must
  match.

## Instance variable types

The analysis of which methods change their receiver goes [by name](semantics.md#mutation-swift-style-value-semantics).
If any class's `include?` changes its receiver, `@set.include?(x)` returns `{value, receiver, inout args}`, `@set` is
stored back, and so is `self`, which a block has to box. Types are how a call avoids that.

`Compiler.IvarTypes` works out what each ivar can hold, per class: the classes of every value assigned to it in that
class, its ancestors and its descendants (literals, `X.new`, `dup`, results of core methods like `Hash#merge`, other
ivars), plus `nil`. When each of those classes resolves the method to one that changes nothing, the call compiles as a
read: a direct call per class (`C_Set.prb_include?`, or the core builtin for a Hash, Array or String) and nothing stored
back.

An ivar written in a way the pass can't follow is untyped and keeps the protocol: `attr_writer`,
`obj.instance_variable_set`, `instance_eval`, its name in a string passed to `class_eval`, or an assigned value of
unknown class (a parameter, most method results). An `instance_variable_set` with a computed name isn't seen. If it puts
in something whose method does change it, the call raises
(`RuntimeError: @set.include? changed @set … compiled as a read`) rather than lose the change. `RUBEAM_DEBUG_IVAR=@a,@b`
prints what each write of those ivars was typed as.

Most ivars Rails reads are set from parameters, so on a request the effect is within noise in time.

Which names count as mutating:

- A name a core class changes its receiver with, like `push` or `delete`, keeps doing so when the program defines it
  too: the program's methods add to what the core's does. So does a setter, `x=`, when the only one the program defines
  changes nothing but its argument.
- A method of an object with identity (`include RuBEAM::Holder`: records, controllers, views) that writes its ivars
  doesn't count: they're kept outside the value, so the caller's handle is as good as before. Inside such a method self
  is still one that changes, so that each write is carried out (`effects.writers` in `RuBEAM.Mutation`). A holder that
  is also a Hash, Array or String subclass does count, as its core value is in the object itself.

**RBS comments** (`Compiler.Rbs`), read as [ZRuby](https://github.com/tenderlove/zruby) reads them, add types the
assignments can't give:

- `#: (Array[String], TypeTable) -> void` above a def types its parameters (those it never assigns), and an ivar
  assigned from one.
- `@x = v #: T` and `attr_reader :x #: T` declare an ivar's type in its class, whatever else is assigned to it.
- A call on a typed value gets an `attr_reader`'s ivar type or the def's declared return type.

A class named in a type includes its subclasses, but a core class is itself alone: `Hash[String, Integer]` means a Hash,
not every Hash subclass some gem defines. Rails master has these comments on ActiveModel's attribute sets, and patches
add some (`Response#__headers=`). A program's own signatures are checked when a method is entered (`TypeError`); a
library's aren't. A wrong one in Rails shows up only if a call compiled as a read changes its receiver, which raises
(`… correct the comment`) instead of losing the change.

**self and constants** are typed too. In a method of a core value class (`class String; def blank?`), self is that class
or a subclass of it, so a bare `empty?` there is a read when no such class of the program changes anything in it. A name
the program never defines must be the core class's own; a Kernel function like `format` stays untyped. A constant has
the type of what's assigned to it (`BLANK_RE = /…/` is a Regexp), looked up from the class's namespace outward.

## Modules and `require`

- `require "a/b"` and `require_relative "x"` are resolved **at compile time**, like loading an Elixir module. The file
  is parsed once and its definitions spliced in. `-I dir` adds to the search path. A missing file is a compile-time
  error.
- Requires inside class bodies, methods and `begin/rescue` load up front. `require "x" if RUBY_VERSION < "3.5"` and
  `require_relative "m" unless defined?(Rack::Multipart)` are decided at compile time. Requires under a runtime
  condition stay unloaded.
- `module` is a static namespace. `extend self` / `module_function` / `def self.x` / `class << Mod` give module
  functions. Under `extend self` the methods a module includes are its functions too, `super` reaches them, and a class
  can still include the module (`test/fixtures/extend_self_includes.rb`). Constants resolve lexically, then through the
  class's ancestors, as in Ruby.
- `include M` copies M's instance methods into the class at compile time (the class's own methods win). Copied methods
  resolve constants where they were written. Modules nobody includes keep only their module functions.
- `extend M` in a class body, and the `def self.included(base) = base.extend(ClassMethods)` hook, make M's methods class
  methods (`super` in them reaches the superclass's class method).
- `obj.extend(M)` on one object gives it another class: a hidden subclass of its own that includes M, made while
  compiling (`Compiler.Extends`, `test/fixtures/object_extend.rb`). `super`, `is_a?`, `M.extended` and `clone` work as
  in Ruby; `class`, `inspect` and `subclasses` don't show it. It is made for the class the object is seen to be made of
  (`x = C.new; x.extend(M)`), or, where that isn't known, for each class with the methods M calls on self or through
  `super`. Any other object raises when it's extended, saying what to do, and so does one whose state is shared
  (`RuBEAM::Holder`). `singleton_class` and `def obj.x` on an object aren't supported.
- `alias`/`alias_method`, `undef`, `private :name`, `module X; end unless defined?(X)`, and `unless 0.respond_to?(...)`
  backport guards are resolved statically. `alias $LONG $x` at the top level (all that `require "English"` is) renames
  the variable in the whole program.
- `Struct.new(:a, :b, keyword_init:)`, `Forwardable` (`def_delegators`), `class X < Hash`/`Array`/`String`,
  `instance_eval`/`instance_exec` DSL blocks and static `defined?` are expanded at compile time.
- `require "resolv"` is a shim over the system's resolver, through OTP: `getaddress`, `getaddresses`, the address
  patterns and the errors. `Resolv::DNS` isn't there.
- Modules are compiler-only: the interpreter rejects them.

**Gems.** A require that isn't on the load path is looked up as under Bundler when there's a `Gemfile.lock`
(`BUNDLE_GEMFILE`'s, or the nearest one from the current directory up): in the gems it names, at those versions, `git:`
and `path:` ones too (`RuBEAM.Gemfile`). A gem it doesn't name isn't there, and the error says so. Install them with
CRuby's `bundle install`. A file that two gems have is the one of the gem that depends on the other, as in Bundler's
load path; of `actioncable-next` and Rails' Action Cable, Rails'. `require "bundler/setup"` does nothing, and `Bundler.require(*Rails.groups)` becomes the requires of the
Gemfile's gems for `RAILS_ENV` as it was when compiling. The Gemfile is read, not run: `gem`, `group`, `source`,
`git_source`, `ruby`, `override` (the lock says what it did), with literal arguments; anything else raises. Without a lock the file is looked up as RubyGems
does: the newest installed gem (`GEM_PATH`, else `ruby -e 'puts Gem.path'`) whose `lib/` has it.

**Load order.** An autoloaded file goes where Ruby's lazy load would have run it: after the files it uses as it loads,
and the ones those need. `ActiveSupport.on_load` blocks and `register_detail` blocks run later, so what they name
doesn't count, but `run_load_hooks(:name)` uses what the `on_load(:name)` blocks before it name
(`test/rails/boot_order.rb`). What a script names of a library goes before its first statement that names the library,
as a method called there may use it already.

**Code for one engine.** `if RUBY_ENGINE == "rubeam"` (or `!=`, `unless`, `elsif`, a modifier) is decided by the parser,
which leaves the branch that counts in its place. So a class, a `require` or a test can be there for RuBEAM alone, or
for CRuby alone, and the other branch need not compile. A branch that sets a local variable stays an `if`, as the
variable is nil after it.

## The parser

The parser emits Prism-shaped nodes. `test/parser_oracle_test.exs` diffs its tree against Prism's; it skips itself when
`ruby` isn't installed. The parser accepts Ruby that RuBEAM rejects (globals, for one), so that the error can explain
what to write instead.

## The compile cache

Compiled programs are cached in `~/.cache/rubeam` (`RUBEAM_CACHE_DIR`), by entry file, load path and RuBEAM build. The
first run of a Rails script compiles for about a minute, later runs load in about a second. A changed source file is
noticed, and so are:

- a file added to `app/` or `config/initializers`;
- a file edited while the program was compiled: the next run compiles again, as the entry has the hash of each source as it
  was read (`RuBEAM.Cache.read_source`);
- a gem installed since: with a Gemfile.lock, one of the lock's that was missing; without one, any gem, if the program
  looked for a file in the gems.

`rubeam serve` doesn't serve from the run that compiles. With no program in the cache, the same command first runs in a
process of its own with `RUBEAM_PREPARE=1`, which compiles, boots the app (compiling what the boot evals), writes the
cache and exits; the server then loads the cache, its process id unchanged. Compiling leaves every module loaded, the
compiler's context, and allocator carriers half full of freed literals, which the VM can't give back: the bench app's
server held 715 MB so, and holds 221 MB this way. `RUBEAM_PREPARE=1 rubeam serve app.ru` alone fills the cache, for an
image built ahead of time.

**After an edit**, only the classes whose generated code changed are compiled again. The whole program is parsed,
analysed and its code generated as before, then a class whose code hashes to what it was at the last compile takes its
modules from the old cache entry, so no dependencies are tracked. This needs generated names (temporaries, throw tags,
hidden methods) to be the same at each compile: `RuBEAM.Fresh` makes them from the source line or the class they're in,
never from a VM-wide counter. An edit that makes a method name mutating changes the code of every class calling that
name. `RUBEAM_TIME=1` says how many modules were as they were.

**A new build of RuBEAM** does the same with the cache entry of the build before it. The hash covers what else a
compiled class depends on: RuBEAM's structs, the compiler's options, Elixir and OTP. The methods the boot compiles
(`class_eval` of text) are reused the same way.

**`RUBEAM_QUICK_COMPILE=1`** leaves out the passes of the Erlang compiler that only make code faster, for tests, which
ask what a program does. It's an entry of its own in the cache. `test/rails/run.sh` sets it, but for CI's `shipped` jobs.
`test/rails/ar_basics.rb` (1,424 modules) from scratch, load average 3-6 on an M1 Pro: 54.5-54.6 s as programs ship,
35.4-36.0 s so.

Quick compiles also share a library's classes between programs: what `ActiveRecord` compiles to for one script is taken
by the next that loads it, from one file a class in the cache's `units/`, named by the hash of the class's code. For that
the code must be the same in every program that loads the library:

- Code of a library doesn't list the program's own classes among those a call may reach; calls
  on them go the way of any class that isn't listed (`Ctx.own`). Those calls are slower, so programs as they ship do list them.
- The main module is named `RuBEAM.Prog.Quick` in all of them, and a source file is known by a hash of its path, not by
  its place in the list of files.

A script like `ar_chains` takes 1,420 of its 1,427 classes from the scripts before it: 29.5 s instead of 43.1. All 100
Rails scripts, four at a time from an empty cache on an M1 Pro, take 19 minutes instead of 31. The gigabyte most recently
used is kept (all the scripts' are 322 MB). A running program doesn't need the files: its entry has copies.

**What keeps a compile quick:**

- What a call can reach depends on the program's classes and the method's name. It's worked out once a name, in a table
  the processes compiling the classes share (`once_a_program`).
- Elixir asks the class it's compiling for its macros at each call of the class's own functions, for which the VM would
  search the code path. `RuBEAM.Compiler.NoMacros` answers.
- **Strings of its own.** The lexer's strings are slices of the source file. The garbage collector goes through each
  such reference, at every collection and in every process that has a copy, so `Parser.own_strings` copies them, when a
  file is parsed and again before a class is compiled. `ActiveRecord::Base`, which the rest of a Rails compile waits
  for, took 21 s without, and 8 with.
- The mutation analysis scans the program's methods on every core (`Mutation.scanners`).

`RUBEAM_SHIMS=shims` reads the shims and patches from that directory, not from the build, so an edit to one needs no
`mix escript.build`.

**Modules load when they're first called.** An entry is an index and a directory of its modules, a compressed `.beam`
file each. The directory is on the VM's code path, so a run loads a module the first time something calls it: a boot of
the bench app and two of its pages call 268 of 2,030 modules. `RUBEAM_EAGER_LOAD=1` loads them all before the program
starts, as Rails' `config.eager_load` does (`RUBEAM_PROFILE` does too: it counts calls of loaded modules). The bench
app's server from the cache, three alternating rounds, load average 7-8 (32 clients for 5 s):

| | loaded when called | `RUBEAM_EAGER_LOAD=1` |
|---|---:|---:|
| boot, s | 2.1-2.2 | 2.6 |
| memory when ready, MB | 248-258 | 496-515 |
| the first `/posts`, ms | 682-687 | 224-227 |
| the first `/posts/3` after it, ms | 31-33 | 8-10 |
| `/posts`, requests/s | 8,122-8,373 | 7,679-8,369 |
| memory after that, MB | 291-304 | 501-536 |

- The VM says a module that isn't loaded has no such function, so the runtime asks through `Runtime.exported?`, which
  loads it first. Use that, not `function_exported?`, for a class's module.
- A running program needs its directory. A new compile makes a new one, and one isn't deleted while a process that runs
  from it is alive: each leaves its number in `running/`. Deleting `~/.cache/rubeam` by hand under a running server
  breaks it.
- File names on a Mac don't tell case apart (`JSON`, `Json`): the second one's module gets a file of another name, and
  is loaded at the start.

**Slim classes.** Four fifths of a Rails app's compiled methods never run, and a loaded one takes memory for its code, its
literals and its place in the VM's tables. So each class is compiled twice (`RuBEAM.Cold`): whole, and slim, with only the
methods that programs are known to use. The slim one is loaded. The first call to a method it leaves out loads the whole
class in its place, for good, so a wrong guess costs one load and no call is slower after it. The miss is also written to
the cache, so that the next start loads that class whole, and the next compile keeps the method.

- The list (`lib/rubeam/cold/used.txt`) has the methods of Rails, the gems and the shims that ran in the Rails scripts and the
  bench app. `zsh bench/used.sh` records it again; run it after moving to another Rails commit. Nothing breaks when it's old:
  a class that isn't in it stays whole, and a new method of one that is loads the class when it's called.
- A class of the program's own is never slim, nor is a method that the program adds to one of Rails. A model leaves out
  what it inherits when the class it's inherited from does.
- `$handle_undefined_function` is what the VM calls for a function that a module hasn't got, so a call to a method that is
  there costs nothing extra. Ask `Runtime.exported?` whether a class has a method: it knows those left out.
- `RUBEAM_USED=<file>` takes another list (an empty file: no slim classes). Quick compiles and programs that aren't cached
  have none.

It saves 20-30 MB, idle and under load ([measured](performance.md#slim-classes)). Compiling twice takes time: from an empty
cache the bench app's server was up after 87 s instead of 70, and 93 instead of 75 in a second pair. A class that hasn't
changed since the last compile costs nothing, as before.

With a list made without it, the bench app met four methods that weren't there, in four small classes.

**What a boot compiles** is kept in the entry as well: methods from source text (`class_eval`), and the module a route
set compiles to. It's added when the program ends, or when its server starts listening, and what the server's first
requests compile once nothing new has been for two seconds (Rails defines a model's attribute methods when it's first
used). The compile context, every class's syntax tree, isn't read until code that isn't in the entry has to be compiled,
such as a template rendered from a directory given at run time.

## Where things are

- `lib/rubeam/lexer.ex`: Ruby lexer (heredocs, `%w`, interpolation, regex/division disambiguation)
- `lib/rubeam/parser.ex`: recursive descent + Pratt parser; tracks locals like Ruby does; collects `#:` signatures
- `lib/rubeam/loader.ex`, `lib/rubeam/gemfile.ex`: `require`, autoloads, load order, Gemfile.lock
- `lib/rubeam/desugar.ex`, `lib/rubeam/lower.ex`: rewrites before compiling; class-level state and ActiveSupport macros
- `lib/rubeam/mutation.ex`: mutating-method and inout-parameter inference
- `lib/rubeam/compiler.ex`: AST → Elixir quoted modules
- `lib/rubeam/compiler/`: signatures and types (`types.ex`, `rbs.ex`, `ivar_types.ex`), modules (`namespaces.ex`,
  `extends.ex`), `Struct.new` and `Forwardable` (`structs.ex`), constructors, shared objects
- `lib/rubeam/runtime.ex`: helpers called by compiled code (slow paths, binding, errors)
- `lib/rubeam/method_cache.ex`: dynamic dispatch's lookups; `lib/rubeam/sealed.ex`: core methods that can't be redefined
- `lib/rubeam/interpreter.ex`: `ev(node, env) :: {value, env}`; also the slow-path dispatcher
- `lib/rubeam/builtins.ex`: core library + the copy-on-write `mutate/5` table; `lib/rubeam/method_tables.ex`: builtin
  `respond_to?`
- `lib/rubeam/values.ex`: value representation (symbols are `{:sym, s}`, ivars are atoms); `lib/rubeam/pvec.ex`:
  persistent vector
- `lib/rubeam/str.ex`, `lib/rubeam/encoding.ex`, `priv/encodings/`: strings by codepoint, `String#encode` (UTF-8 only
  inside)
- `lib/rubeam/pack.ex`: `Array#pack` / `String#unpack`
- `lib/rubeam/holder.ex`: objects with identity (state in the process dictionary)
- `lib/rubeam/native.ex`, `lib/rubeam/native/`, `shims/`: native shims (Nokogiri, Set, StringScanner, CGI, Time,
  StringIO, URI, the HTTP server) and `shims/patches/` (gem file patches)
- `lib/rubeam/views.ex`, `lib/rubeam/native/view.ex`: ERB templates compiled with the program, iodata output
- `lib/rubeam/cache.ex`, `lib/rubeam/fresh.ex`: compiled programs on disk, and the stable names that let unchanged
  classes be reused
- `lib/rubeam/timing.ex`: `RUBEAM_TIME`, `RUBEAM_PROFILE`, `RUBEAM_PROFILE_CALLS`
- `test/rails/`: Rails scripts and CRuby's output for them (`run.sh`); `bench/rails/`: the HTML app benchmark
