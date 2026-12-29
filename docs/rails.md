# Rails on RuBEAM

How each part of Rails runs, and what is patched. What it costs is in [performance.md](performance.md).

- [Booting a Rails application](#booting-a-rails-application)
- [ActiveSupport and compile-time lowering](#activesupport-and-compile-time-lowering)
- [ActiveRecord on SQLite](#activerecord-on-sqlite)
- [Routes, compiled as Phoenix compiles them](#routes-compiled-as-phoenix-compiles-them)
- [Views: ERB compiled with the program](#views-erb-compiled-with-the-program)
- [Active Job, Active Storage, Action Text, Action Cable](#active-job-active-storage-action-text-action-cable)

## Booting a Rails application

`bench/rails_app/app.rb` is an application as `rails new` would make one, cut to one file: a
`Rails::Application` subclass, the ActiveRecord and ActionController railties, `initialize!`, a
route. It boots through railties' initializers. What railties needs that a script didn't:

- **Railtie configuration through `method_missing`.** `config.x = …` on a `Railtie::Configuration`
  or an `OrderedOptions` goes to `method_missing`, and the change goes back through the reader that
  returned it (`Runtime.write_through`: the `x=` that `method_missing` answers, or a hidden
  `__back_x=` writer that `delegate :config, to: :instance` gets in a `class << self`). A class's
  own `method_missing` (`Rails::Railtie.method_missing` → `instance`) is called for class methods.
- **Locales** (`shims/patches/active_support/i18n_railtie.after.rb`): the application's
  `config/locales` files are added to the load path before Rails goes through `config.i18n` (it adds
  them inside that loop, to an array the loop reads later). With `config.i18n.fallbacks` on, the
  backend becomes an `I18n::Backend::SimpleWithFallbacks`, as a class can't include a module at boot.
  With a backend of your own, include `I18n::Backend::Fallbacks` in its class.
  A locale set in an action or a mailer (`I18n.with_locale(:fi) { … }`, in a callback or a template too) is the one its templates,
  layout and partials are looked up in: `index.fi.html.erb`. In place of Rails' proxy around `I18n.config`, the running action's
  lookup context is told of each change (`shims/patches/action_view/lookup_context.after.rb`, `test/rails/action_locale.rb`).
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
  a method raises `LoadError` saying so; at the top of a file it is followed as any other, unless
  that file's own `require` is rescued: then the rescue is taken. What a railtie's `generators do`,
  `rake_tasks do`, `console do` and `runner do` blocks require isn't loaded.
- **An engine's `app/`** (`class Engine < Rails::Engine` in a gem's `lib`): each file under `app/*` and
  `app/*/concerns` declares the constant its path names, as an `autoload` does, and is compiled when
  something names it. One that can't load (its gem isn't installed) is left out, and naming its
  constant raises its LoadError.
- **The application's `app/`, and `lib/` with `config.autoload_lib`,** are all compiled, as production
  loads them, inside `Rails.application.initialize!`: after the initializers, before the
  `to_prepare` and `after_initialize` blocks. A file another one needs as it loads goes
  before that one. A folder without a file of its own is a module, and `inflect.acronym "HTTP"` in
  `config/initializers/inflections.rb` counts.
- **`config/`: `environments/<env>.rb`, `initializers/**/*.rb` and `routes.rb`**, the application's and its
  engines', are compiled in too. Each is a block kept under its path (`Native.Startup`), which runs when
  Rails loads that path, so in Rails' order. The environment is the one at compile time (`RAILS_ENV`,
  `RACK_ENV`, or development) and is in the cache's key. Classes, modules, methods, `X.prepend M` and
  required files can't be in a block, so they're defined before the application boots. A loop that
  requires a folder's files (`Dir["#{Rails.root}/lib/ext/*"].each { |f| require … }`) is followed when
  its paths can be worked out at compile time. What `ActiveSupport.on_load(:x) { … }` and
  `Rails.autoloaders.main.on_load("X") { |c| … }` declare reopens the class (`railtie_startup`).
  Not yet: route files drawn by name (`draw(:admin)`).
- **The application's route helpers** (`posts_path`) are in every controller and view, through
  `Rails.application.routes` (`shims/rubeam/app_routes.rb`). Rails' own controllers its routes name
  (`rails/health`, `rails/pwa`, `rails/welcome`) are loaded; development's `/rails/info` pages aren't.
- **`Bundler.require` skips web servers** (puma, falcon, unicorn, thruster): RuBEAM's is Bandit.
- **Routes load at boot in development too** (`rails/engine/lazy_route_set.rb`): they're compiled in, so
  there's nothing to put off to the first request.
- **What Rails loads at run time is loaded at compile time.** A `require` at run time of a file the
  program has loaded returns false; of any other, it raises saying to require it at the top of a
  file. Patches load what Rails would find by name or autoload late: the cache stores, the session
  stores (`config.session_store :cookie_store`), `rails/application/bootstrap` and `finisher`
  (autoloaded where `initialize!` first asks for them, they could land after a class that needed
  them as it loaded).
- **Run-time `include`, `extend` and `attr_accessor`** of a class are no-ops when it already has what
  they'd add, declared in its body (a patch, for a library: `ActionController::Base` gets the routes'
  helper modules that way, `Application::Reloader` its `routes_reloader`); otherwise they raise.
- **An engine's helpers** (`helper Turbo::Engine.helpers`): the modules of its `app/helpers` are named when
  compiling, and every view has them. `module ::X … end` in an initializer is defined before it runs
  (`test/rails/railtie_engine_helpers.rb`).
- **An engine's controllers** are loaded when a route names them (`"active_storage/blobs/redirect#show"`, also in
  `scope module: …`). Development's `/rails/info` pages aren't.
- **Load hooks** (`ActiveSupport.on_load(:action_dispatch_request) { include … }`) that declare
  something are reopenings of the class that runs them, placed after its definition (`Lower`).
  Cookies, flash and the permissions policy reach `ActionDispatch::Request` so. A hook in an `initializer` or
  `config.after_initialize` counts, as do `X.send :include, Y` when X runs the hook, `if defined?(X)` around it, and
  `X.send(:public, :y)` in the application's own initializers (`test/rails/railtie_paths.rb`, `railtie_startup.rb`).
- **Mixins given as the app starts** are compiled in: `X.include M` in a hook X runs (or a hook within it), and
  `X.singleton_class.prepend(M)` in `config.to_prepare`. Active Job's `enqueue_after_transaction_commit` is given so.
- **A setting given a short name** (`options = app.config.action_text; options.editor = :x`) in an initializer, a hook or
  `configure` is changed itself: the compiler reads the name as the setting (`Lower.config_names`), also in an
  initializer that stands under an `if`. Elsewhere it's a copy, as any value is.
- **`isolate_namespace`** gives an engine's module its `table_name_prefix` and the rest, and `main_app` or a mounted
  engine's name answers in controllers and views (`railtie_responses.rb`).
- **Classes only a string names** are loaded: `class_name: "ActiveStorage::VariantRecord"`, and the Action Cable
  adapter `config/cable.yml` has for the environment the program is compiled in.
- **Objects Rails shares are holders**: an application's `paths`, the collector `respond_to` and `mail` give their
  block, a mailer, as controllers and views are (`views_mime_types.rb`, `mailer_basics.rb`).
- **Action Mailer** builds, renders and delivers mail. A delivery method of your own (`add_delivery_method :x`) needs
  `class_attribute :x_settings` in `ActionMailer::Base`.
  With its railtie, mailers and their views have the application's `_url` helpers and not the `_path` ones
  (`shims/rubeam/mailer_routes.rb`), and `.text.erb` templates aren't escaped (`railtie_mailer.rb`).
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

| | RuBEAM | CRuby 3.4 + YJIT |
|---|---|---|
| whole stack | 512 µs | 165 µs |
| routes and the action | 333 µs | 85 µs |
| `Static` (stat(2)s for `/ping`, `ping.html`, compressed variants) | 79 µs | 59 µs |
| `Executor` (the executor's run and complete hooks) | 31 µs | 8 µs |
| each of the other 15 | 0-13 µs | 0-4 µs |

(CRuby's rows include ~32 µs of thread start; RuBEAM's process start is ~3 µs.) The action costs
22,700 reductions, the bench app's empty action (no railties) 13,900: the railties' subscribers
(structured events, log subscribers, controller and view runtimes) are the difference. Each
structured event asks `caller_locations(depth, 1)` for its source location; RuBEAM works out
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

## ActiveSupport and compile-time lowering

ActiveSupport's core extensions run unmodified (`test/fixtures/active_support_core.rb`: `blank?`/
`presence`, `index_by`/`index_with`/`many?`/`pluck`/`pick`/`sole`/`in_order_of`/`compact_blank`/
`maximum`, `Range#to_fs`, `suppress`, `Digest::UUID.uuid_v5` — same output as CRuby). Rails boots by
running metaprogramming, so the approach is the one Sam Ruby's [Roundhouse](https://intertwingly.net/blog/2026/04/18/Introducing-Roundhouse.html)
takes ([lowering](https://github.com/roundhouse-rb/roundhouse/blob/main/docs/pipeline/lower.md)): *no
metaprogramming over runtime data*. When a macro's arguments are literals, what it would generate at
boot is known, so `RuBEAM.Lower` generates it at compile time as plain definitions:

| at boot in Ruby | at compile time in RuBEAM |
|---|---|
| `mattr_accessor :level, default: 3` (and `cattr_*`, `mattr_reader`/`writer`, block defaults, `instance_reader: false`…) | `def self.level` / `def level` (and writers) over `@@level` |
| `thread_mattr_accessor :current` | the same over the process dictionary: a Ruby thread's state is a process's here |
| `@@x`, `@@x ||= v`, `@x = …` in a module body | class-level state of the lexical owner (persistent_term: cheap reads) |
| `delegate :a, :b=, to: :target, prefix:, allow_nil:` / `Delegation.generate(self, […], to: :@value)` / `delegate_missing_to` | `def a(...) = target.a(...)` etc. (generated as source, parsed) |
| `%w(year month).each { \|m\| define_method("#{m}!") { … } }`, `… { class_eval <<-RUBY … RUBY }` | unrolled; the folded heredoc is parsed as Ruby |
| `alias_method :at_without_coercion, :at` then `alias_method :at, :at_with_coercion` | resolved in load order: aliases copy the definition current at that point, a later `def` replaces an earlier one |
| `x.blank?`, `x.present?` (ActiveSupport's, on every core class) | answered inline for nil, true/false, numbers, String, Array, Hash and Symbol (`RT.blank?`); only an object calls its method. Done only while each core class's `blank?`/`present?` is still the one from `core_ext/object/blank.rb` |
| `Range.prepend(M)`, `prepend M` | M's methods win; the class's own move aside for M's `super`. In a module too |
| `include Other` in a module | Other's methods copied in (own ones win), transitively |
| `undef_method :x`, `silence_redefinition_of_method` | `undef x`; a no-op |
| `ruby2_keywords def x(*args) = y(*args)` | `def x(*args, **kw) = y(*args, **kw)` (`RuBEAM.Ruby2Keywords`) |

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
`socket` ([below](#sockets-and-redis)), `thread`/`monitor`, `singleton`, `delegate`, `weakref`, `ostruct`, `coax` (its configuration: Action Cable needs no other server here), `resque/pool` (it forks: starting a pool raises), `concurrent-ruby`'s `Map`/atomics.
`erb` (a template becomes Ruby, compiled as a method when it's first run and kept in the cache for the next
boot: `config/database.yml` and other settings with `<%= … %>`, `test/fixtures/erb_templates.rb`).
`Array#pack`/`String#unpack` cover integer (`C S L Q n N v V`, `<`/`>`), `U`, `a A Z`, `H h`, `m`, `x`.

`class_attribute` is lowered (each class keeps its value in a class-level box, and the reader walks
up to the defining class; `test/rails/class_attr.rb`). `ActiveSupport::Concern`'s
`included do` and `class_methods`, `TimeWithZone`, `SafeBuffer` and BigDecimal work too.

## ActiveRecord on SQLite

ActiveRecord (Rails master) creates tables, saves, queries, updates and destroys on SQLite through
exqlite (`test/rails/ar_basics.rb`). Its connection pool sits on Ecto's `DBConnection`, which owns
the connections and replaces one whose process died; callers wait in order of arrival, up to
`checkout_timeout`. Unless the app says how many, there are 16 a core, opened as they're needed;
the connection given back last is the next one out, so as many are open as requests ran at once. Writers to one file
take turns (see `performance.md`). `Thread` is a BEAM process (`test/rails/ar_pool.rb` runs several against one
pool). Not supported: async queries, `pin_connection!`.

**`enum`** works as in Rails (`ar_enum.rb`): predicates, `failed!`, scopes, prefixes, validation and
conflicts. Its methods are made as the program starts (`shims/patches/active_record/enum.after.rb`).

**Objects with identity.** A few Rails objects (a connection, a request, a route set) are shared by
everyone who holds them. `include RuBEAM::Holder` keeps such an object's state in the process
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

**First use.** A model's attribute methods are defined when it's first used, for every process. Rails
does that in a `Monitor`, which locks nothing here, so requests that arrived together at a server just
started all defined them and failed (155 of the first 155). `RuBEAM::GlobalLock` is a lock between
processes, for patches of code like that, and source text compiled at run time is compiled by one
process while the others wait (`test/rails/ar_first_use.rb`).

**Change tracking.** In Ruby a record and its mutation tracker share one set of attributes. Here
the tracker held a copy, so what was assigned after anything had asked `changed?` was left out of
the SQL of `save`: `post.comments.create!(…)` saved a nil `post_id`.
`shims/patches/active_model/dirty.after.rb` makes the tracker from the attributes as they are at
each use, and keeps only the forced changes (`test/rails/ar_dirty.rb`). `/posts` (717 µs, `main`
716), `/posts/3` (596, `main` 591) and `create!` (721, `main` 671; the ranges overlap) time the same,
best of four alternating rounds. Finding and updating a record went from 782-983 to 1025-1097 µs: it
now reads the old `updated_at` and writes the new one, which it used to leave out (load average 7-15).

**Readers from the schema cache.** With a schema cache (`bin/rails db:schema:cache:dump` writes
`db/schema_cache.yml`), each model's attribute readers are compiled with the program
(`RuBEAM.SchemaReaders`). The cache is `db/schema_cache.yml` beside the entry file (a Rails app's
root), or the file `RUBEAM_SCHEMA_CACHE` names. Without one, `db/schema.rb` there is read for its
columns' names, so an app needs no setup (`RUBEAM_SCHEMA_CACHE=none`: neither, for a migration whose
models are used before the database has their columns). A changed file compiles the program again. A
model's table is what its source says (`self.table_name = "…"`) or Rails' rule from its name (the
default English inflections, ported and compared with ActiveSupport's); an abstract class, an STI
subclass, a nested model or one with a table prefix or suffix gets none. A column gets a reader
unless a class or module in the model's compiled ancestry has a method of that name (`id`, a
concern's `title`). The reader is

```ruby
def title
  v = __native__(:Record, :column, self, 0)   # the 0th of the compiled readers
  :__rubeam_fallback__ == v ? _read_attribute!("title") : v
end
```

It answers once Rails has made its own readers for the model: `define_attribute_methods` registers
the columns with their slots and types (`shims/patches/active_record/attribute_methods.rb`), and
raises if a compiled column isn't one of the model's attributes (a stale cache, or a table the rule
got wrong), saying to dump the cache again or set `self.table_name`. A method of the same name that
the class or a module gets at run time (`Post.define_method(:title)`), before or after that, is
called instead. A column in `self.ignored_columns = […]` gets no reader; a model that computes its
`ignored_columns` or `only_columns` gets none at all. `reset_column_information` unregisters them until they're made again. A value
the native read can't give (a type it doesn't cast, a set with attributes built) is read as Rails'
generated reader reads it, by name. A column the model's own method reads with `super`
(`def title = super.titleize`) gets its reader in a module the model includes
(`Post::RuBEAMColumnReaders`), behind the model's method, as Rails' generated module is.
`test/rails/ar_schema_readers.rb` compares readers, overrides in the model and in a concern,
`alias_attribute`, `select` of some columns, STI and `reset_column_information` with CRuby.

Rails reads the cache too, when it exists: the YAML shim revives `!ruby/object:` tags as Psych does
(`allocate`, then `init_with` with the mapping, or an ivar for each key). Before, an app with a
schema cache failed at its first query.

A method made at run time (`define_method`, a `class_eval` string, `delegate`) can't replace one
the class inherits compiled: its objects call their module's functions directly. That raises at
boot, naming the class and method; the fix is to define it in the class's source, in a patch.
`CollectionProxy`'s delegations to its scope (177 query methods, computed by Rails at load time)
are written out in `shims/patches/active_record/associations/collection_proxy.after.rb`, which
checks its list against the one Rails computes and raises if Rails has changed it.

A method defined on a core class at run time (`String.define_method(:shout) { … }`, or in
`Array.class_eval { … }`) is found before the builtin of that name, as in Ruby, whether it's
called by name, with `send` or through `method`. Calls on core values look for one only once a
core class has changed since compiling. That flag is a function's code (`RuBEAM.CoreChanged`,
reloaded when it turns true): a persistent term would cost 24 ns on about 250 calls a request.
Rails' boot changes no core class, and requests time the same (`/posts` 799 µs both, best of
three alternating rounds).
After boot, strict mode raises instead (see [Strict mode](performance.md#calls-and-method-lookup)). A block that uses `self`,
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

## Sockets and Redis

`TCPSocket`, `Socket.tcp`, `UNIXSocket` and `TCPServer` (`shims/socket.rb`) are on OTP's `gen_tcp`.
The VM closes a socket when the process that opened it ends, and here each request is a process. So a small
process owns each socket (`RuBEAM.Native.Tcp`) and any other may use it. What has been read and not yet asked
for stays with the socket too. Reading waits in the VM, not in a thread.

- **The redis gem and `redis-client`** run as they are, but that a client, its connection and a pipeline are
  `RuBEAM::Holder`s (`shims/patches/redis*`). A `Redis` object keeps its one connection in a pool of one, so
  every request can use the object and one at a time has the connection, as with the gem's monitor.
- **The `connection_pool` gem** is on the same pool as Active Record (`shims/patches/connection_pool.rb`):
  idle connections, with their state, are outside any request. A request that ends with a connection checked out gives its
  place back. Of a pooled object that isn't a Holder, what a block changes is lost if the block raises.
- **`RedisCacheStore`** gives CRuby's results (`test/rails/redis_cache.rb`). The file of a store
  named by a symbol (`config.cache_store = :redis_cache_store`) is loaded when compiling; a name computed at run time raises. 16,000 requests, 32 at a time, with three
  commands each, used 4 connections, the size of the pool.
- **`net/http`** runs as it is, with its connection, response and buffer as Holders
  (`shims/patches/net/`, `test/fixtures/net_http.rb`). `https:` raises: there's no TLS for Ruby's sockets yet.

A bare `RedisClient` belongs to the thread that made it: share `config.new_pool`, or a `Redis`.

## Views: ERB compiled with the program

Rails compiles a template the first time it's rendered: Erubi turns it into Ruby source, and
`module_eval` makes that a method of the view class. Here every `.erb` file under `app/views`
(next to the main file or `config.ru`), under each `--views DIR` and under `app/views` of the gems on
the load path or in the Gemfile.lock (engines' pages) is translated while the program
loads, and becomes a method of `ActionView::Base` compiled with everything else.
`ActionView::Template` runs that method instead of compiling (`lib/rubeam/views.ex`). The
translation follows Erubi as Rails sets it up, so pages are byte for byte what CRuby renders.

Output is iodata, as in Phoenix. Template text and `<%= %>` values go straight to the output
buffer through natives, and the buffer's content is a nested list that is joined once.
`ActionView::OutputBuffer` is one object however many copies refer to it (`RuBEAM::Holder`), so
`capture`, `content_for` and `with_output_buffer` swap and restore it as in Rails. What `content_for` gives is in one
holder (`shims/patches/action_view/flows.after.rb`), shared by the page, its partials and the layout. Views are
holders too: an `@title` set in a template is seen by the layout.

Rails compiles a template once per set of local names. Here there's one method: a bare name the
template doesn't assign (`post`) is read from `local_assigns` when it's there, and is a method
call otherwise. Classes are closed, so there's no view class per controller. The app's own
`…Helper` modules and the modules given to `helper` are included into `ActionView::Base`, as
Rails' default `helper :all` would have them on every controller. Each `helper_method` becomes a
view method that calls the controller, and so do the flash types (`alert`, `notice`, those of
`add_flash_types`). A controller's layout is found by a method reading
`layout`, its conditions and the implied name, instead of one generated per class.

What Rails' own concerns and gems' lend the views in an `included` block is there too: a form's and
`csrf_meta_tags`' authenticity token, `content_security_policy_nonce` (`test/rails/view_controller_helpers.rb`).
A form's builder is a holder, so a `file_field` in it makes the form multipart.

The policy headers are written by middlewares, from what the controller put in its request: its policy, its nonce,
and itself, for procs that ask it. `env` is a value, so a middleware that reads something after the call puts an
`ActionDispatch::LeftEnv` there before it, and the controller leaves its own `env` in that. The policies are holders,
and `RequestId` gives the app the `env` with the id (`test/rails/railtie_responses.rb`).

The flash is a holder (`shims/patches/action_dispatch/middleware/flash.after.rb`), so what a
controller puts in it is what the view and the session see (`test/rails/flash_types.rb`). Methods
from `class_eval`'d text keep the visibility the text gives them (`private def x`), and a class method can give it to
those it defines (`private(name)`).

Sessions are kept in cookies, encrypted (`ActionDispatch::Session::CookieStore`), and CRuby and
RuBEAM read each other's: `test/rails/sessions_cookies.rb` has a session CRuby wrote. `env` is a
value, so what an action puts in it isn't seen by the middleware around it. The session, its options
and the cookie jar are holders, and `ActionDispatch::Cookies` makes the jar before it calls the app
(`shims/patches/action_dispatch/`). A controller stores its CSRF token itself, as the middleware
can't find the controller in its `env`. Signed, encrypted and permanent cookies and CSRF tokens work
as in Rails. A decrypted cookie comes out in one piece, once its tag is checked: `Cipher#update`
returns an empty string and `final` all the data. Untested: sessions in a cache or a database.
A request that doesn't touch the session takes 204 µs, one that reads it (and the flash) 549 µs and
one that changes it 439 µs. CRuby with YJIT takes 78, 158 and 134 µs (load average 11).

`test/rails/views_basic.rb` renders pages with a layout, a partial collection, `link_to`, escaping
and `<%==` as CRuby does. Not yet: URL helpers in views, template
error line numbers, and templates added while the server runs. An `ArgumentError` raised by the code of
a template that declares its locals keeps its message, where Rails adds "for <template>". `test/rails/gem_views.rb` renders a
gem's: what the compiler can't do in one is an error only when it's rendered, as in a gem's code. A
gem's page with a collection of 10 went from 385-401 to 19,543-19,709 requests/s with 32 clients (two
alternating runs, load average 11-19). A template that declares its locals (`<%# locals: %>`), one outside those
directories, or `render inline:`, is compiled at run time as Rails does (Erubi, then
`module_eval`), into an `Eval` module (`test/rails/views_runtime.rb`), once a run: the module is
every process's, and the source's hash finds it (`RuBEAM.Cache`; before, each request compiled its
templates again, `/posts` 873 ms -> 3.4 ms in an app whose views weren't next to it). Its handler runs once
too, for all but inline templates ([Views and tags](performance.md#views-and-tags)). An inline template's method
is never removed: Rails removes it with a finalizer when the template is collected, and a value
has no identity to be collected on its own (`shims/patches/action_view/template/inline.after.rb`).

## Active Job, Active Storage, Action Text, Action Cable

The parts of these that [Campfire](https://github.com/basecamp/once-campfire) needs, being added one
by one. Each has a script in `test/rails/` that prints what CRuby does:

- **Active Job** (`aj_basics`, `aj_async`): the async adapter (the default: a pool of threads in the server,
  `wait:` too), the inline and test adapters, callbacks, `discard_on`, `rescue_from`,
  `after_discard`, arguments and GlobalIDs. A job is a `RuBEAM::Holder`, since its callbacks and
  handlers change it, and so is the test adapter. An Array carries no `ruby2_keywords` mark, so a
  job's last symbol-keyed Hash is passed as keywords when its `perform` takes some, and as a Hash
  when it takes none.
- **Active Storage** (`active_storage_disk`, `active_storage_models`): the disk service, content types
  by `marcel`, and the blob and attachment models: `has_one_attached`, `has_many_attached`, reading
  back, replacing, purging and signed ids. Untested: variants, previews, direct uploads and the
  other services.
- **Action Text** (`action_text_fragments`): fragments. The rich text model is untested.
- **Propshaft** (`shims/patches/propshaft/railtie.after.rb`): the application's `Assembly` and its load path are
  holders, published once the settings are complete, with the manifest read or the files listed.
- **Action Cable** (`cable_basics`, `test/cable/run.sh`): connections and channels over WebSockets:
  streams, actions, rejections, `periodically`, `remote_connections`, `ActionCable.server.restart`. What
  clients hear is compared with what they hear from Puma. Each WebSocket is a BEAM process
  (`RuBEAM.Native.Cable`, on Bandit), which runs the request that opens it and keeps what Rails made
  there: the socket, the connection, its channels (`RuBEAM::Holder`s). What Rails gives to threads runs
  in that process, one job after another. A broadcast from any process, a request's or a
  job's, goes to each WebSocket's process that streams from it, encoded once. Those waiting there go
  out in one write. The `async` and `inline` adapters are the same thing here, and reach the whole
  server, which is one OS process; the `redis` and `postgresql` adapters are untested.
  `open_connections_statistics` raises: a process knows its own connection only.
  `shims/patches/action_cable.rb` declares the files that Zeitwerk finds in Rails.

What the storage models brought out in ActiveRecord itself, each checked against CRuby:

- `after_create_commit`, `after_update_commit` and the like ran for every action. They now keep their
  action, and a record's callbacks run in the order the records joined the transaction
  (`ar_commit_callbacks`). A direct `set_callback(:commit, :after, on: …)` still loses its `on:`.
- `includes` and `preload` for every kind of association make CRuby's queries (`ar_preload`). An
  association's scope (`has_one :last_post, -> { order(id: :desc) }`) was ignored when preloading.
- `eager_load`, and `includes` with a condition on the joined table, make CRuby's queries and records
  (`ar_eager_load`): nested, through, scoped and self joins. Rails adds to records their parents already
  hold; here each parent's rows are gathered first and its children built from theirs.
- A join of an association with a scope (`has_many :hits, -> { where(votes: 5..) }`) left the scope out:
  Rails merges it with an `inject` whose result it drops.
- Associations and preloaders are `RuBEAM::Holder`s, so a new record given to a `belongs_to` is
  saved with its owner.

They need `Enumerator::Lazy` (`shims/lazy.rb`, infinite ranges included) and `IO.copy_stream`, each
loaded when a program mentions it. Request times are as before (`/posts` 545-595 µs against 540-676,
`/posts/3` 461-501 against 461-498, seven alternating rounds, load average 7-30). With the storage
models and the fixes they needed: `/posts` 546-592 µs against 548-562, `/posts/3` 465-471 against
459-469, and about 1% fewer reductions (six alternating rounds, load average 4-9).
