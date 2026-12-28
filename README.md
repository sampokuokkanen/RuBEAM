# Ruby on BEAM

[![CI](https://github.com/sampokuokkanen/RuBEAM/actions/workflows/ci.yml/badge.svg)](https://github.com/sampokuokkanen/RuBEAM/actions/workflows/ci.yml)

RuBEAM (Ruby on BEAM): Ruby syntax, value semantics, compiled to the BEAM.

```ruby
a = [1]
b = a
b << 2
p a   # => [1]
```

RuBEAM is written in Elixir. It parses Ruby itself, turns it into Elixir code and compiles that to
BEAM modules. No Ruby is needed to run it. The goal is to run Rails master, unmodified, as fast as
possible.

## Try it

You need Elixir master on OTP 29 and a C compiler (for SQLite). [Setup](docs/setup.md) has the exact
versions, and what Rails needs.

```sh
mix deps.get && mix escript.build
./rubeam examples/value_semantics.rb
./rubeam -e 'puts "hello"'
./rubeam serve config.ru                    # a Rack app, on port 9292
./rubeam --show-elixir bench/fib_typed.rb   # the generated Elixir
```

The first run of a Rails program compiles for a minute or two. Later runs come from a cache and load
in about a second.

## What's different from Ruby

**Two variables never share an object.** Everything is a value, as in Swift. Most Ruby code doesn't
notice, because a change goes back to the variable it was made through:

| Ruby | RuBEAM |
|---|---|
| `b = a; b << 3` | `b` changes, `a` doesn't |
| `h[:k] = v`, `s.upcase!`, `p.x = 1` | copies, then rebinds the variable |
| a method sets `@x` | the caller's variable gets the changed object |
| a method changes its argument (`list << x`) | the caller's variable gets the changed value |
| a block changes the caller's locals | works, while the call it was given to is running |
| a lambda reassigns an outer local | raises: lambdas close over values |
| `[1].push(2).push(3)` | raises: there's no variable to rebind |
| `$globals`, `eval`, `Proc#binding` | not supported, apart from a few read-only globals |
| redefining `Integer#+` and other basic core methods | raises |

Objects that must be shared, such as a database connection, a request or a record, opt in with
`include RuBEAM::Holder`.

What can't work under these rules should raise and say what to do instead. The cases known to differ
silently are listed in [Not yet](docs/limits.md). [What Ruby means here](docs/semantics.md) has every
rule, and strings and regexps.

## Rails

Rails master is used as it is, and never edited. Files that lean on shared objects are patched in
`shims/patches/`, each patch saying why. 86 scripts in `test/rails/` have their output compared with
CRuby's.

| | |
|---|---|
| **Active Record** | SQLite: queries, associations, preloading, transactions, callbacks, query cache |
| **Action Pack** | routes compiled to pattern matching, controllers, sessions, cookies, flash |
| **Action View** | ERB compiled with the program: layouts, partials, helpers |
| **Active Job** | inline and test adapters |
| **Active Storage** | disk service, attachments; no variants or previews yet |
| **Action Text** | fragments; the rich text model is untested |
| **Action Cable** | over WebSockets, a BEAM process for each; no Redis needed, on one server |
| **Railties** | `initialize!`, the middleware stack, the logger |

[Rails on RuBEAM](docs/rails.md) says how each part works. Rack, Loofah and other pure-Ruby gems run
unmodified. Gems with C extensions, such as Nokogiri, are [replaced by shims](docs/gems.md).

## Speed

A small HTML app (routes, controller, ERB, Active Record on SQLite), on an Apple M1 Max in December
2026. Puma and Falcon run CRuby 4.0 with YJIT in 8 processes:

| requests/s | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| a list of 10 posts, 32 connections | 14,000 | 15,300 | 15,800 |
| one post, 32 connections | 15,800 | 17,900 | 18,400 |
| the list, while 2 other requests compute | 12,700 | 12,800 | 13,400 |
| the list, while 8 other requests compute | 8,400 | 3,600 | 3,800 |
| memory after the load | 256 MB | 841 MB | 1,021 MB |

Action Cable with 1,000 clients on one stream. Puma and Falcon again run 8 processes, with Redis between them:

| | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| messages/s delivered, broadcasts in a row | 523,000 | 130,000 | 118,000 |
| one broadcast reaches everyone | 18 ms | 26 ms | 24 ms |
| actions called and answered/s, 50 clients | 56,000 | 31,000 | 30,000 |
| memory with 1,000 clients | 150 MB | 431 MB | 484 MB |

One request alone takes 2.0-2.7 times as long as on YJIT: 0.39 ms for the list, against 0.18.

In small benchmarks, not counting startup, integer loops take 0.6 times as long as on YJIT, calls, objects and
collections 1.1-1.2 times, and strings 1.3. [Performance](docs/performance.md) has the benchmarks and
what each optimization gained.

## More

- [Setting up and testing](docs/setup.md)
- [What Ruby means here](docs/semantics.md): the rules, mutation, strings, regexps
- [How the compiler works](docs/compiler.md): types, modules, the cache, where things are
- [Rails on RuBEAM](docs/rails.md)
- [Rack, gems and native shims](docs/gems.md)
- [Performance](docs/performance.md)
- [Not yet](docs/limits.md): what's missing or differs from CRuby
- [AGENTS.md](AGENTS.md): working on RuBEAM: commands, debugging, measuring

## License

MIT (`LICENSE`). Some shims are adapted from Rails and other gems, under their own licenses:
`THIRD_PARTY_LICENSES.md`.
