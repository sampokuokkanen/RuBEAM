# Performance

Times against CRuby with YJIT, and what was done to get there. How to measure is in [AGENTS.md](../AGENTS.md).

- [The numbers](#the-numbers)
- [Against Puma and Falcon](#against-puma-and-falcon)
- [Queries and records](#queries-and-records)
- [Views and tags](#views-and-tags)
- [Requests, events and logging](#requests-events-and-logging)
- [Calls and method lookup](#calls-and-method-lookup)
- [Next](#next)
- [Small benchmarks against YJIT](#small-benchmarks-against-yjit)

## The numbers

`bench/rails/` is a small HTML app: a layout, a list of 10 posts with a partial per row, and one
post, from routes through ActionController::Base and ERB to ActiveRecord on SQLite.
`bench/rails/request.sh` times one request, each in a fresh process as the server runs them.
`bench/rails/load.sh` serves it and loads it with `wrk` (`BIN=ruby` for CRuby with YJIT under
Falcon). Both return the same bytes. Apple M1 Pro, December 2026:

| | RuBEAM | CRuby 4.0 YJIT |
|---|---:|---:|
| `/posts`, one request | 0.44 ms | 0.19 ms |
| `/posts/3`, one request | 0.39 ms | 0.15 ms |
| `/posts`, 8 cores, 32 connections | 10,100 requests/s | 13,700 requests/s (8 processes) |
| `/posts/3`, 8 cores, 32 connections | 11,400 requests/s | 15,600 requests/s |

A request takes 2.3-2.6× as long here as on YJIT, and a loaded server answers 1.4× fewer
(load average 4-12). Little of that is one place: when first counted, a request made about
2,600 calls of compiled Ruby and about 10,000 calls into the runtime. Most of the latter come
from value semantics: a call to a method whose name may mutate returns
`{value, receiver, inout args}`, the receiver is stored back, and objects with identity
(controller, view, output buffer) read and write their state in the process dictionary. What's
been done so far is below, by subject. Each entry gives the times of its own day, so older ones start higher.

## Against Puma and Falcon

`zsh bench/rails/servers.sh` serves the same app from RuBEAM's server, Puma 6.5 and Falcon 0.57
(CRuby 4.0.10 with YJIT, 8 processes each, Puma with 3 threads a process) and loads each with `wrk`.
Requests/s, with the 99th percentile of the latency in brackets; medians of three alternating rounds
of 2 s a cell, each warmed up with as many connections but the "first" one. Apple M1 Pro, OTP 29.2.1,
2026-12-26, load average 4-12, the bench's own included, `kern.ipc.somaxconn` at 1024:

| | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| `/posts`, 1 connection | 1,635 | 3,265 | 3,110 |
| `/posts`, 32 connections | 10,109 (6 ms) | 12,207 (31 ms) | 13,685 (5 ms) |
| `/posts`, 256 connections, first load | 10,518 (44 ms) | 11,500 (386 ms) | 13,914 (131 ms) |
| `/posts`, 256 connections | 10,709 (40 ms) | 11,588 (378 ms) | 14,051 (109 ms) |
| `/posts/3`, 1 connection | 1,977 | 3,764 | 3,733 |
| `/posts/3`, 32 connections | 11,353 (5 ms) | 14,267 (25 ms) | 15,572 (5 ms) |
| `/posts/3`, 256 connections | 11,806 (37 ms) | 14,014 (342 ms) | 16,544 (71 ms) |
| 50 ms of waiting, 256 connections | 4,739 (58 ms) | 394 (1.8 s) | 4,739 (58 ms) |
| `/posts`, 32, while 2 others compute | 8,431 (9 ms) | 10,447 (75 ms) | 11,095 (7 ms) |
| `/posts`, 32, while 8 others compute | 6,299 (19 ms) | 3,876 (743 ms) | 3,866 (546 ms) |
| memory after the load | 301 MB | 781 MB | 872 MB |

- **Plain pages:** Puma and Falcon answer 1.1-1.4 times as many requests with 32 or 256 connections, and
  about twice as many with one.
- **On a Mac, raise `kern.ipc.somaxconn`** (128) before measuring 256 connections: `sudo sysctl
  kern.ipc.somaxconn=1024`, until the next restart. At 128 Puma dropped 1,400-2,200 connections a round.
- **Waiting:** Puma is held by its threads. With 32 a process it does 4,280 (one run).
- **Computing:** the BEAM takes turns between requests on a core. Falcon runs a request until it waits,
  so 8 computing requests can hold all 8 of its processes: 1% wait half a second, and in an earlier
  run one round was down to 132 requests/s. With 2 it does well. The computing is
  200 ms by the clock, so RuBEAM's requests compute less in that time than the others' do.
- **Database connections:** 16 a core for RuBEAM (see "Waiting for a connection" below), 5 a process for the others.

**No busy waiting.** The VM's schedulers spin for a while before they sleep, in case work comes. The
escript turns that off (`+sbwt none` and its two siblings, `emu_args` in `mix.exs`): a server with 5,000
quiet WebSockets takes 24-26% of a core instead of 33-47%. Requests cost the same, three alternating runs,
requests/s, load average 10-16:

| | clients | spinning | not |
|---|---:|---:|---:|
| a bare response | 1 | 2,813-3,002 | 2,725-2,877 |
| | 32 | 14,423-22,614 | 20,599-22,572 |
| `/posts` | 1 | 1,452-1,578 | 1,334-1,546 |
| | 32 | 7,179-9,678 | 7,498-9,510 |

`ERL_FLAGS="+sbwt medium"` turns it back on. The shortest setting (`very_short`) takes 3-8% off an update by a lone
client (324-325 µs, from 335-351), and 5,000 threads that wake every 3 s then take 1.23 s of CPU in 12 s instead of 0.86.

**Freed memory goes back to the system.** The VM keeps up to 10 freed memory segments to reuse,
and boot frees large ones (loading a program's modules), so a served app kept 300-500 MB it no longer
used, some boots and not others. The escript sets `+MMmcs 0`: none are kept. The bench app's server,
three alternating runs of `/posts` for 10 s, load average 6-12:

| | kept (the VM's default) | not kept |
|---|---:|---:|
| memory idle after boot, MB | 789 | 208 |
| memory after the load, MB | 308-816 | 231-267 |
| requests/s, 16 connections | 12,759-13,158 | 12,897-13,100 |
| requests/s, 128 connections | 13,150-13,925 | 13,209-13,564 |

`ERL_FLAGS="+MMmcs 10"` keeps them again.

**`RUBEAM_LOW_MEMORY=1`** is for `RUBEAM_EAGER_LOAD=1` ([modules load when they're first called](compiler.md#the-compile-cache)
otherwise) and for the run that compiles: it loads a program 8 modules at a time on 4 cores, instead of 64 on all. Loading
peaks lower, and what it leaves is smaller. The bench app's server with `RUBEAM_EAGER_LOAD=1`, three alternating boots and
a load of `/posts` with 32 clients for 8 s (load average 4-12):

| | without | with |
|---|---:|---:|
| memory when ready, MB | 387-391 | 318-322 |
| memory after the load, MB | 394-400 | 325-331 |
| boot, s | 2.7-2.8 | 3.3-3.4 |
| requests/s | 12,169-12,225 | 12,192-12,418 |

Before freed memory went back to the system (above), it saved more: 517-592 MB when ready without it, 398-406 with.

**`RUBEAM_REQUEST_HEAP=<words>`** sets the heap a request's process starts with (20,000 words, 160 KB,
unless set). A request's process grows to what the request needs (about 1 MB for `/posts`), and each
request running at the time holds its own, so the server's peak grows with how many run at once. A
smaller start collects more often while the request runs: less memory, fewer requests/s. Now that freed
memory goes back to the system, the difference is small: `/posts` with 128 clients, peak memory during
10 s, three alternating rounds (load average 10-13):

| words | peak, MB | requests/s |
|---:|---:|---:|
| 20,000 | 293-304 | 12,868-13,447 |
| 5,000 | 273-282 | 12,607-12,644 |
| 2,000 | 264-267 | 11,723-11,856 |

(Before, with 256 clients: 506-569 MB from 20,000 and 377-397 from 2,000, for 11,167-11,919 and
9,248-10,202 requests/s.)
**`RUBEAM_REQUEST_HEAP=<words>`** sets the heap a request's process starts with (50,000 words, 400 KB,
unless set). A request's process grows to what the request needs, and each request running at the time
holds its own, so the server's peak grows with how many run at once. `/posts`, 4 s a load, four rounds in
swapped order, OTP 29 (load average 3-10):

| words | clients | peak, MB | after, MB | requests/s |
|---:|---:|---:|---:|---:|
| 20,000 (before) | 32 | 312-325 | 296-299 | 7,814-7,959 |
| 50,000 | 32 | 294-300 | 251-256 | 8,200-8,270 |
| 20,000 (before) | 256 | 413-425 | 383-408 | 9,997-10,290 |
| 50,000 | 256 | 312-323 | 266-277 | 9,962-10,347 |

100,000 is no better: 273-276 MB after the load. A bare response costs the same with 32 clients, and up
to 2% of its requests/s with 256 (77,461-79,549 against 79,941-81,011). In an earlier measurement 2,000
words took less memory than 20,000 and gave 10-15% fewer requests/s.

**The program's table, compressed where it is rarely read.** A compiled program's table of
classes (`Env__.__env__()`, a literal loaded with the program) was 9.6 MB for the bench app. Two
parts of it are read only now and then: each method's parameter list (`Method#parameters` and
`arity`, 44 times in the bench app's boot and never in a request) and the line each method is
defined on (`caller_locations`, and a protected call: `Runtime.def_line`). They are kept
compressed, by class: parameter lists 2.6 MB → 277 KB, lines 1.7 MB → 355 KB. A parameter list
is decompressed when read (a class's, a few µs); the lines once a process for protected calls and
at each frame for `caller_locations`. The VM's total at "serving", warm: 157-158 → 154-155 MB.
**The main process, once serving.** Writing the compile cache at the start of serving left the
main process at 23 MB; it only waits from then on, so a collection first brings it to its live
9.5 MB (the process dictionary the boot filled). It also no longer hears of each request (a
message the tests' `max_requests` counts), which woke it 10,000 times a second under load. RSS,
five rounds alternated at load average 9-11, ready 246-267 MB against 258-272 and after load
276-285 against 278-300: within the noise, the freed heap staying with the VM's allocator for the
requests to use. `RUBEAM_TIME=1` prints the memory at both points.

**Waiting for a connection.** From 32 connections to 256 the list page dropped from 8,300-8,800
requests/s to 6,000-6,600. The cores were as busy at both (6.8 of 8): each request took more CPU,
because waiting for a database connection costs some. Rails' default of 5 is meant for a process that
runs Ruby on one core; RuBEAM is one process on all of them. With 256 connections, by size of the
pool (load average 10-13):

| database connections | requests/s | CPU a request |
|---:|---:|---:|
| 5 | 6,981 | 947 µs |
| 40 | 7,696 | 866 µs |
| 128 | 9,135 | 739 µs |
| 256 | 9,483 | 714 µs |

So the default is now 16 a core (`ConnectionPool#configured_connections`). They're opened as they're
needed. An app that sets
`pool` or `max_connections` gets what it asks for, and the `database.yml` Rails generates does: it says
`ENV.fetch("RAILS_MAX_THREADS") { 5 }`. **Set `RAILS_MAX_THREADS` to 16 times the cores there.** Requests that do
wait are told when a connection is free; before, each asked again after 1, 2, 4… ms.

**The first load of many connections.** The VM writes persistent terms one process at a time, and
replacing one makes it scan every process. Going from 32 clients to 256, the slowest 1% waited 546 ms, and
2-3 cores stayed busy for seconds after the load, which slowed whatever came next. Three causes:

- Caches filled while serving had no guard: every request that found one empty wrote it, 11 keys 1,785
  times. `RuBEAM.Once` writes a key once (`persistent_term:put_new`, new in OTP 29).
- Each database connection that opened bumped `Native.Notify`'s version, so every request worked out its
  kept answers again and replaced them. Now only a change another process could have read does.
- A connection's state is published as its base when it's first given back, and requests queued for that,
  the last for 918 ms. Now one publishes at a time, and the others' state travels whole until their turn.

On that first load, load average 6-20 (before: OTP 28; after: 29, two runs):

| | before | after |
|---|---:|---:|
| slowest 1% | 546 ms | 53-55 ms |
| requests/s | 6,649 | 9,342-9,652 |

Warm, with 1 and 32 clients, the two are the same (four alternating rounds, both on OTP 29).

**The last connection given back goes out first.** `DBConnection` hands out the slot that has been idle
longest, and each slot had its own connection, so a steady load went round all of them: 128 SQLite
connections opened on 8 cores, whatever the load, each with its statements and its base of shared state
(about 190 KB, 25 MB in all), and the first 128 requests each opened one. The slots now only count
who may have one; the connections wait in a stack of their own (`RuBEAM.Native.Pool`), the one given
back last on top, so as many are open as ran at once: one for requests one at a time, 16 for 16. A
warm connection's pages and statements are reused too. Five alternating rounds, 32 clients for 5 s,
load average 10:

| | before | after |
|---|---:|---:|
| memory after the load, MB | 300-321 | 276-281 |
| `/posts`, requests/s | 10,006-10,219 | 10,923-11,119 |
| `/posts/3`, requests/s | 13,033-13,282 | 13,306-13,607 |

The stack is an ETS table of its own, written at every checkout and checkin: in the pools' registry,
which every checkout reads, `/posts/3` was 8-10% slower instead.

**Action Cable**, `zsh bench/cable/run.sh`: a chat over WebSockets, all on one stream, one process of each
server (Rails' `async` adapter reaches no further), the clients on the same machine. Load average 4-15:

| | connections | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|---:|
| broadcasts in a row, messages/s delivered | 1,000 | 320,194 | 55,723 | 54,855 |
| | 5,000 | 138,372-165,706 | 51,705 | 52,084 |
| one broadcast reaches everyone, ms | 1,000 | 19.3 | 33.4 | 32.0 |
| | 5,000 | 55-57 | 109.1 | 114.9 |
| actions called and answered, 50 clients, /s | 1,000 | 49,944 | 18,103 | 17,765 |
| memory for an idle connection, KB | 5,000 | 20.2-23.5 | 22.8-24.4 | 25.5-27.3 |
| memory of the server, MB | 1 | 114-117 | 44-45 | 90 |
| | 5,000 | 246-263 | 156 | 214-219 |
| the same after all of the above | 5,000 | 412 | 316-317 | 340-364 |
| idle, % of a core | 1,000 | 1.1-1.2 | 1.3 | 1.3 |
| | 5,000 | 3.5-3.9 | 3.3 | 3.2 |

(RuBEAM at 5,000: three runs or more, and one for the memory at the end; its idle and memory rows are newer than
the rest, load average 4-8.)

RuBEAM uses more than one core for that; a process of CRuby can't.

**Idle connections** get Action Cable's ping every 3 s from one process (`RuBEAM.Native.Heartbeat`), as Rails has
one thread go through all: it writes to their sockets, and the connections' own processes stay
hibernated. When each woke for its own, 5,000 took 33-47% of a core, and 24-30% once the VM's schedulers no longer spun
before they sleep (`+sbwt none +sbwtdcpu none +sbwtdio none`). What's left is the writes, 0.6-0.9% without
them, and they cost half as much a thousand at a time as fifty at a time. No Ruby runs for a ping, unless
the app has its own `beat` or `transmit`: then each process wakes for it. A server with no connections takes 0.1%.

**What a connection keeps.** Its process has 14 KB, mostly Rails' objects: the request and its env, the socket,
the connection, its channels. Three things made it 37 KB and more:

- A process woken by an event grew its heap, and kept it until it hibernated a second later. It
  now does after 100 ms. Its CPU cost doesn't show in requests: with each connection pausing
  200 ms between requests (so that 100 ms hibernates each time and 500 ms or 1 s never does),
  100 ms, 500 ms, 1 s and never took 1,238-1,336 µs of CPU a request at best, each within the
  others' noise (four alternated rounds, load average 5-6). Alone, hibernating and waking again
  costs about 10 µs a cycle for a process with a 415 KB working heap (495 vs 506 µs a cycle).
- The VM keeps a receive buffer for each socket, 9 KB. A WebSocket's is 1 KB.
- The state of a `RuBEAM::Holder` outlives its handle, as the BEAM can't collect it: each broadcast left its
  payload, each record an action loaded stayed. `Holder.sweep` forgets what the process no longer refers
  to, between events, once there's as much of it as of what stays, and once 3 s after an event (20-60 µs).

**The server** is Bandit; before, it was our own. Requests/s, the best of four alternated runs of 2 s each
(load average 10-17; the two servers' ranges overlap), and the slowest 1% over all four:

| | clients | our own | Bandit | p99, our own | p99, Bandit |
|---|---:|---:|---:|---:|---:|
| a bare response | 32 | 80,705 | 76,232 | 1.2-1.5 ms | 1.4-4.5 ms |
| | 256 | 85,856 | 79,864 | 12-16 ms | 11-17 ms |
| `/posts` | 32 | 9,621 | 9,352 | 7-13 ms | 7-14 ms |
| | 256 | 10,081 | 9,803 | 106-131 ms | 52-64 ms |

**Writing.** SQLite lets one connection write at a time. The others waited inside SQLite, each on one of
the VM's ten I/O threads, and with ten waiting the writer had none to commit on: with 40 connections, a
server that writes stopped until the timeouts. Writers now queue as processes (`SQLite.as_writer`), as
long as the connection's `timeout` (2 s if it has none), and get the same `database is locked` at its end. `BEGIN` and
`COMMIT` are one call each rather than prepared every time. An action that inserts a row, requests/s:

| clients | before, pool of 5 | now, 5 | now, 128 | Puma, 1 process of 5 threads |
|---:|---:|---:|---:|---:|
| 1 | 896 | 958 | 963 | 5,129 |
| 32 | 1,155 | 2,025 | 2,003 | 5,164 |

A record's INSERT has a direct path, as reads do (`__direct_insert`): its SQL follows from the table and the
names of the columns set, so Rails builds it once for each combination and only the values are bound after
that. `BEGIN`, `COMMIT` and `ROLLBACK` skip `QueryIntent` too. The events, their payload and the errors are
Rails' (`test/rails/ar_inserts.rb`). An insert without a primary key to return or without values, one
with prepared statements off, and any insert while query transformers or `db_warnings_action` are set go Rails' way.
In a new process, µs, over four alternated runs (load average 9-13; CRuby once, at the same load):

| | before | now | CRuby |
|---|---:|---:|---:|
| `create!` | 631-734 | 366-459 | 254 |
| `create!` in an open transaction | 356-368 | 222-230 | 133 |

SQLite's part is about 30 µs. The rest is validation, callbacks and the transaction's bookkeeping, with no
one cause.

A record's UPDATE and DELETE go the same way (`__direct_change`), and `update_all`, `delete_all` and SQL given
to `update` or `delete` skip `QueryIntent` (`test/rails/ar_updates.rb`). A model with a `default_scope` for all
queries goes Rails' way. An update also got faster by:

- **Asking only what was touched.** A save asks several times what changed. Rails makes an `Attribute` of every
  column for that, once; here the tracker's are copies, so they were made again each time. A column neither read
  nor assigned is as it was loaded, and isn't asked (`__touched_names`, `test/rails/ar_touched.rb`).
- **Times.** A stored time is parsed and written natively in the one form a database holds; other forms go the
  old way. Every page that shows a date reads them.
- **The writers' queue.** A free lock is taken and given back in an ETS table, and only a taken one goes through
  the process that keeps the queue. After a `BEGIN` or `COMMIT` SQLite isn't asked whether a transaction is open.

In a new process, µs, two alternated runs (load average 2-4):

| | before | now | CRuby | YJIT |
|---|---:|---:|---:|---:|
| update one JSON attribute, `save!` | 504-518 | 331-334 | 193 | 81 |
| `create!` of the same model | 422-426 | 382-383 | 227 | 99 |
| `save!` with no change | 90-92 | 69-71 | 39 | 15 |
| read a stored time | 11.9 | 1.6 | 0.6 | |
| a time as a bound value | 11.1 | 1.6 | 1.4 | |

About 35 µs of an update by a lone client is the VM waking a scheduler after each SQLite call, as schedulers
don't spin here (above). `ERL_ZFLAGS="+sbwt very_long +sbwtdio very_long"` takes it off, for the CPU it costs.

`insert_all` of one row took 24 ms and takes 0.22-0.4 (CRuby: 0.09). It passes `model.inheritance_column` to
a call that might have changed it by its name, so it was stored back through `inheritance_column=`, which
makes the model load its schema again. A class's writer is now called only when the value changed
(`Runtime.unchanged?`). The schema cache also forgot primary keys and indexes at once: `@h.fetch(k) { @h[k] = v }`
lost what the block wrote when some class's `fetch` changes its receiver (`Compiler.block_writes?`). And what
one process has read of the schema, the others now find (`SchemaCache.shared`).

## Queries and records

- **SQLite rows a chunk at a time.** Each exqlite call runs on a dirty scheduler (about 1.6 µs to
  switch), and stepping row by row cost more than the rows. A query of 10 rows: 160 → 68 µs.

- **The links of a chain are kept.** `where(status: x)` and `order(:id)` give the same predicate and ordering each
  time but for the value. The first call's are kept with the model's `find` statements, and later ones put the
  value in (`Relation#where`, `Shape.fill`). The relation is as Rails makes it, whoever reads it. Only for columns of
  the model's own table with one plain value (a number, text, a boolean, nil), and orders by name; associations,
  aliases, arrays, ranges and serialized columns go Rails' way (`test/rails/ar_chains.rb`). Two alternated runs, µs, load
  average 3:

  | | before | now | CRuby | YJIT |
  |---|---:|---:|---:|---:|
  | `where.where.order.limit`, built only | 66 | 30-31 | 23 | 10 |
  | the same with `to_a`, 3 rows | 159-164 | 126-127 | 109 | 39 |
  | `count` | 247-248 | 200-204 | 101 | 42 |
  | `exists?` | 249-250 | 205-208 | 102 | 43 |
  | `pluck` | 202-205 | 162-164 | 104 | 38 |
  | `author.notes.where.order.limit.to_a` | 500-501 | 455-462 | 118 | 43 |

  The last was mostly the association's own scope, built again for each query: see the next.

- **Associations: what a reflection remembers is kept.** A reflection works out its class, keys and inverse once and
  remembers them. As a value it forgot them with each copy, and `author.notes` made `Note` from "notes" with the
  inflector several times a call. The class keeps the reflection with those filled in when a record first uses the
  association (`shims/patches/active_record/reflection.after.rb`). It also took a fix in the compiler: in
  `_klass(class_name)`, what working out the argument changed in self was lost (`test/fixtures/arg_order.rb`).
  For an association with no scope of its own, extension, or default or current scope, the scope is kept with the
  model's `find` statements and the owner's key put in, and loading it doesn't build the scope at all; its records are
  built natively, as those of any other query are (`associations/association.after.rb`,
  `test/rails/ar_association_scopes.rb`). µs, the best of two runs of
  five rounds, the builds alternating (CRuby: one run), M1 Pro, load average 4-7:

  | | before | now | CRuby | YJIT |
  |---|---:|---:|---:|---:|
  | `author.notes` | 44 | 1.6 | 0.5 | 0.2 |
  | `author.notes.where(live: true)`, built | 302 | 25 | 17 | 6.6 |
  | `author.notes.where(live: true).order(:id).limit(3)`, built | 311 | 35 | 26 | 10 |
  | `author.notes.where(live: true).to_a`, 10 records | 517 | 168 | 124 | 43 |
  | `Author.find(1).notes.to_a`, 20 records | 1,424 | 240 | 215 | 73 |

- **SQL kept by Arel tree.** An Arel tree is a value here, and the SQL compiled from it follows
  from it, the adapter's class and whether statements are prepared. `QueryIntent#compile_arel!`
  (patch) looks it up in `RuBEAM::Native::Memo`, an ETS table keyed by value, before compiling.
  Only SQL without bound values is kept (`Post.find` has them, and Rails' own statement cache), and
  nothing with identity (a holder, a function) is stored. `Post.order(:id).to_a` 284 -> 246 us,
  `/posts` about 3.5% faster.

- **Queries kept by how they're written.** In `Post.where(id: x).order(:id).to_a` only `x` changes
  from run to run. The compiler (`RuBEAM.KeptQueries`) passes the values and, in a block, the chain
  to `__kept_query` (`shims/patches/active_record/querying.after.rb`), which keeps the statement in
  the model's own statement cache, as `Post.find` does: later runs bind the values and build no
  relation or Arel tree. It takes the application's chains on a constant that end in `to_a`,
  `first`, `exists?` or `count`, of `where(column: value)`, `order` by literal symbols, `limit` with a
  literal number (before `to_a`) and the model's scopes that take nothing and hold literals only
  (`scope :live, -> { where(live: true) }`). The chain
  runs as written when the SQL depends on more than the values: a default scope or `scoping`, a value
  that isn't a number, string, symbol or boolean (nil, an array, a range, a record), a key that isn't
  a column, encrypted attributes, or a model with its own `where`, `order`, `limit` or `all`. A gem
  that changes those methods on `ActiveRecord::Relation` isn't seen. Not yet: a relation loaded later
  (`@posts = Post.order(:id)`). `Post.where(id: 3).to_a` 213 → 155 µs, `Post.order(:id).to_a` 220 →
  176 µs, `/posts` 770 → 700 µs, each in a fresh process (load average 4-10). `Post.first` 146 → 81 µs,
  `Post.where(status: "draft")` with `.first` 182 → 89, `.exists?` 190 → 74 and `.count` 202 → 92, a
  scope's `.first` 188 → 90 (CRuby 77, 93, 78, 93 and 94, with YJIT 29-48; load average 5).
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
  `RuBEAM::Native::Arel` when statements are prepared and the visitor is SQLite's own: it walks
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

  It also writes SQL given with values, `where("votes > ? AND id IN (?)", 1, ids)` and with names, and
  the SQL of statements that aren't prepared, which `to_sql` always asks for: the native gives the text
  around each bind, Ruby quotes the values. `Post.all.to_sql` 68 → 47 µs, `where("x = ?", v)` run for one
  row 274 → 227 µs (CRuby 157, with YJIT 117; load average 13-26).

- **A relation's SQL kept by its shape.** `Post.where(author_id: 3).order(:id).limit(2)` differs from one
  run to the next in 3 and 2 only. `RuBEAM::Native::Shape` walks the relation's values, takes out what
  is sent as a bind and looks the rest up: a hit gives the SQL and its values, and no Arel tree is built
  (`shims/patches/active_record/relation.after.rb`). It works for scopes, associations and queries inside
  gems, whatever built them. Rails builds each shape's first query, and it's kept only if every value
  taken out is one bind of its SQL, so `nil` (`IS NULL`), a value too big for its column and the like
  stay with Rails. So do `select`, `group`, `from`, arrays (`IN`), eager loading, and joins of an
  association that has a scope. `where.order.limit` run for one row 176 → 143 µs, `.first` 188 → 152,
  `where("x = ?", v)` 243 → 216 (CRuby 90, 91 and 159; load average 6). Building the chain is 45 of the
  143 µs that are left.

- **JSON of core values natively.** A JSON column's Hash was copied by `as_json` and again by `jsonify`
  before it was written, 4.2 µs for two short strings. A value that is all Hashes, Arrays, Strings,
  numbers, booleans and nil is checked, written and escaped in one call
  (`shims/patches/active_support/json/encoding.after.rb`); one with any other object goes Rails' way.
  Serializing the Hash 4.2 → 0.76 µs (CRuby 0.26), `ActiveSupport::JSON.encode` 3.3 → 0.9 µs, writing a
  JSON attribute and reading it back 8.3 → 4.3 µs (CRuby 1.8; load average 13-26).

- **Records built from a template.** A record a query loads differs from the others of its class
  only in `@attributes`: everything `init_with_attributes` sets besides comes from the class.
  `instantiate_instance_of` (patch) builds the first one as Rails does, keeps its state as the
  class's template (`RuBEAM::Native::Record`, in `persistent_term`), and builds the rest as the
  template with their own attributes: one map write instead of eleven `init_internals` levels and
  two callback runs (4 µs a record). The template's key is what that state depends on (the primary
  key, strict loading); a model with `after_find` or `after_initialize` callbacks, or a block, goes
  Rails' way. A model whose own `init_internals` reads its attributes isn't seen. Loading 10 rows
  53 → 27 µs, one row 13.4 → 8.6 µs.

  What was left per record was per class, done again for each row: the callback checks, the
  template's key, the attribute builder, the attribute set's `initialize`. `_load_from_sql`
  (patch in `active_record/querying.after.rb`) now does those once a load. With no block, no
  inheritance column and no find or initialize callbacks, it builds the first row's attribute set
  in Ruby. `Native.Record.build_rows` then makes every record from the template and a copy of that
  set, each holding its own row (a result's rows all have the same width). Loading 10 rows
  38-40 → 12.5-13 µs (CRuby 20); in `phases.rb`, `Post.order(:id).to_a` 135-138 → 114-117 µs,
  rendering the index with its posts loaded 390-410 → 351-358, `/posts` 565-571 → 526-556,
  `/posts/3` 462-479 → 446-458 (load average 4.7-14). `test/rails/ar_loading.rb` loads every
  shape of result: columns reordered, missing or extra, STI, `after_find`, strict loading.

- **Attributes read natively.** A generated reader (`def title = _read_attribute_at!(1)`) reads
  its slot through `RuBEAM.Native.Record.value_at` (patch in
  `active_record/attribute_methods/read.after.rb`). Rails casts the row's value on the first read
  and caches it in the attribute set. Under value semantics, that cache write changes the set,
  which then went back into the record. For integer, string, float and boolean columns (types
  matched by exact class, whose cast from the database the native copies), the value is cast
  each time and nothing changes. Any other type, a set with attributes already built (after a
  write), or a slot the row lacks goes through Rails. A first read 1.7 → 0.8 µs. A read by name
  (`_read_attribute`: `id`, `record[:title]`, `to_param`) finds the slot in the set's indexes and
  reads it the same way (`Native.Record.value_named`): `post.id` 538 → 294 ns (CRuby 198).
  A reader Rails defines at run time isn't a function of the class's module: the call goes
  through the VM's undefined-function handler (85 ns alone) and the method cache.

- **Readers from the schema cache.** With a schema cache, a model's readers are compiled into its
  class (`RuBEAM.SchemaReaders`, see [rails.md](rails.md#activerecord-on-sqlite)), so
  `post.title` calls `C_Post.rb_title` directly. What a read needs besides the record (the column's
  slot and how its type casts) is worked out once, when the boot registers the columns
  (`Native.Record.column`): a read is the record's state, two list steps and a type check. In a loop,
  in a fresh thread, a read costs 130-160 ns besides the loop's own (`main`: 440-520; looking the
  slot, the types and the class's name up on each read: 260-310; CRuby 74, with YJIT 19),
  alternating builds three times, load average 5. A `/posts` request makes about 80 reads, so at most 25 µs of it can
  be saved, within the noise of a request: `/posts` and `/posts/3` showed no difference between
  `main` and this. The bench app
  has a schema cache (`bench/rails/db/schema_cache.yml`; `NO_SCHEMA_CACHE=1` for a build that
  can't read it).

- **`when SomeClass` is is_a?.** `case value when Type::Binary::Data` on a class with no `===`
  of its own (`Runtime.case_eq`) is the builtin's `is_a?` after one cached lookup, not a call
  that also looked for a class-level `method_missing` and dispatched through the builtins. That
  was 6 a query, in `type_cast` and `serialize`.

- **A query in one native call.** Rails' SQLite adapter ran a statement in about eight NIF calls,
  each on a dirty scheduler: `total_changes` before and after (two each), `reset!`, a step per
  chunk, and Ruby around each. `perform_query` (patch) hands the prepared statement and its binds
  to `RuBEAM.Native.SQLite.run`, which resets, binds, steps every row and counts changed rows in
  two calls for a SELECT (which can't change rows here: a connection can't call Ruby functions).
  Batches, and binds it doesn't take (a `SQLite3::Blob`, named binds), run Rails' code.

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
  prepared its own. The patch keeps one Hash (a RuBEAM program can't fork). With the native
  call, `Post.find(3)` 144 → 115 µs and `select_all` 104 → 78 µs in fresh threads (CRuby: 51 and
  35). The pool hands out its five connections in turn, so each prepares its own statements once.

## Views and tags

- **I18n's translations loaded once.** `I18n.backend` lives in a class variable, and
  `init_translations` stored the loaded translations on a copy of it, so every lookup parsed the
  locale YAML files again: 5.9 ms an `I18n.t`. The backend is now a holder, published to every
  process once loaded, and again when translations are stored after that (stored at boot, as
  initializers do; each publish makes the VM scan every process). `I18n.t` 5.9 ms → 8 µs.
  `test/rails/i18n_basics.rb` looks translations up from threads as CRuby does.

- **HTML escaping natively.** `CGI.escapeHTML` (shims/cgi/escape.rb) was a `gsub` with a Hash,
  2.8 µs a call; it is `RuBEAM.Native.View.escape_html` for a string or a `SafeBuffer`.
  `ERB::Util.xml_name_escape` returns a plain ASCII name (letters, digits, `@ : _ - .`) after a
  native check instead of its Unicode regexp. `:sym == x` compiles to plain equality
  (`Symbol#==` is sealed), not a dispatch. `/posts` 969 → 943 µs (best of three alternating
  rounds).

- **Tag attributes natively.** The escape is one pass over the binary that returns the string
  itself when nothing needs escaping (1.4 → 0.18 µs). `TagBuilder#tag_options`
  (shims/patches/action_view/helpers/tag_helper.after.rb) writes a tag's attributes in one
  native call (`RuBEAM.Native.View.tag_options`) when the keys are symbols or strings and the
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
  `RuBEAM.Native.I18nFallbacks`): an object holds an id, and its mappings, defaults and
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
- **A template writes to the buffer it's given.** Rails' templates read `@output_buffer` for each piece of text,
  and the view keeps its state in the process dictionary: 14 reads of 30-40 ns in a small partial. The same buffer
  is the template method's argument, so it's used instead, except in a block (`with_output_buffer` may run it
  with another). The check of a tag's name is a byte scan, not a regexp. A row of a rendered collection
  3.8 → 3.4 µs (CRuby with YJIT: 2.4), in two alternated rounds at load average 3-4.

## Requests, events and logging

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

- **Who hears an event, kept.** Before each event, `Fanout#groups_for(name)` asks every
  silenceable subscriber whether it's silenced, and the structured subscribers whether the event
  reporter would take what they'd emit (`emitting?`: each reporter subscriber's filter, its log
  level, the logger's `debug?`): ~10 µs an event, an instrumented query 11.2 µs against CRuby's
  1.6. The answer is now kept by event name (`shims/patches/active_support/notifications/fanout.after.rb`,
  `RuBEAM.Native.Notify`) with a version number, an atomics counter every process reads. Every
  write that changes something for every process bumps it: class-level state, constants and
  published holders are written to persistent_term only there, and a logger's level, a subscriber
  list or a log subscriber's levels live in them. What a process has alone is never read from or
  kept in the cache while it lasts: a logger's local level (`silence`, `log_at`, `with_level`),
  `EventReporter#with_debug`, EXPLAIN collecting. An answer that asked an `if:` condition of a log
  level is worked out each time. An instrumented query takes 4.9 µs, a template's event 2.2 (12.1);
  `/posts` 560-567 → 508-515 µs, `/posts/3` 459-471 → 411-424, an action rendering plain text
  189-197 → 161-170 (load average 3.5-15, two runs). `test/rails/ar_event_settings.rb` changes
  each setting between queries. Only Rails' own subscribers are trusted this way: when a
  subscriber of the app's own has a `silenced?`, which may read anything, the answer for its
  events is worked out each time, as before.
- **Controller config inherits live.** A controller class's config is an InheritableOptions over
  its superclass's. In Ruby the parent is that object; here it was a copy made with the subclass,
  so a setting made on `ActionController::Base` later (a logger, `config.x = v`) never reached
  controllers already loaded. The options now keep the parent's class and read its config as it
  is (`shims/patches/abstract_controller/base.after.rb`, `active_support/ordered_options.after.rb`).
  And `config.x = v` was lost on any InheritableOptions with a parent: its Hash has a default
  proc, which the runtime didn't count as a Hash, so `x=` went to `method_missing` as a read
  (`test/rails/controller_config.rb`). A config read costs 1.8 µs against CRuby's 0.16 (each
  level a Hash miss and a block); an action makes two.

- **Where a request's time goes.** `bench/rails/phases.rb` times each piece alone, each in a fresh
  process (µs, best of 3×300; CRuby with YJIT on the same file):

  | | RuBEAM | CRuby |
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

- **`IsolatedExecutionState` is the process's own state.** Rails' per-thread state (the
  connection's owner, the notifications registry, the handle stack) was one Hash in the process
  dictionary: each write built a new Hash and stored it back. Each key is now an entry of its own
  (`RuBEAM.Native.ExecutionState`, through `__native__`); `key?` answers nil before the first
  write, as Ruby's does before it makes the Hash. Reductions: `select_all` 7,545 → 7,237,
  `/posts/3` 36,741 → 36,405, `/posts` 53,086 → 52,544 (about 1%). `Fanout#start` pushed its handle
  onto the stack there through a local, a change to a copy: `Instrumenter#finish` popped nil. It
  stores the stack back (`test/rails/execution_state.rb`).

- **No body, no body parsing.** A GET or HEAD with no body has no request parameters, but Rails
  found that out by having Rack parse the empty form, building parameters from no pairs and
  looking up the action's `param_encoding`. shims/patches/action_dispatch/http/request.after.rb
  gives such a request the empty Hash directly (Rack's own `rack.request.form_*` keys aren't set
  for it): `request_parameters` 12 → 2 µs. With the `respond_to?` change, `/posts` 737 → 709 µs
  and `/posts/3` 545 → 527 µs.

- **A log file belongs to a process of its own.** A file closes when the process that opened it ends,
  and each request is a process, so `Logger.new(path)` keeps its file in one that lasts
  (`RuBEAM.Native.LogFile`, `shims/patches/logger/log_device.rb`). Every copy of the logger writes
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

## Calls and method lookup

- **Reads of a Hash or Array where some `[]` may mutate.** About 40 of Rails' `[]` methods count
  as mutating (several memoize, and the analysis goes by name), so every `h[k]` went through the
  mutating protocol. Where the receiver is a plain Hash or Array, `[]`, `size`, `key?` and `empty?`
  are now read inline.

- **Storing back only what changed**, which also fixed `Notifications.instrument` rebuilding its
  subscription snapshot on every call (6.8 → 1.3 µs).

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

- **What a call is known to need, decided when compiling.** Counted exactly, an empty action
  (`head :ok`) ran 1,236 compiled Ruby functions and 5,100 runtime functions: the runtime calls,
  not the Ruby code, were the time. Several layers did at run time what the compiler knows:
  - the name's atom is passed to `RT.call`/`RT.core_call` too (not only `obj_value_mcall`);
    later also from the sites still passing only the string: a call on self that isn't an
    object of a compiled class, `x[k] ||= v` and `x.a ||= v`, an attribute's `&&=`/`+=`, a
    Regexp's `match?` on a non-String, and a String or Hash subclass's call into the builtin
    (`super`, a method that may mutate), which now turns the name into an atom once instead of
    twice. That was 123 conversions (~30 ns each) on route + controller alone, and the views
    make more: `/posts` 448–450 → 425–427 µs, `/posts/3` 380–384 → 361–367 µs, the index without
    its layout 263–266 → 246–248 µs (`phases.rb`, best of 8×1000, four alternated rounds, load
    average 2–7);
    and the names turned into atoms most (`[]`, `[]=`, `to_s`, `==`, `frozen?` and about 40
    more, counted on `/posts` and the index's render) are matched as binaries before the atom
    table is asked: 30 → 9 ns a conversion, ~170 a page request (2–4 µs, within `phases.rb`'s
    noise);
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

- **Dispatch sites, counted.** `RUBEAM_PROFILE_SITES` counts the runtime's dispatches from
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

- **A block knows its parameters; an `attr_accessor` writer is a function.** A compiled block is
  a bare function, so `Proc#arity` was -1 and `#parameters` didn't exist: Rails, which picks a
  notification subscriber's kind by them, gave `subscribe(name) { |event| … }` the event's name, not
  the Event. The block's function now has a second clause: called with `:__rubeam_params__`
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

- **A receiver read through a reader goes back only when it changed.** `klass._find_callbacks.empty?`:
  some class's `empty?` changes its receiver (a `Relation` loads its records), so the call returns
  the chain, and it was written back through `_find_callbacks=` every time, 2.5 µs. The receiver is
  kept and compared first. With the templates: `/posts` 1097 → 1002 µs, `/posts/3` 664 → 618 µs
  (best of three alternating rounds).

- **Methods made at run time resolved once for every process.** A call on an object to a method
  its class's module lacks (Rails' `*_values` accessors, attribute readers) goes through
  `$handle_undefined_function`. What that finds was kept in each process's dictionary, and a
  request's process found its 39 again (0.7 µs each). Each one is now kept in `persistent_term`
  when first found. A key is never rewritten; one made stale by a method defined later goes back
  to the per-process copy. With the native reads: `/posts` 1009 → 970 µs, `/posts/3` 618 → 606 µs
  (best of three alternating rounds).

- **`send` to a compiled method.** `obj.public_send(m, …)` looked `send` up as a method of
  the program's, then as `method_missing`, then as a builtin, before looking up `m`, and
  then built the function's name with `String.to_atom` and looked it up again. Now an
  object's `send` goes to the named method, and a compiled method, once found, is kept per
  process (it can't be replaced at run time). 430 → 115 ns (CRuby: 68–113); the bench app's
  partial row 10.3 → 8.4 µs.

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
  (`area(scale: 2)`) calls it with each value, or `:__rubeam_nokw__` for an optional keyword it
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
  classes holds for every request. `RUBEAM_STRICT=0` turns it off.

- **The process dictionary through the VM's own calls.** Elixir's `Process.get/1` calls
  `Process.get/2`, which calls `:erlang.get/1`; `put` and `delete` wrap theirs too. The runtime
  uses `RuBEAM.PD`, macros that expand to the VM's call with Elixir's answers, and generated code
  has its `Process` calls rewritten the same way (`Compiler.pd_inline`). 10% fewer reductions per
  request, and no measurable change in time: the wrappers were cheap calls.

- **Core methods on objects skip the method cache.** A call whose compiled clauses (one per class
  with a method of that name) don't match, or of a name no compiled method has, found the builtin
  only after a method-cache lookup, for methods defined at run time. Every such definition passes
  `RT.put_dyn`, which keeps the set of their names: a name not in it goes to the builtin directly
  (`RT.static_rest`, `RT.core_call`). `x.nil?` 163 → 100 ns, `Process.clock_gettime` likewise;
  0.5–0.7% fewer reductions per request. Class methods' and `attr_writer`s' names, which the
  clauses don't cover, keep the lookup.

- **The method cache's snapshot first.** A request makes about 100 lookups that only the class
  table answers (a Hash subclass's own `default`, `method_missing` checks, `frozen?` or
  `object_id` on an object, `.new` and `.name` on a class), about 60 different ones on `/posts`.
  Each asked the process's own copy before the snapshot every process shares, and a request's
  new process nearly always missed there: hashing a key of two class and method names cost
  about 60 ns of a 310 ns lookup. The snapshot comes first now (310 → 240 ns, timed in the app),
  and a Hash subclass's `default` is called as found instead of looked up again to call it.
  `/posts` 505–515 → 487–494 µs, `/posts/3` 423–434 → 413–418 µs (`phases.rb`, best of
  8×1000, four alternated rounds, load average 4–11). What's left of a lookup is the snapshot's
  map itself: about 80 ns even with atom keys, so fewer lookups is what would save more.
  The snapshot also carries the version's counters, so a lookup it answers reads one persistent
  term instead of two (90–98 → 72–80 ns a lookup in a fresh process, a loop of 40 keys, load
  average 4.8; ~120 lookups on `/posts`, about 2 µs).

- **`blank?`/`present?` lowered** for core values. A Relation's `blank?` loads its records, so the
  name mutates and every `x.blank?` went through the protocol: 4% fewer reductions and 2–3% less
  time for `/posts`.

- **Instance variable types** ([how](compiler.md#instance-variable-types)): a call on an ivar that every
  class it can hold reads compiles to a direct call. 2.6% fewer reductions for `/posts`; most of
  Rails' ivars are set from parameters, which aren't typed yet.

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
- **Holder ivar reads, one call.** A compiled ivar read that misses the object's own map calls
  `Holder.miss`, which now reads the process dictionary itself instead of through `state_of`:
  34 → 31 ns a read (a fresh process with 300 other keys, load average 3–4). `/posts` makes ~350,
  about 1 µs, too little for request timing to show (`/posts` 451–466 µs before, 449–459 after).
  Inlining the whole read into compiled code was 30 ns, but made the bench app's code 1.6% bigger.
- **Sentinels first.** `v == :__missing__` dispatches `==` on whatever `v` is: an Array, a
  Template. `:__missing__ == v` has a Symbol receiver, which compiles to `:erlang.==`. The
  shims' `Concurrent::Map` compared each value it read this way: its `[]` was the busiest
  dynamic dispatch site in `/posts` (19 a request, `RUBEAM_PROFILE_SITES`). Turned around there
  and in the ActiveRecord patches: `/posts/3` 391-402 -> 376-388 µs, `/posts` unchanged
  (load average 4-7).
- **Names ActiveSupport gives one core class.** It adds `String#first`, so every `x.first` whose class isn't known
  at compile time took a slower route, arrays' too: from the name's string to a function on each call. Now only a
  class that has the method takes it. A class held in a variable keeps, once looked up, its constructor or that a
  name is a builtin. `html_safe` copies an empty `SafeBuffer`. In ns, with CRuby's (YJIT) after: `Array#first`
  174 → 82 (29), `Symbol#name` 184 → 85 (31), `klass.name` 314 → 150 (33), `klass.new` 378 → 218 (65),
  `html_safe` 397 → 190 (94). `/posts` 455–457 → 442–448 µs, load average 4.

## Characters as codepoints

String methods that went by grapheme (Elixir's `String.graphemes`, `String.reverse`,
`String.pad_*`, `String.slice` with a range) gave other answers than Ruby on combining marks and
emoji, and were slow: `String.graphemes` takes 6 µs for a line of 46 characters. They walk
codepoints now (`RuBEAM.Str`):

- **Characters by pattern matching**, one-byte strings taken from a tuple of literals: `chars`
  allocates only its list.
- **UTF-8 checked in C**: `:unicode.characters_to_binary` takes 49 ns where `String.valid?` takes
  168 for that line, and agrees with it on surrogates, overlong forms and cut sequences.
- **Offsets by walking bytes** that aren't continuation bytes, in clauses that all match a binary:
  the match context is kept from one byte to the next (17 → 4 ns a byte). `s[i, n]` and `s[i..]`
  cut the string at those offsets instead of taking it apart into a charlist; `s[i..]` doesn't
  need the length.
- **Character sets** (`count`, `delete`, `squeeze`, `strip("x")`) are parsed once a call, not once
  a character.

Each operation on that line (some letters not ASCII where it says utf8), ns, the two builds
alternated, load average 2.3-4.6:

| | before | after | YJIT |
|---|---:|---:|---:|
| `chars` | 1,320 | 216 | 1,853 |
| `each_char` | 1,567 | 453 | 2,326 |
| `reverse` | 1,127 | 254 | 63 |
| `strip` | 128-137 | 117-119 | 182 |
| `ljust` utf8 | 1,016 | 378-413 | 86 |
| `center` | 844 | 240-274 | 117 |
| `[1..]` utf8 | 99 | 71 | 135 |
| `[2...-2]` | 1,185 | 139 | 77 |
| `chop` | 1,173 | 70 | 69 |
| `count` | 5,547 | 946-1,048 | 148 |
| `delete` | 6,036 | 1,370-1,467 | 196 |
| `squeeze` | 3,167 | 470 | 101 |
| `swapcase` | 4,737 | 730 | 393 |
| `rindex` | 2,648 | 409 | 100 |
| `partition` | 922 | 403 | 177 |
| `slice!` | 830 | 300-319 | 154 |

`count` and `delete` read the string in place, and test an ASCII character against a mask of
the sets (three words of 43 bits, small integers: 128 bits would be a bignum, and building one took
300 ns a call against 70). Checking a character by walking the sets' ranges had taken 18 ns.
`delete` builds nothing until the first character it removes, then appends what it keeps to a
binary that grows in place; a helper between two clauses of its loop had lost the match context, a
sub-binary for every character. Same line, alternated, load average 4.5-6.6:

| | before | after | YJIT |
|---|---:|---:|---:|
| `count("aeiou")` | 960-966 | 395-402 | 148 |
| `delete("aeiou")` | 1,398-1,429 | 803-845 | 196 |

About 300 ns of each is the call itself; `delete`, a name that mutates elsewhere, also tries
`Builtins.mutate` first (70 ns).
## Core methods on large data

Found with the Duel suite (`bench/duel`), whose `strings` and `collections` were 4.3 and 2.3 times
YJIT's CPU time once startup was taken off. Each step alone, load average 4-6:

- **Lists are built in reverse.** `Array#map`, `flat_map`, `select`/`filter`, `reject` and
  `filter_map` with a block used `Enum`, whose `:lists.map` builds on the stack: a block over
  2,000,000 elements left that many frames, and every minor collection on the way scanned them
  all. `xs.map { |x| x * 3 }` took 482 ms in a process whose heap was still small, 57 ms in one
  whose heap had grown; now 65 ms either way (YJIT 62). A large default heap (`+hms`) hid it too.
  Building in reverse and turning the list round once (`Builtins.lmap`) is never slower: 21 against
  27 ns an element at 5 elements, 16 against 34 at 1,000.
- **`split` on whitespace is a byte loop.** `split`, `split(nil)` and `split(" ")` were
  `String.split/1` (6.5 µs for `"alpha beta 7"`) or two regexes (2.5 µs); now 0.2 µs (YJIT
  0.3). `lines.flat_map { |l| l.split(" ") }` over 200,000 lines 570 → 61 ms (YJIT 76). It splits
  on ASCII whitespace alone, as Ruby does: `String.split/1` split on U+3000 and no-break spaces
  too. `split(nil, limit)` raised, and a positive limit that wasn't reached dropped the empty
  field after trailing whitespace.
- **`tally` counts in the process dictionary**, under a key of its own call: a small map with
  string keys copies its values at every write. 600,000 strings into 21 keys 105 → 46-55 ms (YJIT
  29). An element that may have an `eql?` of its own (an object, an array) sends it back to the
  map, which counts such elements as one.

The whole programs under Duel, CPU time a process (load average 4-5): `collections` 1,375 → 851 ms
(YJIT 385), `strings` 1,619 → 761 ms (YJIT 267). Less the 470 ms an empty program takes to start,
that's 381 and 291 ms: about YJIT's.

## Startup

An empty program took 0.38 s (0.45 s of CPU, 119 MB): every small benchmark paid it, and it was
most of the gap to YJIT on `fib` and `weakness_push` (bench/duel). A bare `erl` that halts takes
0.12 s. What was on top:

| | before | after |
|---|---:|---:|
| the VM to `CLI.main` | 172-190 ms | 121-127 ms |
| the cache key | 142 ms | 10 ms |
| `CLI.main` to its end | ~150 ms | ~45 ms |
| empty program, wall | 0.38 s | 0.20-0.21 s |
| its peak RSS | 119 MB | 96-99 MB |

- **The build's id came from each module's md5**, which loaded all of them (89 of RuBEAM's)
  from the escript. Running as an escript, it is the zip's central directory instead (each file's
  name, CRC and size: the same code is the same build). `mix test` keeps the md5s.
- **The escript started 21 applications** before `main`: Bandit, Plug, `ssl`, `public_key`,
  `asn1`, exqlite, db_connection… (`app: nil` in mix.exs). Logger starts in `main`, the server
  starts Bandit and the pool db_connection when they're used.
- **No crypto NIF on the way**: the key, the build id and the sources' change check use the VM's
  `md5` (loading crypto took 9 ms). Shims are compared with the build's only under
  `RUBEAM_SHIMS` (4.6 ms: their module is large).

## The VM's tables

The BEAM has fixed limits: a million atoms (never freed: past the limit the VM stops), a million
processes, a million ports. `RUBEAM_TIME=1` prints each with what's in use. The bench app served
(`/posts`, `/posts/3`, `/posts/new` under wrk, 64 connections), warm, load average 9:

| | ready | after load | limit |
|---|---:|---:|---:|
| atoms | 50,874 | 53,387, then no more | 1,048,576 |
| processes | 594 | ~720 under load, 595 after | 1,048,576 |
| ports | 2 | 66 under load | 1,048,576 |
| ETS tables | 225 | 225 | none |
| persistent terms | 2,468 | 2,907 (the first requests) | none |
| modules | 691 | 775 (loaded as first used) | none |

A cold compile leaves 120,000 atoms. Of the idle processes, 300 are Bandit's acceptors and their
supervisors (100 acceptors, Thousand Island's default; ~2.3 MB), 160 the connection pool's slots
(16 a scheduler, RuBEAM.Native.Pool; 0.5 MB with their ETS tables, which are 160 of the 225).
The Action Cable registry is 20 ETS tables and 1.2 MB, started though the app has no WebSockets.
10 acceptors instead of 100 made no difference with a connection a request (10,150-10,520 against
9,960-10,770 req/s) and 1-3% fewer requests/s kept alive, for ~2 MB: not taken.

**Names from outside.** What a program does with a name it gets at run time must not last: a
request asking `instance_variable_get(params[:x])` made an atom for each new name, 5,000 for 5,000
(a million crashes the server). A name that is no atom can't be an ivar that was ever set, so these
answer without making one (`Values.existing_atom`). `respond_to?`, `send`, `public_send`,
`method_defined?` kept a row in the method cache for each name they didn't find (20,000 names: 4-8 MB
of ETS, up to its 100,000 rows, the table republished each half second meanwhile). A miss for a
name that is no atom anywhere is now kept only until 5,000 of them are (1 MB): a program's own
such names are far fewer (`superclass=`, `title_was`; not keeping them at all cost /posts 3%).
`test/fixtures/names_from_outside.rb` and a test that 5,000 names make no atoms.

## Next

Types for parameters and method results, so that more ivars type.

Measured and not worth doing (December 2026, load average 2–4):

- **Typing more receivers of mutating names.** A call by a name some class mutates through, on a
  core receiver the compiler can't type (a method's result, a local), goes through
  `RT.obj_value_mcall`: about 12 ns more a call than the plain path, and `/posts` makes ~140 of
  them that change nothing (another ~45 really mutate). Tuples between compiled methods cost
  2–4 ns a call. Together about 2–3 µs of a 490 µs request.
- **Inlining holder ivar reads.** `Holder.miss` → `state_of` is ~34 ns, an inlined
  `:erlang.get` and match ~30: the dictionary lookup is the cost. `/posts` reads ~350, so ~1.3 µs.

## Small benchmarks against YJIT

`bench/run.sh` (needs `hyperfine`). Apple M1 Pro, OTP 28 with JIT, Ruby 4.0.10. Every benchmark
is valid Ruby, and its output is checked to be identical to CRuby's before timing.

In-program time in seconds (median of 5; excludes VM boot and compilation):

| benchmark       | ruby --yjit | ruby  | rubeam | rubeam --interp |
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
- **Startup.** `./rubeam` takes ~290 ms for an empty program: ~190 ms of BEAM boot, the rest
  mostly loading the Elixir compiler. Ruby takes ~110 ms. Wall-clock results are in
  `bench/results/`. On short programs startup dominates, which matters for scripts and not
  for servers.
