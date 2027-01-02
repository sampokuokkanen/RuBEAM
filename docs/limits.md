# Not yet

What differs from CRuby or is missing. Where nothing says that it raises, it gives another result without an error. Some
limits of one feature are with that feature: [Rails](rails.md), [gems](gems.md), [the rules](semantics.md).

- [Values and copies](#values-and-copies)
- [Blocks](#blocks)
- [Classes and methods](#classes-and-methods)
- [Core classes and the standard library](#core-classes-and-the-standard-library)
- [Threads, processes and sockets](#threads-processes-and-sockets)
- [Active Record and SQLite](#active-record-and-sqlite)
- [Controllers, views and Action Cable](#controllers-views-and-action-cable)
- [Gems](#gems)
- [The compiler and the VM](#the-compiler-and-the-vm)
- [Ruby that doesn't work yet](#ruby-that-doesnt-work-yet)

## Values and copies

- A block changes its own copy of what it's given: `points.each { |p| p.x += 1 }`, `for p in points` and
  `names.each { |s| s.upcase! }` leave the array as it was. So does changing what a variable was given
  (`p = points.first; p.x = 1`). Use `points.map! { |p| p.x += 1; p }` or `points[0].x = 1`. Objects that must be shared
  are holders, as Active Record's models are: `require "rubeam/holder"`, and `include RuBEAM::Holder` in the class.
- Chaining calls on what a changing method returned (`builder.with(1).with(2)`, where `with` returns `self`) changes the
  copy the first call returned: `builder` gets only the first change, unless it's a holder. Write the calls as separate
  statements, or keep the result (`builder = builder.with(1).with(2)`). A chain of `<<`, `push`, `append`, `concat`, `add`,
  `prepend`, `unshift` and `insert` changes `builder`, when it starts at a variable, a constant, an element or an attribute.
  Not from what another method returned (`h.fetch(:a) << 1 << 2`), nor when one of the calls has a block. When the first
  returns something the object keeps (`def <<(x) = @list << x`), the next raises.
- A method that changes its argument changes a variable, an ivar or an attribute, but not an element: after
  `add!(h[:k], 1)`, `h[:k]` is as it was. Nor does it when called through a Method object
  (`method(:add!).call(list, 1)`).
- A change made by a class's own method (`[]=` of a Hash subclass, `add`) through a reader of what a call with arguments
  returned (`header.get(:x).parameters["a"] = 1`) is lost. With `header[:x]` it raises, unless the class has a `[]=`,
  which then gets the change. Put the first part in a variable (`field = header.get(:x); field.parameters["a"] = 1`):
  the change is in `field`.
- A block given what a method or a constant gives (`def self.configure = yield(config)`, with `App.configure { |c| c.name = "x" }`)
  sets it in a copy, and it's lost. Yield the instance variable that keeps it: `@config ||= Config.new; yield(@config)`,
  in a class method.
- A method that changes a keyword argument, what's in a splat or a parameter after one (`def add(to:) = to << 1`,
  `def add(*xs, to) = to << xs`) changes a copy. (One after an optional parameter, `def add(x = 1, to)`, is the caller's.)
- An object kept in a constant and reached through a method (`def self.instance = INSTANCE`) is a copy: what's changed
  in it that way is lost. One whose `initialize` makes a `Mutex` or a `Monitor` is shared instead
  ([semantics.md](semantics.md#objects-shared-by-threads)): give such a class a lock, which it needs in Ruby too. So
  is one with a lock that a class keeps itself (`def self.instance = @instance ||= new`), and then every object of its class. An object with a lock of a class
  that no constant or class keeps one of is a copy: `require "rubeam/shared"` and `include RuBEAM::Shared` in its class share it.
- A block given to `f.each`, where f's own `each` changes f, can't change f as well (`f.each { f.count += 1 }`, `f.each { f.each { … } }`):
  it raises. Loop over a copy (`g = f.dup; g.each { … f … }`). The block sees f as it was before the loop (`f.each { p f.count }`),
  and where f is reached through a method (`h.f.each { h.f.count += 1 }`), or another method changes it, the block's change is lost.
- `instance` of a class with `include Singleton` keeps what's changed through it (`Conf.instance.add(1)`,
  `Conf.instance.v = 1`). A variable has a copy: after `c = Conf.instance`, what `c.add(2)` changes is in `c` only.
- An object an app keeps in its instance variables doesn't carry over from one request to the next
  ([gems.md](gems.md#rack-and-the-http-server)).
- A StringIO is a value: an object given one (`Zlib::GzipWriter.new(io)`) writes to a copy of its own. Take the result
  from what gives it back (`gz.finish.string`).
- `ENV` is read as a Hash and changed in place (`ENV["X"] = "y"`, `delete`, `update`); a copy of it
  (`e = ENV; e["X"] = "y"`) is a Hash of its own, which doesn't change the environment.
- `x[k] = v` has the value `[]=` returned, not `v`, when the class defines its own `[]=`.
- Through a variable (`cart.entries << x`), a reader with the name of a core method that makes a new value (`entries`, `keys`,
  `values`, `lines`, `chars`, `sort`, …) gives back what its object holds only when it's an attribute, `@x` or `@x ||= …`.
  Through an `alias`, a `delegate`, a `method_missing` (an OpenStruct's too) or a method that finds the value some other way, the
  change is made to a copy, with no error. So it is when the object is in no variable (`carts.fetch(:a).entries << x`), where other
  names raise. `entries << x` in the object's own methods has neither limit, nor have names that only a program gives.
  A change to what `to_s`, `dup` or `inspect` gives isn't kept either.
- `a << x`, where working out `x` gives `a` another value (`cart.items << cart.reset`): the arguments are worked out first, so `x`
  goes into the new value, where Ruby changes the one that `a` had. An `x` that changes `a` in place is right.

## Blocks

- `break` out of a block given to a method whose name may change its receiver ends the call with the receiver as it was
  before the call: changes the method made before the break are lost for a plain object (a holder keeps them).
- `break` out of the block of a core method that changes its receiver (`list.delete_if { break }`, `map!`) raises.
- `break` in a block run by `instance_eval` or `instance_exec` raises. Use `next`.
- A block in a method that's handed on and then run with another `self` (`def run(&b) = instance_exec(&b)`) takes that
  object for its `self`, `@x` and the calls its own class has no method for. One that calls a method of its own class, or
  sets an instance variable of a plain object, raises: give the block the object as a parameter. (Written on
  `x.instance_exec { … }` itself, it can do both.)
- What a method changed in its object (not a holder) or its arguments is lost when a `raise` or a `throw` leaves it, as
  they come back with its value: `def add(l) = (l << 1; raise "x")` leaves the caller's `l` as it was. So is what the
  block of `catch` changed when a `throw` ends it. (`return` and `break` keep both.)
- What a block changed is lost when it then raises, and the caller rescues that. (Not in a block of `each` and the
  others that run as [loops](semantics.md#the-rules).)
- `x.tap { |r| r << 1 }` gives the changed object, but `x` stays as it was: write `x = x.tap { … }`, or `x << 1`. With
  several parameters the changes go back into the Array, except those in a parameter after a splat or an optional one
  (`|a, *b|`), in an object's own `to_ary`, and in an `ensure` that a `next` leaves through. A parameter that the block
  assigns an equal value (`r = r.to_a`) is taken to be the same object still, unless it's a literal or a method like `dup`
  that always copies. Changed through another variable and assigned back (`s = r; s << 1; r = s`), it loses what's changed
  after that. A class's own `tap` isn't called when its block has one parameter.
- `NotImplementedError` is a StandardError here, not a ScriptError as in Ruby: `rescue => e` catches it.
- A block or lambda with a required parameter and keywords (`->(h, k: 1)`), called with nothing but a Hash whose keys are
  all names of its keywords (`{ k: 5 }`), takes the Hash for the keywords. Keywords it doesn't have (`k.call(z: 1)`, an
  error in Ruby) are that Hash, and so are all those of a lambda with `**o`. A block with `**o` takes a Hash, if it's
  given nothing else, for the keywords: `yield({ a: 1 })` to `|h, **o|` has no h.
- A block's own locals after `;` (`|a; b|`, `->(a; b)`) are a syntax error.

## Classes and methods

- A class method that includes or extends modules (`def acts_as_list; include Listed; … end`) works for those it always
  mixes in, by a constant, when a class calls it in its body. They are put there just before the call. One that depends on
  a condition or a computed name raises NotImplementedError, and so does one after a `return` or a question about the
  module (`return if include?(Listed)`), or a module whose hook could ask for what the method did before
  (`@options = options; include Listed`).
- `Math.gamma` takes whole numbers only, and `Math.lgamma` is missing.
- A class method that is compiled can't be redefined at run time, by `define_singleton_method` or
  `redefine_singleton_method`, on its own class or on one that inherits it: compiled code calls it directly. It raises
  `NotImplementedError`; new names are fine. Write `def self.name` in the class's source.
- An `attr_writer` can't be redefined at run time: after `Point.define_method(:x=) { … }`, `point.x = 1` still does what
  the `attr_writer` did.
- `X.class_eval { def … }` is compiled as `class X; def …; end`, so a constant in the method is looked up in X first. In
  Ruby it's looked up where the block is written.
- `define_method` with a block isn't compiled in `X = Struct.new(…) do … end` (a `def` is), and raises NoMethodError in
  `X.class_eval { … }` at the top level of a file.
- A constant that a class sets in a condition (`if …; NAME = 1; end`) is the class's everywhere in it: read while it isn't
  set, it raises NameError, where Ruby finds an outer or inherited constant of that name.
- A constant assigned in `X = Class.new do … end` is X's. In Ruby it's the enclosing class's, or a top-level one.
- A class that includes a module with a bare `module_function` doesn't get its methods.
- A prepended module's methods run first, as in Ruby, but the module isn't among the class's `ancestors`: `include?`,
  `is_a?` and `===` say false, and `instance_method(:x).owner` names the class.
- Which class an `@@x` belongs to is settled when the program is compiled (see [semantics](semantics.md)): Ruby's
  "class variable @@x of A is overtaken by B" isn't raised, and a class doesn't share the `@@x` of a module it prepends,
  or of a reopened `Kernel`, nor a core class's subclass (`class Tags < Hash`) that of a reopened `Object`. One that
  isn't set reads as `nil`, with no NameError.
- An alias that a class method makes as it runs (`def self.same(a, b) = alias_method(a, b)`) doesn't give back what the
  method changed in an argument. Written in the class (`alias a b`, `alias_method :a, :b`), it does, for the arguments that
  have to be given: what an alias of an inherited method does to an optional one is lost.
- In a module, a method with a `super` that is replaced and kept under another name (`alias_method :old_x, :x`, then a new
  `x`) raises NoMethodError when the old one gets to its `super`. Write the old body out in the new method.
- A module's `def self.included(base)` (`extended`, `append_features`) is run in two ways: calls on `base` and
  `base.class_eval` are part of the class's body, compiled with it, and the rest is a method called from there. So
  `base.attr_accessor :x` under an `if` raises, as at any other time the program runs, and a `return` ends only the part
  that is a method.
- `if defined?(X)` around a definition is decided when compiling: true if any file of the program defines X, also one
  loaded later.
- `if ENV["X"]; def dump = …; end`, a condition known as the program runs: where it's false, calling the method calls the
  one defined before it, or the inherited one, or raises NoMethodError, as in Ruby. But `respond_to?(:dump)` and
  `instance_methods` still say it's there, and a method that the class has with other parameters can't be defined again so.
  A `private :x` in such a branch, and an alias of a method that isn't written in the class, happen whatever the condition
  is. So does all of a branch whose condition also asks about a method (`if ENV["X"] && respond_to?(:y)`).
- A gem's initializer that leaves early (`next unless app.config.x.enabled`): an `include` after that raises if it's
  reached, but what an `on_load(:active_record) { include X }` after it adds is there even if it isn't reached.
- `require_relative ENV["X"] == "1" ? "a" : "b"` is decided when compiling; another value of X compiles the program again.
- A `class_attribute` declared under a condition is there either way; it gets its value where the condition holds.
- A `method_missing` that changes its object keeps the change only when it's called for a name ending in `=`
  (`bag.color = "red"`): `bag.add(1)`, a name no class defines, isn't seen as a change. Define the method.
- A method made private or protected at run time (`private(name)` in a class method, `class_eval`'d text) is so to
  `respond_to?`, `public_send` and `send`, but `object.name` written in the program still reaches it: calls are checked
  for the names that are private when compiling.
- `Hash.ruby2_keywords_hash?` is always false: a Hash is a value, with no mark that `ruby2_keywords_hash` could leave.
  (Active Job's arguments keep theirs: [rails.md](rails.md).)
- A `ruby2_keywords` method that changes `args` (`args.pop`, `args = …`) passes the keywords on as a Hash.
- `instance_eval` of source text runs with the object as `self`, but doesn't see the caller's local variables, and
  raises when the text defines a method.
- `instance_variables` gives the names in no particular order, not the one they were set in.
- `Kernel.respond_to?(:puts)` is false, and `Kernel.public_send(:puts)` raises: Kernel's methods are called by their
  names (`puts`, `Kernel.puts`).

## Core classes and the standard library

- Dividing by `0.0` raises ZeroDivisionError where both are known to be floats when compiling
  (`x = 1.5; y = 0.0; x / y`). Elsewhere it's Infinity or NaN, as in Ruby.
- A String and an instance of a String subclass (a `SafeBuffer`) with the same text are `==`, but not the same key of a
  Hash, and Array's `-`, `|` and `&` can take them for two.
- Two hashes with the same pairs in another order are `==` and `eql?`, but not the same key of a Hash, nor one element to `uniq`.
- Reading an array by index takes longer the further in it is (an ivar's 8,000th element: 17 µs), but for local
  variables indexed in a loop.
- A list of more than 100 million numbers made from a range (`(1..2**40).map`) raises NotImplementedError. `each`,
  `find`, `take`, `take_while`, `step`, `include?` and `lazy` don't make one.
- `srand` isn't there, as `rand` and `Random.rand` have no seed. `Random.new(seed)` gives Ruby's numbers. `Marshal`
  doesn't ask an object for `marshal_dump`, and a Random it loaded is the same generator as the one dumped, not a copy.
- `Exception#cause` is the exception being rescued, however deep in the clause's calls the new one is raised. One raised
  in an `ensure` clause while another passes through has no cause. `$!` isn't supported.
- An exception has no backtrace but the one `set_backtrace` gives it. `full_message` names the script where CRuby gives
  the file, line and method (`test/fixtures/exception_full_message.rb`).
- `File.mtime` is to the second. `FileUtils` has only `mkdir_p`, `rm_rf`, `remove_entry` and `mv`.
- An `OpenStruct` field named as a method every object has (`method`, `class`, `then`) raises NotImplementedError: name
  it otherwise, or use a Hash.
- `Warning`: the categories work, and a program can replace `Warning.warn` (in a reopening, not with `def Warning.warn`
  at the top level). `RUBYOPT` and `-W` aren't read, and deprecations of Ruby's own aren't reported. The categories are
  the process's: set them while the program starts, not in a request.
- A regexp with very many ways to match a string (`/^(a|aa)+b/` on a long row of a's) is given up after so many tries,
  under a second, and raises `Regexp::TimeoutError`. There's no `Regexp.timeout=` to set another limit
  (`Regexp.timeout` is nil), and `Regexp.new(source, timeout:)` takes one of a second or more, which this keeps; a shorter one raises.
- `JSON.parse` raises for `object_class:`, `array_class:`, `decimal_class:` and `create_additions:`, and reads no `NaN`
  or trailing comma, whatever it's told to allow.
- `YAML.load`, `safe_load` and `load_stream` read a YAML 1.1 subset in Ruby
  ([what it reads](rails.md#activesupport-and-compile-time-lowering)).
  libyaml's event API is not there: `Psych::Handler`, `TreeBuilder`, `Nodes`, `Visitors`, `Psych.parse` and
  `parse_stream` raise NotImplementedError, which names the loader to use instead.
- `ERB#result` takes no binding: `result_with_hash` gives a template its values. `trim_mode: "%"` raises.
- OpenSSL's keys (`PKey::EC`, `PKey::RSA`) can be read, for a TLS connection. Signing, encrypting and making one raise,
  and so does making a certificate.
- `Zlib::Inflate` and `Zlib::Deflate` objects have no dictionaries, and no `finished?`. What follows a stream's end counts
  in `total_in` and is left out, and `inflate(buffer:)` raises.
- Of what Ruby 4.1 added, these are missing: `String#bit_*` and `bitwise_*`, `source_range`, `syntax_tree`,
  `Proc#refined`, `autoload_relative`, `Dir.scan`, `recursive:` for `File.delete`, and in `pack` and `unpack` `R`, `r`,
  `^` and a negative `offset:`. `Monitor` is there, by that name only.
- **A negative zero is lost in `BigDecimal`**: `number_to_currency(-0.0, precision: nil)` is `$0.0`, where CRuby writes `$-0.0`.

## Threads, processes and sockets

- `Timeout.timeout` ends what waits (`sleep`, sockets, queues, `Thread#join`, commands) in time. A computation, a query
  or a wait for a lock isn't interrupted: it raises `Timeout::Error` once it's done.
- A `Queue` that nobody will push to waits for ever: CRuby notices when every thread waits, and raises. One made after
  boot ends a minute after the last thread that used it.
- `at_exit` blocks run when the program ends and on SIGTERM, not on Ctrl-C: the VM keeps that for itself.
- `File#flock` keeps a program's own threads and requests out of each other's way. Other programs don't see the lock, as
  Erlang has no `flock`. So two programs rotating the same log file at the same moment aren't kept apart either.
- `socket.send(:close)`, a method's name written out, calls that method. (In Ruby a socket's `send` takes data, and raises.)
- `TCPSocket`, `Socket.tcp`, `UNIXSocket` (connecting), `TCPServer` and `Addrinfo` (IP addresses only, no flags) work ([how](rails.md#sockets-and-redis)). UDP,
  `Socket.new` with its raw calls, `IO.select` and `open-uri` (use `Net::HTTP`) don't yet. A
  socket the program drops without closing stays open until it ends: no garbage collector closes it.
- TLS ([how](rails.md#tls)): a connection that is cut looks like one that was closed, where OpenSSL raises "unexpected
  eof". `net/http` sees it when the response said its length or came in chunks; a body that runs until the end may be
  short. A host's name must be in the certificate's subjectAltName, not in its CN alone. Sessions aren't resumed.
  An `X509::Store` is a value: give it its certificates before you assign it to a context or to `net/http`. One that's
  added later isn't trusted, so the connection is refused. `sync_close` is always on: closing an `SSLSocket` closes the
  socket under it. A certificate for `*.test`, with one label after the star, is good for no name.
  Some more that OpenSSL takes are refused: an address written as a DNS name, a signature with SHA-224, an Ed25519 key
  in TLS 1.2, and a self-signed certificate that comes with others. With `SSL_CERT_FILE` set, only what's in it and in
  `SSL_CERT_DIR` is trusted. One side of a connection can't be closed alone (`close_write`).

## Active Record and SQLite

- SQLite is the only database: there's nothing in place of the C extensions `pg` and `mysql2`.
- Migrations and schemas written for Rails 7.0 or older (`ActiveRecord::Migration[6.1]`) raise: write them for 7.1 or
  later, or run them with CRuby.
- `has_and_belongs_to_many` works in the body of the model, or in the `included do` of a concern, with a name
  written there; in a loop or a block it raises.
- Changing an attribute's value in place through its reader (`comment.body << "!"`) isn't seen by the record, and isn't
  saved. Assign it: `comment.body += "!"`.
- Threads that change the same constant or class-level variable at once (`LIST << x`, `CACHE[k] = v`, `@list << x` in a
  class method) lose some of the changes: each thread reads the value, changes it and stores it. Put a `Mutex` around the
  change, or use a `Queue`. CRuby's own lock keeps a single `<<` or `[]=` whole.
- A record, a job or a mailer made in one thread can't be used in another: its state stays in the process that made it,
  and reading, changing or dumping it raises `NotImplementedError`. Give the thread its id or its attributes. A
  record that a class or a constant keeps can be read in every thread, and changed only by the main program: in a thread
  or a request that raises too ([Rails](rails.md#records-that-a-class-keeps)). An association it hadn't loaded is each
  thread's own: a record that one builds there isn't in the others'.
- A thread that still has a record 10-30 minutes after the class that kept it replaced it can't read it any more: it raises.
- A connection held across `disconnect!` doesn't reconnect: a query on it raises. Lease one again.
- After a `transaction do … end` around a save rolls back, `changed` on the record is still empty (Rails: what the save
  had written), and a new record keeps the `id` it was given. `new_record?` and `persisted?` are right, and the next
  save writes it all.
- `record.becomes(OtherClass)` gives a record with its own attributes: a change to one isn't seen in the other.
  (`becomes!` gives the new one its type, as in Rails.)
- `Post.extending(M)` works for a module that a call of `extending` names (`extending(M)`, not `extending(mod)`): the
  relation gets a class compiled for it. Another module, two in an order the program doesn't write, or a block
  (`extending { … }`) raises NotImplementedError.
- An association's own methods (`has_many :posts do … end`, or `extend: Totals`) work when the modules are named in the
  `has_many`, and are the proxy's (`room.posts.total`), not those of a relation made from it
  (`room.posts.where(…).total`). A block with parameters isn't supported.
- An association added to a class that already has subclasses raises
  (`undefined method '__class_attr__reflections_owner'`). Declare it in the class's first body.
- A model's attribute reader compiled from the schema cache is the class's own method:
  `Post.instance_method(:title).owner` is `Post`, not `Post::GeneratedAttributeMethods`.
- A plain ActiveModel class (no table) doesn't get an attribute method it defines itself (an `attr_reader`), so `super`
  from its own reader finds nothing. A record does.
- `author.posts.class` is `ActiveRecord::Associations::CollectionProxy`, and that of `author.posts.where(…)`
  `ActiveRecord::AssociationRelation`, where Rails makes subclasses for each model
  (`Post::ActiveRecord_AssociationRelation`).
- `config.active_record.async_query_executor` raises: a thread would fill in a copy of the result. `load_async` without
  an executor runs its query when it's called.
- In a fixture file's ERB, helpers of `ActiveRecord::FixtureSet.context_class` aren't there.
- SQLite calls functions written in Ruby (`define_function`, `define_function_with_flags`, `create_function`), about 5
  µs a call against CRuby's 0.6. The block runs in a process of its own, as a thread's does: it has copies of the
  variables it uses. A query on the same connection from inside it raises, and a connection nobody closes keeps that
  process. Aggregates in Ruby (`create_aggregate`) and collations raise.
- SQLite's error messages don't show the place in the SQL, as CRuby's do.
- A name in double quotes that isn't a column is an error, as exqlite builds SQLite: `Post.pluck(:nope)` raises
  `ActiveRecord::StatementInvalid`, where the `sqlite3` gem's SQLite takes it for a string and gives `"nope"` for each row.
- A program that changes one of Rails' own column types (`ActiveModel::Type::String.prepend(M)`, `class ActiveModel::Type::Boolean`
  opened again) has its methods asked for every value, and reads and binds all columns the slower way. `serialize` is asked
  for a write too, where Rails takes `serialize_cast_value` for a class that has both.

## Controllers, views and Action Cable

- A response is sent once its body is complete: a body that yields piece by piece is collected first, and one that takes
  a stream (`->(stream) { … }`) gives an empty response.
- `ActionController::Live`: `response.stream` and `send_stream` work, and what they write is sent when the action
  returns, in one piece. So a file sent this way is in memory whole, and the client never disconnects as far as the
  action knows. `Live::SSE` raises: events would arrive together at the end, or never. Use Action Cable.
- `helper` with a block raises: put the methods in a module.
- Action Cable's broadcasts reach the clients of one server. Several servers would need an adapter that sends them
  between connected Erlang nodes, which isn't written; Rails' `redis` adapter is untested.

## Gems

- The `mail` gem (2.9.1) builds, parses and delivers (`:test`) messages as in CRuby (`test/fixtures/mail_messages.rb`).
  Fetching over IMAP raises NotImplementedError, and SMTP is untested. A quoted-printable body that isn't ASCII decodes
  with `\n` line ends, where CRuby keeps `\r\n`.
- bcrypt (`has_secure_password`) works, but for `$2x$` hashes, a crypt_blowfish bug's from before 2011: checking one
  raises.
- `rubyzip`, `jwt` and `web-push` load; reading and writing archives, and signing, don't work yet.

## The compiler and the VM

- An `autoload` inside a condition (`if Rails.env.test?`) counts whatever the condition says when it runs: a constant that
  Ruby wouldn't find is there. Not where the compiler knows the condition (`true`, `ENV["X"] == "y"`): then only the branch
  that runs counts.
- A local variable of a class's body that a lambda or a `define_method` has read can't be assigned again after it: it raises.
- A script whose first mention of an autoloaded class (`ActionView::LookupContext`) is inside a method it then calls can
  find it half loaded (`undefined method 'each' for nil`). Mention it at the top level first. The same can happen when a
  script sets something on one at the top level (`ActionView::Base.x = true`) after code that already used it: set it
  before, or in a method.
- A program that runs from the cache needs its files there until it ends ([modules load when they're first
  called](compiler.md#the-compile-cache)).
- The VM keeps every atom, 1,048,576 at most. Compiling ActiveRecord, Action Pack and 50 models and controllers makes
  119,000. Running it from the cache takes 60,000, of which a model with its controller is about 60. `RUBEAM_TIME=1`
  prints the count.
- The interpreter, which runs what the compiler can't, has no modules.
- Type signatures are only checked when running, not when compiling.
- A request may take 128 MB of heap, and one past that is killed and answered 500 (`RUBEAM_REQUEST_MAX_HEAP`; the VM's
  `max_heap_size`). A page that legitimately needs more, in CRuby too, gets a 500 here until the limit is raised.

## Ruby that doesn't work yet

Most of it gives an error when compiling or running (not the flip-flop, `if (x == 2)..(x == 3)`: it's a Range here, so
always true):

- `def` inside a block (`Class.new { def … }`, `helper do … end`), unless the class goes straight into a constant
  (`K = Class.new(Base) do … end`) or the block is a class's own (`X.class_eval { def … }`, `X.instance_eval { def … }`
  in a class or module body or at the top level of a file, where X is a constant and the block has no parameters). `Class.new` and `Struct.new` elsewhere than in a constant's value or after
  `class X <`, but for `Class.new(Base).new(…)` and `@x ||= Class.new(Base).name`. Those are one class however often they
  run, so where that would show (`Base` keeps something in its class, by a class method that writes an ivar, its own or a
  module's, or `class_attribute`, or has an `inherited` hook, and the line may run more than once) they raise too. In
  `@x ||= Class.new(Base).name` in a class method, `Base`'s `inherited` hook runs as the program starts.
- `def Foo.bar` outside the class (write `def self.bar` in it), methods of one object (`def object.bar`,
  `object.define_singleton_method`), and `refine`, unless it gives a core class methods that it doesn't have: they're
  defined on it, for the whole program.
- `eval`, `binding`, and globals of your own. `$VERBOSE` can be set (`warn` prints nothing while it's nil), for the
  thread that sets it.
- PP printers of your own (`class X < PP`) raise. `pp` and `pretty_inspect` print a value in one line.
- Enumerators are arrays: there's no `next` and no `Enumerator.new`, and a method that yields for ever doesn't return
  from `to_enum`. `xs.sort_by.with_index { … }` and `xs.each_slice(2).with_index { … }` work. An enumerator kept in a
  variable first (`e = xs.each_slice(2)`), or given a block with a `break`, has the block's results as its value where
  Ruby gives back `xs`. `lazy` works on ranges and arrays.
- Fibers (`resume`), `ObjectSpace.each_object` and Complex numbers.
- `trap`, and starting programs other than with backticks and `system` (`spawn`, `IO.popen`, `Open3`). A command stopped
  by a signal has 128 and the signal's number as its `$?.exitstatus`, as in a shell, and no `termsig`. `gets` reads the
  standard input, also when there are arguments (Ruby reads the files `ARGV` names).
