# RuBEAM: Ruby on BEAM

[![CI](https://github.com/sampokuokkanen/RuBEAM/actions/workflows/ci.yml/badge.svg)](https://github.com/sampokuokkanen/RuBEAM/actions/workflows/ci.yml)

RuBEAM runs Ruby on the BEAM, the virtual machine Erlang and Elixir run on. The goal is to run Rails
master as fast as possible. Compared with CRuby (the standard Ruby), a Rails app on RuBEAM uses less
memory and keeps serving pages while other requests are busy computing.

RuBEAM is tested on a real app, [Campfire](https://github.com/basecamp/once-campfire), 37signals'
open-source chat app: it compiles Campfire and serves pages from it. The parts of Active Job, Active
Storage, Action Text and Action Cable that Campfire needs are being added one by one.

Experimental: started in December 2026, not ready for production.

## How it works

```
your .rb files  ->  RuBEAM's parser  ->  Elixir code  ->  BEAM modules (cached for the next run)
```

RuBEAM is written in Elixir. It parses Ruby itself and doesn't need Ruby to run a program.

The BEAM runs code in processes. These aren't operating-system processes: they are cheap enough to start
one for every request, and each has its own memory. To fit that model, RuBEAM makes one change to Ruby:
two variables never share an object. Assigning one variable to another behaves like a copy:

```ruby
a = [1]
b = a
b << 2
p a   # => [1]   (CRuby: [1, 2])
```

A change goes back to the variable it was made through, so `h[k] = v`, `s.upcase!` and methods that set
`@ivars` work as in CRuby. [What changes in your code](#what-changes-in-your-code) has the exceptions.

Because nothing is shared unless a class asks to be, requests can't interfere with each other, and your
own code can run work in parallel the same way. `pmap` and `spawn` run blocks in separate processes:

```ruby
def slow_square(n)
  sleep 0.2
  n * n
end

(1..20).to_a.pmap { |n| slow_square(n) }   # about 0.2 s in total, where one after another takes 4 s
```

The same rule also lets the compiler produce faster code: [How the compiler works](docs/compiler.md).

### Two oracles

A language that only looks like Ruby decides for itself what's right. RuBEAM is held to two programs that it
didn't write:

- **CRuby says what a program prints.** The expected output of over 400 test programs is recorded from CRuby,
  and RuBEAM has to print the same.
- **Rails says what has to work.** Rails master is the biggest of those programs, used as it is. It also decides
  how far RuBEAM may go from Ruby: a rule that Rails can't live with is a wrong rule. The files in
  Rails and its gems that rely on objects being shared, or on what the BEAM hasn't got, are [patched](#rails).

Where RuBEAM can't do as Ruby does, it should raise an error that says what to do instead. The cases that
don't yet are bugs or [listed](docs/limits.md).

## Quick start

RuBEAM needs Elixir master (built from source; Homebrew's Elixir release can't build it) on Erlang/OTP 29,
and a C compiler for SQLite. Running Rails also needs a Rails checkout and the gems Rails depends on.
[Installing from a fresh clone](docs/install.md) has every step, and serves the benchmark app.

Once it's built, with Elixir master on your `PATH`:

```sh
./rubeam examples/concurrency.rb
```

```
2870
[3, 6, 9]
[3, 6, 9]
caught from another process: bad input
```

`./rubeam --show-elixir bench/fib_typed.rb` prints the Elixir that RuBEAM generates for a Ruby file.

The first run of a Rails app compiles for a few minutes. Later runs start from the cache
(`~/.cache/rubeam`) in seconds.

### Your own app

In a directory with a `Gemfile.lock`, RuBEAM finds gems as Bundler would, so install them with CRuby's
`bundle install` and serve the app:

```sh
cd my_app
~/RuBEAM/rubeam serve config.ru   # wherever you built rubeam
```

RuBEAM is tested against Rails master, so an app on a released Rails may hit more gaps. Expect to hit
what's in [Not yet](docs/limits.md) too. [Rails on RuBEAM](docs/rails.md) explains how an
application boots.

## Command line

| | |
|---|---|
| `rubeam FILE.rb [arguments]` | compile and run a program |
| `rubeam -e CODE` | run code given on the command line |
| `rubeam serve [config.ru] [-p 9292] [-o 0.0.0.0]` | serve a Rack or Rails app |
| `-I DIR` | add a directory to the load path |
| `--show-elixir` | print the generated Elixir, then run |
| `--interp`, `--compile` | only the interpreter, or only the compiler |

A program the compiler can't handle yet runs on the interpreter instead (an app given to `serve` doesn't:
it reports what didn't compile); `RUBEAM_VERBOSE=1` says why.
`RUBEAM_TIME=1` prints the time of each compile phase, and `RUBEAM_NO_CACHE=1` compiles from scratch.
[AGENTS.md](AGENTS.md) lists the rest.

## Speed

A small HTML app (routes, controller, ERB, Active Record on SQLite), on an Apple M1 Max in December
2026. Puma and Falcon run CRuby 4.1 with YJIT in 8 processes:

| requests/s | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| a list of 10 posts, 32 connections | 27,400 | 16,700 | 17,300 |
| one post, 32 connections | 29,700 | 19,200 | 20,300 |
| ten queries a page, 32 connections | 17,600 | 15,300 | 16,000 |
| the list, while 2 other requests compute | 23,100 | 14,000 | 14,500 |
| the list, while 8 other requests compute | 19,700 | 3,700 | 4,100 |
| most memory, serving pages | 337 MB | 722 MB | 782 MB |
| most memory in the whole run, with 256 requests computing at once | 630 MB | 824 MB | 979 MB |

An application with all of Rails' middleware, 183 routes, a session and bigger pages is where RuBEAM is still behind:

| requests/s, 32 connections | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| a list of shops | 12,200 | 13,000 | 13,400 |
| a shop and its products | 5,600 | 6,500 | 6,700 |
| a translated page | 8,700 | 8,200 | 8,700 |
| plain text | 23,200 | 23,100 | 22,700 |
| `head :ok` behind a filter | 23,700 | 27,000 | 26,600 |
| memory after the load | 335 MB | 964 MB | 1,009 MB |

Action Cable with 1,000 clients on one stream. Puma and Falcon again run 8 processes (here on CRuby 4.0), with
Redis between them:

| | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| messages/s delivered, broadcasts in a row | 572,000 | 132,000 | 119,000 |
| one broadcast reaches everyone | 16 ms | 18 ms | 18 ms |
| actions called and answered/s, 50 clients | 55,000 | 31,000 | 31,000 |
| memory with 1,000 clients | 152 MB | 445 MB | 493 MB |

One request alone still takes longer than on YJIT: 1.1-1.2 times as long in the small app (0.17 ms for the list of posts,
against 0.16), and up to twice as long in the bigger one.

In small benchmarks against CRuby 4.1, not counting startup, integer loops take 0.6 times as long as on YJIT, collections as long,
strings 1.3 times, calls 1.4 and objects 1.6. [Performance](docs/performance.md) has the benchmarks and
what makes it fast.

## Rails

RuBEAM uses Rails master at a pinned commit. Where Rails or a gem relies on something RuBEAM does
differently, the file is patched in `shims/patches/`, each patch with a comment saying why. Over 100 scripts in
`test/rails/` are checked against the output CRuby gives for them.

| Part | Works | Not yet |
|---|---|---|
| Active Record | SQLite: queries, associations, preloading, transactions, callbacks, query cache | other databases |
| Action Pack | routes (compiled to pattern matching), controllers, sessions, cookies, flash | sending a body piece by piece (`ActionController::Live` sends it at the end) |
| Action View | ERB compiled with the program: layouts, partials, helpers | |
| Active Job | the async (default), inline and test adapters, callbacks, `discard_on`, `rescue_from`; Solid Queue, in the server's process; enqueueing for Sidekiq | running Sidekiq's jobs; Solid Queue's recurring tasks and batches are untested |
| Active Storage | disk service, attachments | variants, previews |
| Action Text | fragments | the rich text model is untested |
| Action Cable | WebSockets, one BEAM process per connection; no Redis needed, on one server | |
| Railties | `initialize!`, the middleware stack, the logger | |

Gems with C extensions can't run as they are, so RuBEAM has replacements for them (Nokogiri, sqlite3,
bcrypt, ruby-vips and others): [Rack, gems and native shims](docs/gems.md).

## What changes in your code

These can't work when nothing is shared. Each raises an error that says what to do instead:

- `$globals` (apart from a few read-only ones), `eval` and `Proc#binding`
- a lambda that reassigns a variable from outside it
- changing a value that no variable holds: `[1].push(2).push(3)`
- redefining basic core methods such as `Integer#+`

A few differences don't raise yet, and are worth knowing before you port code:

- A block changes its own copy of each element: after `points.each { |p| p.x += 1 }`, `points` is as it was.
  Use `points.map! { |p| p.x += 1; p }`. Active Record's models are shared, so a change to one is kept.
- Chained calls to a method that changes its object and returns `self`, such as
  `builder.add(1).add(2)`, leave `builder` with only the first change. Write them as separate statements.
- Changing a record's attribute in place, `comment.body << "!"`, isn't seen by the record or saved.
  Assign it: `comment.body += "!"`.

Objects that have to be shared, such as a database connection, opt in with `include RuBEAM::Holder`.
An object kept in a constant, whose class creates a `Mutex` or `Monitor` in `initialize`, is also
shared by every thread and request: the lock is how Ruby code says an object is meant to be shared.

[What Ruby means here](docs/semantics.md) has every rule, plus strings and regexps. [Not yet](docs/limits.md)
lists every case that still differs from CRuby without raising.

## FAQ

**Is it ready for production?**
No. The built-in server has no TLS, so it needs a proxy in front. Gems that change other libraries'
classes while the program runs don't work without a patch. [Not yet](docs/limits.md) lists the rest.

**Do I need Ruby installed?**
Not to run a program. A Rails app does need its gems on disk, and those are installed with Bundler,
which needs Ruby. The tests also use Ruby, to compare RuBEAM's output with CRuby's.

**Will my gems work?**
Pure-Ruby gems usually load unmodified: Rack, Loofah, `mail`, `text` and `diff-lcs` are tested. Gems with
C extensions need a replacement written for RuBEAM, and the ones that exist are listed in
[Rack, gems and native shims](docs/gems.md).

**Why the BEAM?**
Each request runs in its own process, with its own heap that is collected on its own. The VM switches
between processes, so a request that computes for a long time doesn't hold up the rest. That is the "while 8
other requests compute" row above. Like Falcon, it can keep many requests waiting on I/O at once.

## What's next

The rest of what Campfire needs from Active Job, Active Storage, Action Text and Action Cable. From
[Not yet](docs/limits.md): `def` inside a block, Enumerators with `next`, and Fibers.

## Contributing

[AGENTS.md](AGENTS.md) is the developer guide, for people and coding agents alike: how to build, test,
debug and measure.

The most useful bug report is a short Ruby script whose output on RuBEAM differs from CRuby's. Include
the script and both outputs. As a test, it goes in `test/fixtures/<name>.rb`, with CRuby's output in
`<name>.out`.

## Credits

RuBEAM's rules for strings and for core methods that can't be redefined follow
[ZRuby](https://github.com/tenderlove/zruby). Its parser produces the same tree as
[Prism](https://github.com/ruby/prism), Ruby's own parser, and is tested against it. The HTTP server is
[Bandit](https://github.com/mtrudel/bandit), and SQLite runs through
[exqlite](https://github.com/elixir-sqlite/exqlite).

## More

- [Installing from a fresh clone](docs/install.md)
- [Setting up and testing](docs/setup.md)
- [What Ruby means here](docs/semantics.md): the rules, mutation, strings, regexps
- [How the compiler works](docs/compiler.md): types, modules, the cache, where things are
- [Rails on RuBEAM](docs/rails.md)
- [Rack, gems and native shims](docs/gems.md)
- [Performance](docs/performance.md)
- [Not yet](docs/limits.md): what's missing or differs from CRuby

## License

MIT (`LICENSE`). Some shims are adapted from Rails and other gems, under their own licenses:
[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
