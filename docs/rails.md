# Rails on RuBEAM

How each part of Rails runs, what is patched, and what isn't supported. What it costs is in
[performance.md](performance.md). Each script named here is in `test/rails/` and prints what CRuby prints.

- [Booting a Rails application](#booting-a-rails-application)
- [ActiveSupport and compile-time lowering](#activesupport-and-compile-time-lowering)
- [ActiveRecord on SQLite](#activerecord-on-sqlite)
- [Routes, compiled as Phoenix compiles them](#routes-compiled-as-phoenix-compiles-them)
- [Sockets and Redis](#sockets-and-redis)
- [Views: ERB compiled with the program](#views-erb-compiled-with-the-program)
- [Requests, sessions and the flash](#requests-sessions-and-the-flash)
- [Active Job, Active Storage, Action Text, Action Cable](#active-job-active-storage-action-text-action-cable)

Two ideas explain most of the patches. Every file is loaded when the program is compiled, so what Rails finds, defines
or includes at run time has to be known by then. And values are copied, so a Rails object that several others hold and
change is made a holder (`include RuBEAM::Holder`): its state is kept in the process and not in the value, and `publish`
makes it readable from every process.

## Booting a Rails application

An application boots through railties' initializers, `initialize!` and its middleware stack (`bench/rails_app/app.rb` is
one cut to a single file).

**What is compiled in:**

- **The application's `app/`, and `lib/` with `config.autoload_lib`,** all of it, as production loads them, inside
  `Rails.application.initialize!`: after the initializers, before the `to_prepare` and `after_initialize` blocks. A file
  another one needs as it loads goes before that one. A folder without a file of its own is a module, and
  `inflect.acronym "HTTP"` in `config/initializers/inflections.rb` counts.
- **`config/`: `environments/<env>.rb`, `initializers/**/*.rb` and `routes.rb`**, the application's and its engines'.
  Each is a block kept under its path (`Native.Startup`), which runs when Rails loads that path, so in Rails' order. The
  environment is the one at compile time (`RAILS_ENV`, `RACK_ENV`, or development) and is in the cache's key. Classes,
  modules, methods, `X.prepend M` and required files can't be in a block, so they're defined before the application
  boots. A loop that requires a folder's files (`Dir["#{Rails.root}/lib/ext/*"].each { |f| require … }`) is followed
  when its paths can be worked out at compile time. Not yet: route files drawn by name (`draw(:admin)`).
  Locale files written in Ruby (`config/locales/**/*.rb`, and rails-i18n's plural rules) are blocks too, called when
  I18n loads them.
- **An engine's `app/`** (`class Engine < Rails::Engine` in a gem's `lib`): each file under `app/*` and `app/*/concerns`
  declares the constant its path names, and is compiled when something names it. One that can't load (its gem isn't
  installed) is left out, and naming its constant raises its LoadError. An engine's controllers are loaded when a route
  names them, and its `app/helpers` are in every view (`railtie_engine_helpers`).
- **Classes only a string names:** `class_name: "ActiveStorage::VariantRecord"`, and the Action Cable adapter
  `config/cable.yml` has for the environment the program is compiled in.
- **What Rails would find by name later:** the cache stores, the session stores, `rails/application/bootstrap` and
  `finisher`. A `require` at run time of a file the program has loaded returns false; of any other, it raises saying to
  require it at the top of a file.

There is no Zeitwerk (`shims/zeitwerk.rb`): the loaders are stubs, and `enable_reloading` raises. A gem that loads its
own files with `Zeitwerk::Loader.for_gem` has their constants declared from the files' names, with what it says to
`inflect` and `ignore`; as with the application's, a file that nothing names isn't in the program. One process holds one
application. Routes load at boot in development too. `Bundler.require` skips web servers (puma,
falcon, unicorn, thruster). Rake, thor, irb, minitest and the rails commands stay in CRuby: a `require` of one inside a
method raises `LoadError` saying so, and what a railtie's `generators do`, `rake_tasks do`, `console do` and `runner do`
blocks require isn't loaded. At the top of a file such a `require` is followed as any other, unless it's rescued there:
then the rescue is taken.

**Hooks and mixins** are part of the class they're for:

- `ActiveSupport.on_load(:x) { include … }` is a reopening of the class that runs the hook, placed after its definition
  (`Lower`). So are hooks in an `initializer` or `config.after_initialize`, `X.send :include, Y` when X runs the hook,
  `if defined?(X)` around it or around the `require` of its railtie, `X.send(:public, :y)` in the application's own initializers, and
  `Rails.autoloaders.main.on_load("X") { |c| … }` (`railtie_paths`, `railtie_startup`).
- `X.include M` in a hook X runs, and `X.singleton_class.prepend(M)` in `config.to_prepare`, are compiled in.
- `include`, `extend` and `attr_accessor` of a class at run time do nothing when it already has what they'd add,
  declared in its body (for a library, by a patch). Otherwise they raise.

**Settings:**

- `config.x = …` on a `Railtie::Configuration` or an `OrderedOptions` goes to `method_missing`, and the change goes back
  through the reader that returned it (`Runtime.write_through`).
- A setting given a short name (`options = app.config.action_text; options.editor = :x`) in an initializer, a hook or
  `configure` is changed itself: the compiler reads the name as the setting (`Lower.config_names`). Elsewhere it's a
  copy, as any value is.
- The application's `config/locales` files are on the load path before Rails goes through `config.i18n`
  (`shims/patches/active_support/i18n_railtie.after.rb`). With `config.i18n.fallbacks` on, the backend becomes an
  `I18n::Backend::SimpleWithFallbacks`, as a class can't include a module at boot. With a backend of your own, include
  `I18n::Backend::Fallbacks` in its class.
- A locale set in an action or a mailer (`I18n.with_locale(:fi) { … }`, in a callback or a template too) is the one its
  templates, layout and partials are looked up in: `index.fi.html.erb`. In place of Rails' proxy around `I18n.config`, the
  running action's lookup context is told of each change (`shims/patches/action_view/lookup_context.after.rb`,
  `test/rails/action_locale.rb`).
- `isolate_namespace` gives an engine's module its `table_name_prefix` and the rest, and `main_app` or a mounted
  engine's name answers in controllers and views (`railtie_responses`).

**The application's route helpers** (`posts_path`) are in every controller and view (`shims/rubeam/app_routes.rb`), also
those of an API-only app (`ActionController::API`, `config.api_only`: `railtie_api_only`).
Rails' own controllers that its routes name (`rails/health`, `rails/pwa`, `rails/welcome`) are loaded; development's
`/rails/info` pages aren't.

**Action Mailer** builds, renders and delivers mail. With its railtie, mailers and their views have the application's
`_url` helpers and not the `_path` ones (`shims/rubeam/mailer_routes.rb`), and `.text.erb` templates aren't escaped
(`railtie_mailer`). A delivery method of your own or a gem's (`add_delivery_method :x, …`, with its name written there) has
its `x_settings` declared by the compiler.

**What is shared:**

- Railties, `ActiveSupport::Deprecation`, an application's `paths`, a mailer, and the collector `respond_to` and `mail`
  give their block are holders. `initialize!` publishes the application, so every request's process reads its state
  without copying it. Railties are compared by class (`shims/patches/rails/railtie.after.rb`), as each is its class's
  one instance.
- **Callbacks run inside their target** (`shims/patches/active_support/callbacks.after.rb`). Rails runs each through a
  lambda given the target, which here would change a copy. Each chain's plan is built when the chain is stored, at boot.
  An around callback that changes the object and also yields to callbacks that change it keeps only its own changes.
- The executor's run hooks leave what they returned for the complete hooks in a cell that every copy of the wrapper
  shares, and are called by their class, not by a method's name (`active_support/execution_wrapper.after.rb`). The cell
  is its thread's: `complete!` in a thread other than the one that called `run!` raises.

`caller_locations` and `caller` read the BEAM stack (`Native.Thread`): frames of compiled Ruby, with the tagged line of
each, else the line the method was defined on, else the top-level statement running. `Rails::Engine.inherited` finds the
application's root by it.

### Rack's response idioms

Middlewares change the response they pass on through aliases: `_, headers, _ = response = @app.call(env)`, then
`headers[k] = v` and `response` returned (Rack::Runtime, ContentLength). A destructured array whose variable is then
only read, or written at a literal index, is read back from its parts (`Desugar.alias_destructured`), so a change to
`headers` shows in `response`. A repeated target (`_, _, body`) and a target assigned again
(`body = BodyProxy.new(body)`) get slots of their own. Two names for one array (`returned = response = x`, then
`response.pop`) still aren't one array.

## ActiveSupport and compile-time lowering

ActiveSupport's core extensions run unmodified (`test/fixtures/active_support_core.rb`), but for a few patched files.
Rails boots by running metaprogramming, so the approach is the one Sam Ruby's
[Roundhouse](https://intertwingly.net/blog/2026/04/18/Introducing-Roundhouse.html) takes
([lowering](https://github.com/roundhouse-rb/roundhouse/blob/main/docs/pipeline/lower.md)): *no metaprogramming over
runtime data*. When a macro's arguments are literals, what it would generate at boot is known, so `RuBEAM.Lower`
generates it at compile time as plain definitions:

| at boot in Ruby | at compile time in RuBEAM |
|---|---|
| `mattr_accessor :level, default: 3` (and `cattr_*`, `mattr_reader`/`writer`, block defaults, `instance_reader: false`…) | `def self.level` / `def level` (and writers) over `@@level` |
| `thread_mattr_accessor :current` | the same over the process dictionary: a Ruby thread's state is a process's here |
| `class_attribute :x` | a class-level box for each class's value; the reader walks up to the defining class |
| `@@x`, `@@x \|\|= v`, `@x = …` in a module body | class-level state of the lexical owner (persistent_term: cheap reads) |
| `delegate :a, :b=, to: :target, prefix:, allow_nil:` / `Delegation.generate(self, […], to: :@value)` / `delegate_missing_to` | `def a(...) = target.a(...)` etc. (generated as source, parsed) |
| `%w(year month).each { \|m\| define_method("#{m}!") { … } }`, `… { class_eval <<-RUBY … RUBY }` | unrolled; the folded heredoc is parsed as Ruby |
| `alias_method :at_without_coercion, :at` then `alias_method :at, :at_with_coercion` | resolved in load order: aliases copy the definition current at that point, a later `def` replaces an earlier one |
| `x.blank?`, `x.present?` (ActiveSupport's, on every core class) | answered inline for nil, true/false, numbers, String, Array, Hash and Symbol (`RT.blank?`); only an object calls its method. Done only while each core class's `blank?`/`present?` is still the one from `core_ext/object/blank.rb` |
| `Range.prepend(M)`, `prepend M` | M's methods win; the class's own move aside for M's `super`. In a module too |
| `include Other` in a module | Other's methods copied in (own ones win), transitively |
| `undef_method :x`, `silence_redefinition_of_method` | `undef x`; a no-op |
| `ruby2_keywords def x(*args) = y(*args)` | `def x(*args, **kw) = y(*args, **kw)` (`RuBEAM.Ruby2Keywords`) |

A macro with computed arguments stays a call, and fails as unsupported. Files that lean on CRuby details are patched
(`shims/patches/active_support/`, each says why). `DescendantsTracker` is one: the hierarchy is closed, so
`Class#subclasses` and `descendants` come from the program.

Stdlib pieces that are C in CRuby are shims:

- `date`: `Date`/`DateTime` parse, strftime, arithmetic, `>>` and ranges, on OTP's `:calendar`.
- `yaml`/`psych`: a YAML 1.1 subset in Ruby: block and flow collections, Psych's scalar resolution, block scalars,
  anchors, aliases and `<<` merges, `permitted_classes`/`aliases:` checks, `!ruby/object:` tags, and Psych's emitter
  layout. libyaml's event API — `Psych::Handler`, `TreeBuilder`, `Nodes`, `Psych.parse` and `parse_stream` — raises
  NotImplementedError, naming `YAML.load`/`safe_load`: there are no events to stream here, only the loaded objects.
- `openssl`: digests, HMAC, PBKDF2 and AES-128/192/256 in GCM and CBC, on `:crypto`; [TLS](#tls).
- `erb`: a template becomes Ruby, compiled as a method when it's first run and kept in the cache for the next boot
  (`test/fixtures/erb_templates.rb`).
- `socket`: [below](#sockets-and-redis).
- `Array#pack`/`String#unpack`: integers (`C S L Q n N v V`, `<`/`>`), `U`, `a A Z`, `H h`, `m`, `x`.
- `json`, `digest`, `securerandom`, `thread`/`monitor`, `singleton`, `delegate`, `weakref`, `ostruct`, and
  `concurrent-ruby`'s `Map`, atomics, thread pools and timer tasks.
- `coax` is its configuration only, as Action Cable needs no other server here. `resque/pool` raises when a pool starts,
  as it forks.

## ActiveRecord on SQLite

ActiveRecord runs on SQLite through exqlite (`ar_basics`). `enum` (`ar_enum`), the commit callbacks
(`ar_commit_callbacks`), `includes` and `preload` for every kind of association (`ar_preload`), and `eager_load`,
nested, through, scoped and self joins included (`ar_eager_load`), make CRuby's queries.

Not supported: async queries and `pin_connection!`. A direct `set_callback(:commit, :after, on: …)` loses its
`on:`; `after_create_commit` and the like keep theirs.

`has_and_belongs_to_many :tags`: Rails makes the join table's model with `Class.new`; here it's written into the model's
body when that's compiled (`RuBEAM.AssociationMethods`), and Rails' builder takes it. So it has to stand in the class's body,
or in the `included do` of a concern.

**The connection pool** is RuBEAM's own (`RuBEAM.Native.Pool`). When a process dies with a connection (`Thread#kill`, a
request that's killed), its connection is closed, its place is free, and the next writer rolls back what it left open
(`ar_pool_deaths`). Callers wait in order of arrival, up to `checkout_timeout`. Unless the app says how many, there are
16 a core, opened as they're needed ([why](performance.md#database-connections)). Writers to one file take turns.
`Thread` is a BEAM process (`ar_pool` runs several against one pool).

**Records are holders** (`shims/patches/active_record/base.after.rb`), as are associations and preloaders: a record's
associations keep it as their owner, so `post.author = a` writes `author_id` into the post, and a new record given to a
`belongs_to` is saved with its owner. A record's state lives in the process that made it, so another thread can't read
it: pass its id. One that a class keeps can be read by all:

#### Records that a class keeps

`@default ||= Setting.first` in a class method, `@@by_name[name] ||= …`, a `class_attribute`, a constant or a
`Concurrent::Map` keeps a record for every thread and request, with the associations it has loaded (`RuBEAM.Kept`,
`ar_kept_on_class`). It's found in Arrays, Hashes, objects and lambdas kept there too.

**It's for reading.** A thread or a request that changes it, saves it, deletes it or loads it again gets a
`NotImplementedError`, the one that stored it too, so what the second request can't do the first can't either. Load one to
change, and store it in its place:

```ruby
setting = Setting.find(Setting.default.id)
setting.update!(name: "new")
Setting.default = setting
```

The main program can change one, for every thread: a script, an initializer, a test. A `transaction do … end` that
stored one says how it ended.

What a thread works out by reading it is its own, so the next request works it out again: `errors`, an association that
wasn't loaded, and what a method keeps (`@x ||= …`, `@h[k] ||= …`, `return @x if defined?(@x)`, `@x = … if @x.nil?`; not
`@h[a][b] ||= …`, `@h[k] = …`, `@n = (@n || 0) + 1` or `@done = true`, which raise). It goes when the main program sets
that variable. Load what they need before it's stored:
`@default ||= Setting.includes(:tags).first`.

An association that wasn't loaded can get a record in a thread (`Account.default.users.create!`): the others load it
later. One that was loaded can't, nor one that changes the record itself (`counter_cache`, `touch`), as the others would
go on reading the old ones. The database stays as it was.

What it costs, load average 5-10: reading an attribute costs 0.1 µs more than reading the request's own record, and
nothing is copied. The main program's change takes about 0.6 ms, as the VM looks through every process, and its
`update!` 5 ms (0.25 for an ordinary one). Keeping 5,000 records takes about 60 ms, once. Requests that keep none
cost what they did. Records that the class has replaced are freed 10-30 minutes later; until then an old one can still
be read.

A connection, a job or a mailer kept on a class stays in the thread that made it, and raises in the others.

**First use.** A model's attribute methods are defined when it's first used, for every process. Rails does that in a
`Monitor`, which locks nothing here, so requests that arrive together would all define them. `RuBEAM::GlobalLock` is a
lock between processes, for patches of code like that, and source text compiled at run time is compiled by one process
while the others wait (`ar_first_use`).

**Change tracking.** In Ruby a record and its mutation tracker share one set of attributes. Here the tracker would hold
a copy, so `shims/patches/active_model/dirty.after.rb` makes it from the attributes as they are at each use, and keeps
only the forced changes (`ar_dirty`).

**Readers from the schema cache.** Each model's attribute readers are compiled with the program
(`RuBEAM.SchemaReaders`), from `db/schema_cache.yml` beside the entry file (a Rails app's root;
`bin/rails db:schema:cache:dump` writes it), or the file `RUBEAM_SCHEMA_CACHE` names. Without one, `db/schema.rb` there
is read for its columns' names, so an app needs no setup. `RUBEAM_SCHEMA_CACHE=none` uses neither, for a migration whose
models are used before the database has their columns. A changed file compiles the program again.

A model's table is what its source says (`self.table_name = "…"`) or Rails' rule from its name (the default English
inflections). Which columns get a reader:

- None for an abstract class, an STI subclass, a nested model, one with a table prefix or suffix, or one that computes
  its `ignored_columns` or `only_columns`.
- Not a column in `self.ignored_columns = […]`, nor one whose name a class or module in the model's compiled ancestry
  has as a method (`id`, a concern's `title`).
- One that the model's own method reads with `super` (`def title = super.titleize`) gets it in a module the model
  includes (`Post::RuBEAMColumnReaders`), behind the model's method.

The reader is

```ruby
def title
  v = __native__(:Record, :column, self, 0)   # the 0th of the compiled readers
  :__rubeam_fallback__ == v ? _read_attribute!("title") : v
end
```

It answers natively once Rails has made its own readers for the model: `define_attribute_methods` registers the columns
with their slots and types (`shims/patches/active_record/attribute_methods.rb`), and raises if a compiled column isn't
one of the model's attributes (a stale cache, or a table the rule got wrong), saying to dump the cache again or set
`self.table_name`. A method of the same name that the class or a module gets at run time (`Post.define_method(:title)`)
is called instead. A value the native read can't give is read as Rails' generated reader reads it (`ar_schema_readers`).

**Methods made at run time** (`define_method`, a `class_eval` string, `delegate`) can't replace one the class inherits
compiled, as its objects call their module's functions directly. That raises at boot, naming the class and method; the
fix is to define it in the class's source, in a patch. `CollectionProxy`'s delegations to its scope (177 query methods,
computed by Rails at load time) are written out in `shims/patches/active_record/associations/collection_proxy.after.rb`,
which checks its list against the one Rails computes and raises if Rails has changed it.

A method defined on a core class at run time (`String.define_method(:shout) { … }`, or in `Array.class_eval { … }`) is
found before the builtin of that name, as in Ruby. Calls on core values look for one only once a core class has changed
since compiling. That flag is a function's code (`RuBEAM.CoreChanged`, reloaded when it turns true), as a persistent
term would cost 24 ns on about 250 calls a request. After boot, [strict mode](performance.md#calls-and-method-lookup)
raises instead.

## Routes, compiled as Phoenix compiles them

ActionDispatch's routing DSL runs as it is (`resources`, `namespace`, `constraints`, `concern`, `direct`, `mount`,
`redirect`, …). Journey's automaton is replaced: when a route set is drawn, each route becomes function clauses, and the
BEAM's pattern matching finds the route.

```elixir
def match(from, "GET", [{"users"}, {id}]) when from <= 3, do: [3, [["id", id]]]
```

What a pattern can't say (a requirement like `/\d+/`, a glob) is checked by the route's regexp afterwards.
`routes.set.clause_source` prints the clauses. Phoenix does this when the application compiles; here it happens at boot,
about 1.5 ms per route (drawing it included), and the module is kept in the compile cache. Splitting and matching a path
takes about 0.5 µs, with 400 routes as with 1,600 (`routes_basics`, `routes_dsl`).

The route, its parameters and its controller are found from `env` in one native pass, before there's a request object,
when nothing else has to be asked: a controller seen before, a path with nothing to unescape or normalize, no
constraint left to check (`RouteSet#call`). That's 3 µs less a request (`routes_requests`).

A helper's path is written natively (`RuBEAM.Native.Routes.general`), also with options, a query or a default locale. What
the paths of a page have in common is worked out once a view, and again if its controller's request changes. An
application's own `url_options` may answer something else each time: it's asked at each link, and Rails makes those
paths, as it does any that isn't made of texts, numbers and what `to_param` gives. In ns a call, on an M1 Max at a load average of 4-5:

| `bench/rails/routes.rb` | before | now | CRuby 4.1, YJIT |
|---|---:|---:|---:|
| `about_path` | 3,550 | 1,400 | 500 |
| `country_path(1)` | 5,160 | 1,440 | 800 |
| four levels deep, ids | 9,520 | 1,610 | 1,830 |
| four levels deep, records | 9,080 | 3,130 | 1,790 |
| four levels deep, with a query | 15,390 | 15,130 | 2,930 |

URL helpers are methods of `routes.url_helpers`. `include Rails.application.routes.url_helpers` works in a class or a
concern of your own (`test/rails/railtie_url_helpers.rb`): written like that, the compiler gives it a module that has them.
Including another route set's (an engine's) isn't supported yet.

## Sockets and Redis

`TCPSocket`, `Socket.tcp`, `UNIXSocket` and `TCPServer` (`shims/socket.rb`) are on OTP's `gen_tcp`. The VM closes a
socket when the process that opened it ends, and here each request is a process. So a small process owns each socket
(`RuBEAM.Native.Tcp`) and any other may use it. What has been read and not yet asked for stays with the socket too.
Reading waits in the VM, not in a thread.

- **The redis gem and `redis-client`** run as they are, but that a client, its connection and a pipeline are holders
  (`shims/patches/redis*`). A `Redis` object keeps its one connection in a pool of one, so every request can use the
  object and one at a time has the connection. A bare `RedisClient` belongs to the thread that made it: share
  `config.new_pool`, or a `Redis`.
- **The `connection_pool` gem** is on the same pool as Active Record (`shims/patches/connection_pool.rb`): idle
  connections, with their state, are outside any request. A request that ends with a connection checked out gives its
  place back. Of a pooled object that isn't a holder, what a block changes is lost if the block raises.
- **`RedisCacheStore`** gives CRuby's results (`redis_cache`). The file of a store named by a symbol
  (`config.cache_store = :redis_cache_store`) is loaded when compiling; a name computed at run time raises.
- **`net/http`** runs as it is, with its connection, response and buffer as holders (`shims/patches/net/`,
  `test/fixtures/net_http.rb`), `https:` and compressed bodies included.

### TLS

`OpenSSL::SSL::SSLSocket`, `SSLServer` and `SSLContext` (`shims/openssl/ssl.rb`) are on OTP's `ssl` application
(`RuBEAM.Native.Tls`), so `net/http` with `https:`, `redis-client` with `rediss:` and `net/smtp` with STARTTLS, which
Action Mailer sends with, run as they are (`test/fixtures/tls.rb`, `test/rails/tls_clients.rb`). The process that owns a
socket does its handshake; the others ask it when that's over, each with its own time limit. A program that names none of
these classes has none of it compiled in, and `ssl` starts with the first connection (30 ms).

- TLS 1.2 and 1.3. A handshake takes about 4 ms, both ends of it on an M1 Pro (load 3), and 5.5 with the system's certificates.
- Certificates are checked against the system's (on a Mac the keychain's, not OpenSSL's file), or those of
  `SSL_CERT_FILE`, `SSL_CERT_DIR`, `ca_file`, `ca_path` or a `cert_store`. The name is checked after each handshake with
  `verify_hostname`, which `set_params` turns on: `ssl` itself doesn't for an IP address, nor for a trusted certificate
  that signed itself. Nor does it ask of a trusted certificate whether it may sign others, for which names and how far
  down, or of any how long its key is and with what digest it was signed. So a path that `ssl` accepts is checked once
  more, from the trusted certificate down, by OpenSSL's rules (`path/3`, `test/fixtures/tls_checks.rb`).
- Nothing goes through an `SSLSocket` before its handshake is done, or after one that failed: reading and writing raise.
- What OTP does otherwise raises, saying what to do: `verify_callback=`, `servername_cb=`, `ciphers=` with a group's name
  (`HIGH`), revocation lists, `Store#time=`, `verify_result` without `VERIFY_PEER` or after a failed handshake, `close_write`, a context changed after a socket or a
  server got it. A `session_new_cb` is never called.

## Views: ERB compiled with the program

Rails compiles a template the first time it's rendered: Erubi turns it into Ruby source, and `module_eval` makes that a
method of the view class. Here every `.erb` file under `app/views` (next to the main file or `config.ru`), under each
`--views DIR` and under `app/views` of the gems on the load path or in the Gemfile.lock is translated while the program
loads, and becomes a method of `ActionView::Base` compiled with everything else (`lib/rubeam/views.ex`). The translation
follows Erubi as Rails sets it up, so pages are byte for byte what CRuby renders (`views_basic`, `gem_views`).

Output is iodata, as in Phoenix: the buffer's content is a nested list that is joined once. The buffer
(`ActionView::OutputBuffer`), what `content_for` gives (`shims/patches/action_view/flows.after.rb`), a form's builder
and the view itself are holders, so `capture`, `content_for` and an `@title` set in a template work as in Rails.

What is done otherwise:

- Rails compiles a template once per set of local names. Here there's one method: a bare name the template doesn't
  assign (`post`) is read from `local_assigns` when it's there, and is a method call otherwise.
- There's no view class per controller. The app's own `…Helper` modules and the modules given to `helper` are included
  into `ActionView::Base`, as Rails' default `helper :all` would have them on every controller. `helper` with a block
  raises: put the methods in a module. Each `helper_method` becomes a view method that calls the controller, and so do
  the flash types.
- A controller's layout is found by a method reading `layout`, its conditions and the implied name, instead of one
  generated per class.
- What Rails' own concerns and gems' lend the views in an `included` block is there too, such as a form's authenticity
  token and `content_security_policy_nonce` (`view_controller_helpers`).

**Many templates.** They're methods of one class, and an application's 625 (2.4 MB of ERB) made it a module that took over
two minutes on one core to generate and more memory than there was to compile. With more than 8, they go to modules of their
own, 8 to 64 of them by the template's path, compiled in parallel, and the class has a function for each that calls it there.
An edited template changes one module.

**Templates compiled at run time.** One that declares its locals (`<%# locals: %>`), one outside those directories, or
`render inline:`, is compiled as Rails does (Erubi, then `module_eval`) into an `Eval` module, once a run: the source's
hash finds it for every process (`views_runtime`). An inline template's method is never removed, as a value has no
identity to be collected on its own.

Not yet: template error line numbers, and templates added while the server runs. An `ArgumentError` raised by the code
of a template that declares its locals keeps its message, where Rails adds "for <template>". What the compiler can't do
in a gem's template is an error only when it's rendered.

## Requests, sessions and the flash

`env` is a value, so what an action puts in it isn't seen by the middleware around it. What has to be is a holder: the
session, its options, the cookie jar and the flash (`shims/patches/action_dispatch/`, `flash_types`).

- **Sessions** are kept in cookies, encrypted (`ActionDispatch::Session::CookieStore`), and CRuby and RuBEAM read each
  other's (`sessions_cookies`). `ActionDispatch::Cookies` makes the jar before it calls the app. Signed, encrypted and
  permanent cookies and CSRF tokens work as in Rails. A controller stores its CSRF token itself, as the middleware can't
  find the controller in its `env`. A decrypted cookie comes out in one piece, once its tag is checked: `Cipher#update`
  returns an empty string and `final` all the data. The encryptor of the cookies is kept from one request to the next,
  with the settings it was made of, and a message in a GCM cipher is sealed and opened in one native call
  (`message_encryptor.after.rb`, `cookies_encrypted`, `cookies_own`). When the app set none, a response that isn't Rails' own
  (a Rack app with headers in capitals, a 204 with a body) is left as it is; Rails tidies it if a cookie was read.
  Untested: sessions in a cache or a database.
- **Static files:** nearly no request is for one, so a path whose first name isn't in `public/` goes on to the app after one
  look (a path of one name: six, with `.html`, `.br` and `.gz`), and isn't looked for again for 100 ms: waking the VM's file
  threads takes 20-30 µs, a tenth of a small request. A module prepended to `FileHandler` is asked as in Rails; a private
  method replaced by opening the class again isn't, for a path with no file.
  A file that the program makes, or a command it runs, is served at once; one that another program adds, 100 ms later at most
  (`static_files`).
- **The policy headers** are written by middlewares, from what the controller put in its request: its policy, its nonce,
  and itself, for procs that ask it. A middleware that reads something after the call puts an `ActionDispatch::LeftEnv`
  in `env` before it, and the controller leaves its own `env` in that. The policies are holders, and `RequestId` gives
  the app the `env` with the id (`railtie_responses`).

## Active Job, Active Storage, Action Text, Action Cable

The parts of these that [Campfire](https://github.com/basecamp/once-campfire) needs, being added one by one:

- **Active Job** (`aj_basics`, `aj_async`): the async adapter (the default: a pool of threads in the server, `wait:`
  too), the inline and test adapters, callbacks, `discard_on`, `rescue_from`, `after_discard`, arguments and GlobalIDs.
  A job is a holder, since its callbacks and handlers change it, and so is the test adapter. A Hash carries no
  `ruby2_keywords` mark, so the job remembers whether its last argument was passed as keywords, and stores it as Ruby
  does (`aj_keywords`). A mail's own arguments are an exception: a last Hash with symbol keys only is taken for keywords.
- **Solid Queue** 1.7 (`solid_queue`): [below](#solid-queue).
- **Sidekiq** 8.1, enqueueing only (`aj_sidekiq`): [below](#sidekiq).
- **Active Storage** (`active_storage_disk`, `active_storage_models`): the disk service, content types by `marcel`, and
  the blob and attachment models: `has_one_attached`, `has_many_attached`, reading back, replacing, purging and signed
  ids. Untested: variants, previews, direct uploads and the other services.
- **Digests of templates** (`digest_deps`): the key of a `cache` block changes with each partial its template renders,
  found by Rails' tracker that searches the text. `config.action_view.render_tracker = :ruby` gives that one too, as
  the other needs Prism.
- **Action Text** (`action_text_fragments`): fragments. The rich text model is untested.
- **Propshaft** (`shims/patches/propshaft/railtie.after.rb`): the application's `Assembly` and its load path are
  holders, published once the settings are complete, with the manifest read or the files listed.
- **Action Cable** (`cable_basics`, `test/cable/run.sh`): connections and channels over WebSockets: streams, actions,
  rejections, `periodically`, `remote_connections`, `ActionCable.server.restart`. What clients hear is compared with
  what they hear from Puma. Each WebSocket is a BEAM process (`RuBEAM.Native.Cable`, on Bandit), which runs the request
  that opens it and keeps the socket, the connection and its channels. What Rails gives to threads runs in that process,
  one job after another. A broadcast from any process goes to each WebSocket's process that streams from it, encoded
  once. The `async` and `inline` adapters are the same thing here, and reach the whole server, which is one OS process;
  the `redis` and `postgresql` adapters are untested. `open_connections_statistics` raises: a process knows its own
  connection only. `shims/patches/action_cable.rb` declares the files that Zeitwerk finds in Rails.

### Solid Queue

Jobs kept in the database, with `config.active_job.queue_adapter = :solid_queue`: jobs that wait, are retried, run one at
a time (`limits_concurrency`), fail, and are still there after a restart. The workers run as threads of the server's
process, as there's no `fork`. In `config.ru`:

```ruby
workers = SolidQueue::Supervisor.start(mode: :async, standalone: false,
  workers: [ { queues: "*", threads: 3, polling_interval: 0.1 } ], dispatchers: [ { polling_interval: 1 } ])
at_exit { workers&.stop }
```

The process that compiles the program for `rubeam serve` boots the app too, and starts no workers: `start` returns nil
there. `mode: :fork`, the gem's default, raises. The same lines work with Puma, and jobs queued by one are run by the other: the
tables are the same.

What's patched (`shims/patches/solid_queue/`): the workers, the dispatcher and the supervisor are objects that all threads
share (`RuBEAM::Shared`), and they pass each other records' ids, since a record can be read only in the thread that made
it. A sleeping worker is woken through a `Queue`, not a pipe. A job's `arguments` are assigned, not changed in place.
Untested: recurring tasks, batches, and the `bin/jobs` command.

### Sidekiq

A program can enqueue jobs with Sidekiq 8.1; running them needs a Sidekiq process on CRuby for now. What's in Redis is
what CRuby writes, so either can enqueue for it. `perform_async`, `perform_in`, `perform_at`, `perform_bulk`, `set`,
`sidekiq_options`, Active Job's `:sidekiq` adapter (`perform_all_later` too), client middleware with
`CurrentAttributes` and I18n, and `Sidekiq.transactional_push!` work (`aj_sidekiq`).

What's patched (`shims/patches/sidekiq/`): the configuration, its capsules and the middleware chains are shared by all
threads (`RuBEAM::Shared`). Client middleware gets the job as an object with a Hash's methods, so that the next one sees
its changes: `job["x"] = 1` works, `job.is_a?(Hash)` is false. It has the methods that read a Hash, and `[]=`, `store`,
`merge!`, `update`, `delete`, `replace` and `clear` (others, like `job.delete_if`, raise a NoMethodError). It's gone once
the chain is done: to keep a job, keep `job.to_h`. With `transactional_push!`, `client_class` is never
stored in Redis.

What enqueueing costs, against CRuby: [performance.md](performance.md#enqueueing-with-sidekiq).

Not supported: `Sidekiq.testing!` (it loads code that changes the client, and raises here), and the `sidekiq` command.
Untested: the web page.
