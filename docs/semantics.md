# What Ruby means here

The specification: what Ruby code means on RuBEAM, where that differs from CRuby or needs saying. The
README has the short version, and [Not yet](limits.md) lists what doesn't work.

Two oracles stand behind it. CRuby decides what a program prints, wherever the rules below don't say otherwise.
Rails decides which rules can stay: each has to hold up with Rails master run as it is, but for the patches in
`shims/patches/`.

- [The rules](#the-rules)
- [Mutation: Swift-style value semantics](#mutation-swift-style-value-semantics)
- [Hashes: pairs, and a map once large](#hashes-pairs-and-a-map-once-large)
- [Core methods and their arguments](#core-methods-and-their-arguments)
- [Strings are UTF-8](#strings-are-utf-8)
- [Regexps](#regexps)
- [Objects shared by threads](#objects-shared-by-threads)

## The rules

| Ruby                                   | RuBEAM                                                       |
|----------------------------------------|----------------------------------------------------------------|
| `b << 3` mutates the object `a` and `b` share | rebinds `b` to a new array; `a` is untouched (value semantics) |
| `h[:k] = v`, `s.upcase!`, `p.x = 1`    | copy-on-write + rebind the variable                            |
| `[1].push(2).push(3)`                  | `ImmutableError`: no variable to rebind                        |
| `a << x << y`                          | same as Ruby: `<<` returns its receiver, so it's `a << x; a << y` |
| `(h[k] \|\|= []) << x`, `Thread.current[:k] << x` | same as Ruby: the element is read again through `h` (a variable or `Thread.current`, with a plain key) and goes back into it |
| `x.freeze`                             | x: a value is nobody else's to change. A change to what the source shows is frozen raises FrozenError, at no cost at run time: `"a".freeze << "b"`, a constant, or a local variable assigned once, with a literal frozen there, by `# frozen_string_literal: true`, or by `x.freeze` before the call (also by `a.send(:push, 1)`, not by `a.send(m)`). A frozen instance variable, parameter or object can still be changed |
| blocks close over variables            | a block passed to a call (`map`, `each_pair_of(s) { h[k] = v }`, `super { }`) may rebind the caller's locals and, in a mutating method, `self`: the writes come back when the call returns. Escaping lambdas/procs close over **values**; reassigning an outer local raises, and so does a block that changes one after its call has returned (a callback kept in an ivar) |
| `return` in a lambda                   | ends the lambda, as in Ruby (in a block or a proc: the method) |
| `1 / 0.0`, `Float::NAN`                | Infinity and NaN, as in Ruby, though the BEAM's floats have neither. Except between values known to be floats while compiling (typed parameters, `x = 1.5`), which are divided natively: ZeroDivisionError |
| `n.times { e = x }`, `xs.each { d[j] = e }` | same as Ruby: blocks of `times`/`upto`/`downto`/`each`/`each_with_index`/`each_char`/`reverse_each`/`each_pair`…/`loop` can't escape, so they run as loop bodies and may rebind locals |
| `@x = ...` in any method               | allowed: the method is *mutating* (like Swift's `mutating func`) and the caller rebinds the receiver: `cb.discard_a(e)` rebinds `cb` |
| a method mutates an argument (`list << x`, `cb.match(e)`) | the parameter is **inout**: its final value comes back and the caller's variable is rebound |
| `d = c; d.incr` changes `c` too        | `c` is untouched: no two variables share an object (the one place Ruby code behaves differently) |
| `h[k] << x`, `@grid[i][j] = v`         | same as Ruby: `t = h[k]; t << x; h[k] = t`, rebinding each container in turn |
| objects have identity                  | equality is structural; equal values are the same value (a bare `Object.new` sentinel is the exception: each is distinct). A class's own `==`, `eql?` and `hash` are asked too, in arrays, hashes and sets as in Ruby (`[a] == [b]`, `include?`, `uniq`, `h[b]`), once the contents turn out to differ (`RuBEAM.Equal`); so an `==` that says no to an object with the same contents isn't heard there, just as Ruby doesn't ask it of the same object. `compare_by_identity` compares contents only |
| reopen a class                         | adds to it (methods, `include`s); a redefinition replaces the earlier method, in load order, and `alias_method` copies the one current at that point (ActiveSupport's `alias_method :x_without_y, :x` chains). All resolved at compile time |
| redefine a basic operation of a core class (`Integer#+`, `String#==`, `Array#each`, `Hash#fetch`, `is_a?`), `equal?` in any class, or `==`, `!=`, `superclass` on a class (`def self.==`) | a `RuntimeError`, as in ZRuby: compiled code does these inline (list: `lib/rubeam/sealed.ex`). Any other core method can be redefined, and any class of the program's own can define them on its instances |
| `private`, `protected`, `public_send`  | same as Ruby: a call with a receiver of a private method raises `NoMethodError` (or goes to `method_missing`), `self.x` is allowed, and `send` reaches everything. Only calls of names that are private somewhere are checked, by the receiver's class |
| redefine in `Object`, `Kernel` or `BasicObject` a method every object has (`nil?`, `inspect`, `dup`), or `<`, `<=`, `>`, `>=` in `Comparable` | a `RuntimeError`, as in ZRuby: core values would have it at some calls and not at others. Adding methods there is fine |
| `$globals`                             | don't exist, except read-only `$stdout`/`$stderr`/`$stdin` (and `STDOUT`/`STDERR`/`STDIN`), `$0`/`$PROGRAM_NAME`, and `$LOAD_PATH`/`$:` (the `-I` directories; changing it changes nothing loaded, as every require was resolved at compile time) |
| `LIST << x`, `RENDERERS.target = @all` on a constant | in its module body, part of the constant's value; elsewhere the changed value is written back, and every process sees it (each write makes the VM scan every process: not per request). One that's a frozen literal is inlined where it's read, and a change to it raises |
| `@@class_vars`, `@x` in a module body  | class-level state of the class or module they're written in (`@@x`: of the superclass or included module whose body sets it, or, when none does and the class's own doesn't either, whose method does), shared by every process like class ivars (see [ActiveSupport](rails.md#activesupport-and-compile-time-lowering)) |
| `status, headers, body = response = app.call(env)` | `response` reads as `[status, headers, body]` afterwards, so `headers[k] = v` shows in it (the one aliasing idiom rewritten) |
| `Proc#binding`, `eval`                 | raise a `NoMethodError` that says what to use instead (they would need a reified environment). `instance_variable_set` works, and so does `instance_eval(source)` in an instance, without the locals |
| Thread + Mutex                         | `spawn { }` → Future, `pmap`, all on BEAM processes. `Queue` and `SizedQueue` are shared, and `pop` waits. `Mutex`/`Monitor` lock what a class or module keeps, which is shared; elsewhere there's nothing to lock (but see [Objects shared by threads](#objects-shared-by-threads)), so `synchronize` just runs its block. `Concurrent::ThreadPoolExecutor` (and the fixed and cached pools) runs its tasks in processes of their own, on copies, like `Thread.new` |
| `attr_reader` + `initialize`           | `attr_reader` alone gives a Data-style constructor             |

Locals can still be rebound in their own scope, so `while` loops with `i += 1` work.

## Mutation: Swift-style value semantics

Objects are values, but Ruby code that mutates them keeps working. A whole-program pass
(`lib/rubeam/mutation.ex`, shared by both backends) works out, per method name:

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
(`ImmutableError`, also for `@h[k] = v` or `@a << x` there; a holder keeps the change). Iterator blocks
(`each`, `times`, `loop`…) run as loop bodies, so they can.

In `User.first.post.touch`, where `touch` changes the post, the post goes back through `User.first`.
What the chain starts with is evaluated once and kept for that (`Compiler.hold_receiver`). It's read
again only when the call's own block or arguments change the variable it starts from.

An element read by index, `first` or `last` is part of such a chain: `@parts[i].body << s` and `rows.last.cells << c`
change the element in its array or hash (`test/fixtures/element_readers_write_back.rb`). The key must be a variable, a
literal or a plain call on one. What `first` gives of a class or a relation (`User.first.post.touch`) is a row, which
nothing keeps, so the change stays in the row.

A result of `keys`, `values`, `entries`, `lines` and the like is new, so `h.keys.sort!` changes nothing else. But
`cart.entries << x` goes back into the cart where its class has a plain reader of that name: an attribute, `@x` or `@x ||= …`
(`Mutation.fresh_value?`, `test/fixtures/reader_names.rb`). A method of such a name that does anything else makes its
answer, as far as RuBEAM knows, and a change to that is lost (`docs/limits.md`).

Arguments run before the call takes its receiver, when they change it: in `via(name)`, with `def name = @name ||= …`,
`via` sees the `@name` just set, and `s + s.slice!(0)` adds to what's left of `s` (`test/fixtures/arg_order.rb`).
Likewise for an argument that a later one changes: `list(io, io.next)` gives `list` the `io` that `next` left, as in
Ruby (`test/fixtures/argument_changes_earlier.rb`). In an array or a hash, `[a, a.pop]`, it's `a` as it was.
A receiver that an argument changes in place is read after it too: `@list << @list.pop`,
`@h[:k].push(@h[:k].shift)`, `@list += [@list.pop]` (`argument_changes_receiver.rb`). One that is only assigned
anew, `@n + (@n += 1)`, is the old value, as in Ruby.

A block may change the variable its call is made on (`@h.fetch(k) { @h[k] = v }`): what the block wrote stays,
unless the call itself changed the receiver, whose value then wins.

`dup` and `clone` of an object run its class's `initialize_dup` or `initialize_clone`, then
`initialize_copy`, on the copy, as in Ruby.

`Hash.new(0)` / `Hash.new { |h, k| h[k] = [] }` work. A read of a missing key returns the default
**without storing it**, because reads never mutate. `h[k] << x` does store. The same goes for a `default`
method of a Hash subclass, which `[]`, `values_at`, `dig` and `to_proc` ask for a missing key: what it
writes to the hash is lost, so a class that remembers its answers defines `[]`.

## Hashes: pairs, and a map once large

A Hash is a list of `{key, value}` pairs in insertion order (`{:hash, pairs}`): small hashes are
most of them, and a scan of a few pairs is as fast as a map lookup. A hash of more than 24
keys is `{:mhash, map, keys}`: an Erlang map, with its keys newest first for Ruby's
insertion order (`Values.mh`), whether writes took it there or a method made it (`to_h`, `group_by`,
`select`, `Hash[]`, a literal, `**options`), and one that loses keys is pairs again: two with the same pairs in the same order
are the same term, which is how a Hash is found as a key. Reads and writes by key (`[]`, `[]=`, `fetch`, `key?`, `delete`, `values_at`,
`size`) and `merge`, compiled inline or in `Builtins`, use the map; every other method takes the hash as pairs
(`Values.hn`), and what it gives is a large hash again (`Builtins.made`). Keys compare as
`eql?`, so `1` and `1.0` are two keys, and `0.0` and `-0.0` one.

An instance of a Hash subclass (`HashWithIndifferentAccess`) holds its Hash in either form, by its size alone
(`Values.sized`: also when it has lost keys), so that two with the same pairs are the same term. A hash with a
default (`Hash.new(0)`) is `{:dhash, pairs or a large hash, default}` (`Values.held`). Native functions take a large hash where
they take hashes at all: converting every argument to pairs at the boundary cost 55 µs a page.

## Core methods and their arguments

Core methods given arguments they don't take raise CRuby's errors, after its conversions (`to_str`,
`to_int`, …). `tool/core_args.rb` asks CRuby what each method takes and writes
`lib/rubeam/core_args.txt`, which is read only once a call has failed. A call that Ruby takes
and RuBEAM doesn't yet says "RuBEAM doesn't have String#tr_s …".

## Strings are UTF-8

RuBEAM follows [ZRuby](https://github.com/tenderlove/zruby)'s rule: a string is UTF-8 or binary,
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

A character is a codepoint, as in Ruby: `"e\u0301".length` is 2, and `chars`, `reverse`, `[]`,
`ljust`, `count` and the rest split `e` from its accent, where Elixir's `String` functions keep
them together as one grapheme (`each_grapheme_cluster` gives those). `strip` and its kin remove
ASCII whitespace and NUL only, not U+3000 or a no-break space. A string that isn't UTF-8 counts
bytes for `length` and indexing; `chars` and `reverse` keep its valid characters whole, as
CRuby does. `test/fixtures/string_codepoints.rb` is checked against CRuby.

## Regexps

Ruby regexps compile to Elixir `Regex` (PCRE2), cached per literal:
- Ruby `^`/`$` are line anchors (PCRE `multiline`), Ruby `/m` is PCRE `dotall`, `\h` is a hex digit
- named groups turn plain groups non-capturing, as in Ruby
- `=~` `!~` `match` `match?` `===` (`case/when`), `sub`/`gsub` (string with `\1` `\k<n>`, hash,
  or block), bangs, `scan`, `split`, `index`, `slice`/`[]`, `Regexp.new/escape/union`, MatchData
- `\w`, `\d`, `\s` are ASCII as in Ruby, while `\b` and POSIX classes (`[[:alpha:]]`) are
  Unicode-aware; `\uXXXX`/`\u{…}` escapes work
- a string that isn't valid UTF-8 is matched byte by byte, as `/\x89PNG/n` means. A pattern that
  is UTF-8 by itself (`/x/u`, `/é/`, `/\u00e9/`) raises there in CRuby. Here it does too, except where
  a simple pattern is matched without PCRE (`/é/`, `/[é]+/`): that looks for the bytes of `é`
- `$~`, `$1…`, `` $` ``, `$'` are frame-local as in Ruby: a compiled method that can match saves and
  restores its caller's last match, and one that asks for the match has none until it matches. A method
  that never asks for the match (ZRuby's idea) and only tests literals makes no match data
  (`Compiler.quiet_match`). `=~`, `===` and `match` of String and Regexp can't be redefined, as `match?`
  can't
- `xs.map(&:name)`, and the like for the methods that just call their block, compiles as
  `xs.map { |x| x.name }` (`Compiler.sym_block`)

**Simple regexps skip PCRE.** On OTP 29 `:re.run` costs ≈250 ns a call before it looks at the
subject (≈500 with Unicode options); CRuby's whole `match?` takes ≈60. A regexp without groups,
alternation or `\b` (literals, `.`, `\s\d\w\h` and their negations, bracket classes with ranges and
`[:space:]`, `^ $ \A \z \Z`, greedy and lazy quantifiers, flags `i` and `m`) is compiled once into a
list of items (`lib/rubeam/regexp_simple.ex`) and matched by a backtracking loop over the binary.
A match it can't decide as PCRE would (a non-ASCII subject under `/i`, which PCRE folds by Unicode's
tables, or invalid UTF-8 where it must decode) goes to PCRE. `/[;,"\s]/` on `"text/html"` takes 106 ns a
`match?` this way, and 274 with PCRE. `test/regexp_simple_test.exs` matches random patterns against PCRE
at every offset. Not yet: groups and alternation, which most `gsub`/`scan` rule tables have.

## Objects shared by threads

```ruby
class PageCache
  def self.instance = INSTANCE

  def initialize
    @mutex = Mutex.new
    @pages = {}
  end

  def write(key, page) = @mutex.synchronize { @pages[key] ||= page }

  INSTANCE = new
end
```

An object a constant holds, or a class in a variable of its own (`def self.cache = @cache ||= PageCache.new`), of a class
whose `initialize` makes a `Mutex` or a `Monitor`, is one object for the whole program, as in Ruby: every thread and every
request reads and changes the same one, and the class's locks do lock. So is every other object of that class and of those
under it, wherever it's made; nothing frees them, so make few. No other object is: the lock is how a Ruby class says that
threads share it (`Compiler.SharedObjects`).

`@cache ||= PageCache.new` in a class method may make two when two threads come first at once, as in Ruby, but all of them
get the first.

What a class or a module keeps itself (`@tables`, `@@tables`) is every thread's as well, so a lock it keeps is a real one
too: `LOCK = Mutex.new`, `@lock = Mutex.new` or `self.lock = Mutex.new` in the class's body or in a method of the class,
`@@lock = Mutex.new` anywhere, also as `@lock || Mutex.new`, `Mutex.new.freeze` or in an Array or a Hash written there. The
compiler has to see it made there. These still lock nothing: `base.instance_variable_set(:@lock, Mutex.new)`, a class of your
own that inherits from `Mutex`, and locks made one for each key or slot (`@locks[k] ||= Mutex.new`,
`Hash.new { |h, k| h[k] = Mutex.new }`, `Array.new(8) { Mutex.new }`). A `ConditionVariable`, and a monitor's `new_cond`, let
go of a real lock until they're signalled. Waiting with a lock that locks nothing raises, as no other thread could signal it,
unless there's a timeout, which it waits for.

Its instance variables are rows of an ETS table (`RuBEAM.Holder`). Each is a value: reading one copies it to the
process that asks, except strings longer than 64 bytes, which are shared, so a cache of pages is cheap to read and one
of many small entries costs by its size. Without the lock, two threads that both do `@count += 1` can lose one, also as
in Ruby.

A page cache with 100 pages takes 28 µs to read one and 0.2 ms to add one; with 1,000 entries, 0.4 and 3 ms (load
average 6). For many entries, `include RuBEAM::Shared` in the class (its objects are shared wherever they're kept) and
use a `RuBEAM::SharedHash`, which has a row for each key: `ActiveSupport::Cache::MemoryStore` does (a patch), and reads
in 16 µs and writes in 24 whatever its size.
