# Performance

How fast RuBEAM is against CRuby with YJIT, what makes it so, and what was tried and didn't help. How to measure is in
[AGENTS.md](../AGENTS.md).

- [The numbers](#the-numbers)
- [Against Puma and Falcon](#against-puma-and-falcon)
- [The server](#the-server)
- [Queries and records](#queries-and-records)
- [Views and tags](#views-and-tags)
- [Requests, events and logging](#requests-events-and-logging)
- [Calls and method lookup](#calls-and-method-lookup)
- [Core methods](#core-methods)
- [Startup](#startup)
- [The VM's tables](#the-vms-tables)
- [Where a request's time goes](#where-a-requests-time-goes)
- [Tried, and not worth doing](#tried-and-not-worth-doing)
- [Small benchmarks against YJIT](#small-benchmarks-against-yjit)

A time is from the day its part was written, on an Apple M1 Pro or M1 Max, so two of them don't always compare. The
before and after of each change is in the commit that made it, and in this page as it was until 2026-12-29
(`git show 5e057a0:docs/performance.md`).

## The numbers

`bench/rails/` is a small HTML app: a layout, a list of 10 posts with a partial per row, and one post, from routes
through ActionController::Base and ERB to ActiveRecord on SQLite. `bench/rails/request.sh` times one request, each in a
fresh process as the server runs them. `bench/rails/load.sh` serves it and loads it with `wrk` (`BIN=ruby` for CRuby
with YJIT under Falcon). Both return the same bytes. Apple M1 Max, 2026-12-29:

| | RuBEAM | CRuby 4.1 YJIT |
|---|---:|---:|
| `/posts`, one request | 0.17 ms | 0.16 ms |
| `/posts/3`, one request | 0.14 ms | 0.11 ms |
| `/posts`, 32 connections | 27,400 requests/s | 17,300 requests/s (Falcon, 8 processes) |
| `/posts/3`, 32 connections | 29,700 requests/s | 20,300 requests/s |

A request takes 1.1-1.2× as long here as on YJIT (load average 6-9, medians of three runs, each the best of 12 rounds of
1,000 requests; RuBEAM's rounds vary more, 0.17-0.20 ms for `/posts` once warm). A loaded server answers more of them:
RuBEAM is one process that shares its work between the cores, and a request on CRuby costs more CPU with every process
added ([below](#by-the-number-of-cores)).

## Against Puma and Falcon

`zsh bench/rails/servers.sh` serves the same app from RuBEAM's server, Puma 8.2.1 and Falcon 0.58 (CRuby 4.1.0 with
YJIT, 8 processes each, Puma with 3 threads a process) and loads each with `wrk`. Requests/s, with the 99th percentile
of the latency in brackets; medians of three rounds of 3 s a cell, the servers in another order each time, each warmed
up with as many connections but the "first" one. Apple M1 Max (8 fast cores and 2 slow), OTP 29, 2026-12-29 (0a0bdac),
load average 6-10, the bench's own included, `kern.ipc.somaxconn` at 1024:

| | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| `/posts`, 1 connection | 3,204 | 3,027 | 3,139 |
| `/posts`, 32 connections | 27,437 (3 ms) | 16,679 (4 ms) | 17,260 (3 ms) |
| `/posts`, 256 connections, first load | 25,676 (25 ms) | 17,474 (37 ms) | 17,893 (84 ms)\* |
| `/posts`, 256 connections | 27,410 (14 ms) | 17,295 (26 ms) | 18,071 (21 ms) |
| `/posts/3`, 1 connection | 4,227 | 3,550 | 4,250 |
| `/posts/3`, 32 connections | 29,687 (2 ms) | 19,192 (4 ms) | 20,262 (3 ms) |
| `/posts/3`, 256 connections | 29,473 (14 ms) | 20,445 (22 ms) | 21,024 (19 ms)\* |
| ten queries, 1 connection | 2,562 | 2,574 | 2,741 |
| ten queries, 32 connections | 17,551 (4 ms) | 15,317 (4 ms) | 16,030 (3 ms) |
| ten queries, 256 connections | 17,239 (32 ms) | 16,197 (31 ms) | 17,482 (35 ms)\* |
| about 1.2 ms of computing, 1 connection | 934 | 814 | 825 |
| about 1.2 ms of computing, 32 connections | 6,918 (10 ms) | 6,491 (9 ms) | 6,793 (6 ms) |
| about 1.2 ms of computing, 256 connections | 6,611 (64 ms) | 6,461 (189 ms) | 6,293 (382 ms)\* |
| 50 ms of waiting, 32 connections | 586 (58 ms) | 407 (123 ms) | 587 (59 ms) |
| 50 ms of waiting, 256 connections | 4,874 (59 ms) | 406 (695 ms) | 4,795 (60 ms) |
| `/posts`, 32, while 2 others compute | 23,057 (3 ms) | 14,043 (5 ms) | 14,543 (3 ms) |
| `/posts`, 32, while 8 others compute | 19,721 (5 ms) | 3,729 (22 ms)† | 4,095 (23 ms) |
| most memory, `/posts`, `/posts/3` and ten queries | 337 MB | 722 MB | 782 MB |
| most memory in the whole run | 630 MB | 824 MB | 979 MB |
| memory after the load | 321 MB | 824 MB | 979 MB |

\* Falcon closed connections in some rounds: wrk counted 1-3,400 read errors a measurement on the pages and
9,000-13,100 on computing. † 2,324, 3,729 and 6,592 in the three rounds.

- **Plain pages:** RuBEAM answers 1.4-1.65 times as many requests as either with 32 and 256 connections. With one, it's
  level with Falcon and 1.05-1.2 times Puma.
- **Queries:** a page of ten queries, where RuBEAM was behind both before, is 1.1-1.15 times theirs with 32 connections and
  level with Falcon with 256. With one connection it's 0.93 of Falcon's.
- **Computing** (`/compute`, the same Ruby in every server): ahead by 13-15% alone and 2-7% with 32 or 256 connections.
  With 256 the others' slowest 1% wait 190-380 ms, RuBEAM's 64 ms, as the BEAM takes turns between all the requests on
  a core.
- **Against 5e057a0**, measured the same day: the two builds alternated, 32 connections, three times each. `/posts` takes
  328-334 µs of the server's CPU instead of 382-390, ten queries 461-465 instead of 625-634, computing 1,339-1,368
  instead of 1,571-1,573 (load average 4-13).
- **Waiting:** Puma is held by its threads, 24 at a time. RuBEAM and Falcon wait for all at once.
- **Computing beside pages:** `/busy` computes for 200 ms by the clock. Falcon runs a request until it waits, so 8 of
  them can hold all 8 of its processes. RuBEAM's pages carry on.
- **Memory** is the resident memory of all a server's processes added up, looked at twice a second. What forked
  processes share is counted in each, so Puma's and Falcon's true figures are lower.
  RuBEAM holds more than on 5e057a0 (309 MB on the pages, 508 in the whole run) because the VM now keeps 5 freed memory
  segments and not 0 ([why](#most-freed-memory)). With the same setting the two builds hold the same, and 5 answers
  10-12% more `/compute` requests with 256 connections (four alternated rounds, load average 9-17). The most in a run
  varies by 100-300 MB. The first of the three rounds held more all along, 384 MB at the start and 943 at most: not
  explained, and not seen again.
- **Database connections:** 16 a core for RuBEAM ([why](#database-connections)), 5 a process for the others.
- **On a Mac, raise `kern.ipc.somaxconn`** (128) before measuring 256 connections:
  `sudo sysctl kern.ipc.somaxconn=1024`, until the next restart. At 128 Puma dropped 1,400-2,200 connections a round.

### A Rails application with everything in it

The app above has only what its pages need. `APP=shop zsh bench/rails/servers.sh` serves `bench/rails/shop` instead: 183
routes, all of Rails' default middleware, a session in an encrypted cookie, filters, helpers, pages of up to 21 records
from three tables. Requests/s, with the 99th percentile of the latency in brackets; the mean of two rounds of 5 s a cell,
the servers in the opposite order in the second (they differ by about 4% at most). Apple M1 Max, 2027-01-02 (b7bbe2c), load
average 5-8, the bench's own included:

| 32 connections | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| `/shops`, a list | 12,203 (6 ms) | 13,042 (6 ms) | 13,434 (5 ms) |
| `/shops/2-shop-1`, a shop and its products | 5,571 (12 ms) | 6,530 (10 ms) | 6,667 (7 ms) |
| `/shops/2-shop-1/products/25`, one of them, with reviews | 6,679 (10 ms) | 7,694 (9 ms) | 7,818 (6 ms) |
| `/ja/guides`, translated | 8,725 (8 ms) | 8,188 (9 ms) | 8,657 (5 ms) |
| `/things7/3/parts/4`, plain text | 23,221 (4 ms) | 23,083 (3 ms) | 22,671 (2 ms) |
| `/admin/orders`, `head :ok` behind a filter | 23,718 (4 ms) | 27,035 (3 ms) | 26,583 (2 ms) |
| memory after the load | 297-335 MB | 958-964 MB | 996-1,009 MB |

| 1 connection | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| `/shops` | 1,591 | 2,670 | 2,633 |
| `/shops/2-shop-1` | 748 | 1,016 | 1,010 |
| `/shops/2-shop-1/products/25` | 868 | 1,330 | 1,312 |
| `/ja/guides` | 1,133 | 1,357 | 1,334 |
| `/things7/3/parts/4` | 2,655 | 5,286 | 5,130 |
| `/admin/orders` | 2,723 | 5,960 | 6,011 |

Here RuBEAM is behind: about level on two pages and 6-17% behind on the others under load, and at 45-85% of the others'
speed for one client at a time. Queries and views, which are compiled beforehand, are a smaller part of these pages than of the
small app's; Rails' own Ruby around them (middleware, callbacks, sessions, building links) is a larger one.

### By the number of cores

`zsh bench/rails/cores.sh`: n processes for Puma and Falcon, n schedulers for RuBEAM, 8 connections a core. Requests/s
with the CPU time of a request in brackets, means of two rounds, Apple M1 Max, 2026-12-27, load average 4-7. RuBEAM's
pages have got faster since:

| | cores | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|---:|
| `/posts` | 1 | 2,059 (0.46 ms) | 5,573 (0.18 ms) | 4,137 (0.24 ms) |
| | 2 | 3,915 (0.48 ms) | 6,880 (0.29 ms) | 6,871 (0.29 ms) |
| | 4 | 7,529 (0.50 ms) | 10,926 (0.36 ms) | 11,550 (0.34 ms) |
| | 6 | 10,506 (0.53 ms) | 13,844 (0.43 ms) | 14,832 (0.40 ms) |
| `/posts/3` | 1 | 2,432 (0.38 ms) | 7,349 (0.13 ms) | 5,112 (0.19 ms) |
| | 6 | 12,217 (0.46 ms) | 16,465 (0.36 ms) | 17,281 (0.34 ms) |
| `/compute` | 1 | 681 (1.20 ms) | 806 (1.25 ms) | 800 (1.25 ms) |
| | 6 | 3,971 (1.38 ms) | 4,349 (1.37 ms) | 4,443 (1.35 ms) |

RuBEAM grows 5.1 times from one core to six and Puma 2.5, as a request on Puma takes 2.4 times the CPU with six
processes that it does with one. On `/compute`, which reads no database, all three grow alike, 5.4-5.8 times. Why a page
costs more with more processes hasn't been looked into; they share one SQLite file.

### Action Cable

`N=8 zsh bench/cable/run.sh`: a chat over WebSockets, 1,000 connections, all on one stream. Puma (3 threads each) and
Falcon run 8 processes with a Redis between them, RuBEAM one process without one. Medians of three alternating rounds
with their ranges, Apple M1 Max, 2026-12-28, load average 5-11 (Redis' own memory and CPU aren't counted):

| | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| broadcasts in a row, messages/s delivered | 571,690 (564,718-579,843) | 132,102 (129,357-137,799) | 119,017 (116,517-120,884) |
| one broadcast reaches everyone, ms | 16.4 (13.5-19.5) | 18.0 (17.1-20.5) | 17.6 (17.4-20.1) |
| actions called and answered, 50 clients, /s | 55,494 (54,416-56,581) | 30,814 (30,118-31,556) | 30,730 (27,888-31,571) |
| connections opened and subscribed, /s | 3,354 (3,289-3,444) | 1,726 (1,678-1,731) | 1,443 (1,341-1,604) |
| memory of the server, MB, with 1,000 connections | 152 | 445 | 493 |
| the same after all of the above | 173 | 502 | 535 |
| idle, % of a core | 0.7 | 2.0 | 2.5 |

(`redis-client` 0.19.1 fails with `connection_pool` 3, and every client is dropped: these ran with `connection_pool`
2.4.1.)

With 5,000 connections, an idle one takes 20.2-23.5 KB (Puma 22.8-24.4, Falcon 25.5-27.3) and all of them together
3.5-3.9% of a core (3.3 and 3.2; load average 4-8). [How](#idle-websockets).

## The server

Bandit serves HTTP, and each request runs in a process of its own ([how](gems.md#rack-and-the-http-server)). Settings
that decide how it uses the machine:

| | unless set | |
|---|---|---|
| `RUBEAM_REQUEST_HEAP=<words>` | 46,000, or what the route used last | the heap a request starts with |
| `RUBEAM_REQUEST_MAX_HEAP=<words>` | 16,000,000 (128 MB) | the most heap one request may take: past it the request is killed, and answered 500 |
| `RUBEAM_REQUESTS_AT_ONCE=<n>` | 4 a core | how many requests start at once; 0 for no limit |
| `RAILS_MAX_THREADS=<n>` | 5, in the `database.yml` Rails generates | database connections: set it to 16 times the cores |
| `RUBEAM_EAGER_LOAD=1` | off | loads every module before the program starts ([what it costs](compiler.md#the-compile-cache)) |
| `RUBEAM_LOW_MEMORY=1` | off | with `RUBEAM_EAGER_LOAD=1`, loads 8 modules at a time and not 64: 318-322 MB when ready, not 387-391, and a boot of 3.3-3.4 s, not 2.7-2.8 (load average 4-12) |
| `ERL_FLAGS="+sbwt medium"` | `+sbwt none` | idle schedulers spin before they sleep |
| `ERL_FLAGS="+MMmcs 0"` | `+MMmcs 5` | how many freed memory segments the VM keeps: with 0, about 25 MB less idle and slower computing |
| `ERL_FLAGS="+MIsbct <KB>"` | `+MIsbct 1024` | literals over this many KB get memory of their own, which is given back with them: see below |
| `ERL_FLAGS="+P 262144 +Q 65536"` | a million processes; as many ports as files may be open, 65,536 at least | about 30 MB less, for a small server: the VM writes both tables in full at start, 16 MB for a million entries. A connection takes a port and a process or two, and past a limit new ones fail, so leave them alone where there may be many connections. 214 MB idle became 181-196 (M1 Max, load average 2-10), with as many requests/s |

**A request's heap has a ceiling.** A request's process is killed where it passes 16,000,000 words (128 MB; the
VM's `max_heap_size`), and its client is answered 500 while the log names the limit. Without one, a request
that grows without end — a recursion with no base case, a body nested a million deep — is limited only by the machine,
and a BEAM without memory is no VM for any request. Measured: 15,000,000 appended items took 4.5 GB of RSS in 1.9 s
and were answered, and the VM lived because the machine had the memory; with the cap the same request was killed at
122 MB in 0.11 s. A quick page's latency during a runaway came out as 71-288 µs against baselines of 140-176 in four
alternating rounds, with the cap at 3.2 GB and at 128 MB: that's the machine's noise, not the runaway (load average
2.9-3.4). The limit is each request's own, not all of theirs together: one that takes over 20 ms gives its place to the
next while it goes on (below), so many large ones at once can still fill the machine.

**No busy waiting.** The VM's schedulers spin for a while before they sleep, in case work comes. The escript turns that
off (`emu_args` in `mix.exs`): spinning took 5,000 quiet WebSockets from 24-26% of a core to 33-47%, before one process
sent all the pings, and requests cost the same without it. The price is paid by a client that is alone: about 35 µs of
an update is the VM waking a scheduler after each SQLite call. `ERL_ZFLAGS="+sbwt very_long +sbwtdio very_long"` takes
that off, for the CPU it costs.

<a id="most-freed-memory"></a>**Most freed memory goes back to the system.** The VM keeps up to 10 freed segments to
reuse, and boot frees large ones: the idle bench app had 789 MB in some boots. The escript keeps 5 (`+MMmcs 5`). With none, every request with a heap over
512 KB got its memory from the system and gave it back, about 340 µs of the 1.6 ms of CPU a `/compute` took with 32
connections, where it's 190 with 5. With 256 connections computing, four alternated rounds, load average 11-15:

| | none kept | 5 kept |
|---|---:|---:|
| requests/s | 5,145-5,443 | 6,092-6,196 |
| memory idle after boot, MB | 192-195 | 217-225 |
| memory while computing, median, MB | 311-344 | 378-411 |
| most memory, MB | 482-652 | 518-599 |

Pages fit in a smaller heap and answer as many requests/s either way, with about 70 MB more under load.

**A model's attribute methods.** Rails gives a model 21 methods for each column when it's first used. Each was a write of its own
of all the class's methods, which copies them and makes the VM scan every process. They're now defined together, one write for a class
(`Runtime.put_dyns`). 60 models of 25 string columns, defined at a server's start: 25.6-25.7 s before, 1.1 s now, and 178-181 MB
after it instead of 689-693 (SQLite, M1 Max, two alternated rounds, load average 3-29). Undefining them
(`reset_column_information`) is still a write a method.

**The first server after a compile.** Rails defines a model's attribute methods when one is first used, so that server's first
request compiles some (the next server finds them in the cache). It reads the compile context for that: 150 MB, which used to
stay for as long as the server ran. It now goes 10 seconds after the last method was compiled, and is read back (0.3 s) each time
another is needed. A request that has compiled keeps it until it ends, so one that stays open (a stream) holds on to it: the VM makes
room for all of a term that goes in any process that refers to a part of it, which is more than a request may take. The bench app's
first server settles at 250-254 MB, where it had 391-395; the first page takes 1.79 s and `/posts` does 27,250-27,875 requests/s, both
as before, and later servers are as they were (M1 Max, three alternated rounds, load average 7-8).
Letting go wasn't enough: the VM puts small literals made later in what's left of a large one's carrier, which kept all of it. So
the escript has `+MIsbct 1024`. Keeping the context on the heap of a process that exits was tried instead: every method defined
makes the VM collect that process in full, and the first page took 13 s.

<a id="a-heap-the-vm-can-reuse"></a>**A heap the VM can reuse.** 46,000 words become 46,422, 371 KB: the VM rounds a
heap up to one of its own sizes. `/posts` allocates about 350 KB, so it finishes without a garbage collection, only
just. The next size up is 601 KB, and a block over 512 KB (`erts_alloc`'s `sbct`) comes fresh from the system for each
request and goes back at the end: a page took 6-10% more CPU. A smaller heap collects: from 20,000 words, 256 clients
peaked at 413-425 MB where they peaked at 312-323 from 50,000. No better either: 28,690 and 17,731 words, 100,000 words,
all blocks up to 4 MB kept by the VM (`+MHsbct 4096`), and the request run in the connection's own process.

**A route's heap, learned.** A request that outgrows its heap collects, copying what it holds. The server remembers what
each request used by the shape of its path (`/posts/3` and `/posts/4` are one; 4,096 slots, so made-up paths can't grow
it), and the next one there starts with that much, up to 8 MB, when it's more than twice the default. The VM counts a
heap as used to its end, so such a route's size goes up with each request until 8 MB; what a request doesn't touch takes
no memory, and learning the size it needs made no difference. A page that grows
only once was 2-5% slower starting bigger. `/compute`, which builds 3.5 MB of lists, answers 7-14% more requests/s.

<a id="requests-at-once"></a>**Requests at once** (`RuBEAM.Native.Admission`). Every request running holds its heap and
its database connection, and with the cores busy already one more only slows the others. So 4 requests a core start at
once. Past that, one starts when the cores have room, as they do while others wait for something, or when another is
done, and after 100 ms in any case. With 256 connections that takes 495 MB and not 793 for requests that compute, and a
page of ten queries answers a third more requests/s.

- Quick pages don't stand in line, which cost them 4-8%. What a page's requests did last is kept in reductions (the VM's
  count of work, the same on a busy machine), and one under 21,000 goes ahead: `/posts` takes 16,000-19,000, the page of
  ten queries 22,000-26,000, `/compute` 276,000. A page not seen yet counts as slow. The limit was 30,000 until the ten
  queries came to less: going ahead, they answered 12,700-12,800 requests/s with 256 connections, and 13,900-14,700
  standing in line.
- A request counts for its first 20 ms only. With places kept until the end, 64 requests computing for 200 ms each left
  `/posts` 300 requests/s. So requests that compute for much longer than that still hold their memory all at once.
- A cold server's first load of 256 connections has requests that take 1.3-1.5 s, with or without a limit.

<a id="database-connections"></a>**Database connections.** Rails' default pool of 5 is meant for a process that runs
Ruby on one core; RuBEAM is one process on all of them. The default is 16 a core
(`ConnectionPool#configured_connections`), opened as they're needed. With 256 connections to the server, a pool of 5
answered 6,981 requests/s and one of 128 9,135 (load average 10-13). An app that sets `pool` or `max_connections` gets
what it asks for, and the `database.yml` Rails generates does, with `ENV.fetch("RAILS_MAX_THREADS") { 5 }`. **Set
`RAILS_MAX_THREADS` to 16 times the cores there.**

The connection given back last goes out first (`RuBEAM.Native.Pool`), so as many are open as requests ran at once. The
stack is an ETS table of its own: in the pools' registry, which every checkout reads, `/posts/3` was 8-10% slower.

**Writing.** SQLite lets one connection write at a time. Writers queue as processes (`SQLite.as_writer`) and not inside
SQLite, where ten of them would hold all of the VM's ten I/O threads and leave the writer none to commit on. They wait
as long as the connection's `timeout` (2 s if it has none), and get `database is locked` at its end, as from SQLite. An
action that inserts a row answered about 2,000 requests/s with 32 clients, against 5,164 from Puma in one process of 5
threads, before inserts got [a direct path](#reaching-sqlite).

**The first load of many connections.** Replacing a persistent term makes the VM scan every process, so what's kept
while serving is written once (`RuBEAM.Once`, on OTP 29's `persistent_term:put_new`), and only a change another process
could have read bumps `Native.Notify`'s version. Without that, the slowest 1% of the first load with 256 clients waited
546 ms, not 53-55.

**The Rack env is made in Elixir**, with the keys of common headers ready. In Ruby it took 5 µs a request with the one
header `wrk` sends and 30 with a browser's sixteen, so the tables here don't show the difference: 5-8% more requests/s
with a browser's headers.

**A new build compiles in a process of its own**, as compiling leaves memory that can't go back: the server that
compiled its program held 715 MB, and one that loads the cache 221 ([how](compiler.md#the-compile-cache)).

<a id="idle-websockets"></a>**Idle WebSockets.** Action Cable's ping every 3 s comes from one process
(`RuBEAM.Native.Heartbeat`) that writes to all the sockets, and the connections' own processes stay hibernated. No Ruby
runs for it, unless the app has its own `beat` or `transmit`: then each process wakes. A process hibernates after 100 ms
without an event, which costs about 10 µs a cycle and doesn't show in requests. The VM's receive buffer is 1 KB for a
WebSocket, where a socket has 9 KB otherwise. The state of a `RuBEAM::Holder` outlives its handle, as the BEAM can't
collect it, so `Holder.sweep` forgets what the process no longer refers to, between events (20-60 µs).

## Queries and records

Rails' SQLite adapter runs, with shortcuts for what most queries do. Events, their payloads and errors stay Rails', and
what a shortcut doesn't take goes through Rails' code. µs a call against CRuby, each group measured on its own day:

| | RuBEAM | CRuby | |
|---|---:|---:|---|
| `select_all`, one row | 11.0 | 11.6 | CRuby 4.1, on a connection held, load average 6-9 |
| `find_by_sql`, one row | 17.6 | 14.2 | |
| `find` | 16.7 | 12.3 | |
| making one record of its row | 1.9 | 0.7 | |
| `Post.order(:id).last` | 21 | 20 | YJIT, in a new process, load average 5-9 |
| `Post.pluck(:title)`, 10 rows | 23-24 | 17-18 | the same |
| `author.notes` | 1.6 | 0.5 | YJIT 0.2; load average 4-7 |
| `author.notes.where(live: true).to_a`, 10 records | 168 | 124 | YJIT 43 |
| `Author.find(1).notes.to_a`, 20 records | 240 | 215 | YJIT 73 |
| update one JSON attribute, `save!` | 331-334 | 193 | YJIT 81; in a new process, load average 2-4 |
| `create!` of the same model | 382-383 | 227 | YJIT 99 |
| `save!` with no change | 69-71 | 39 | YJIT 15 |
| `create!` in an open transaction | 222-230 | 133 | load average 9-13 |

### Reaching SQLite

- **Reads go straight to it** (`__direct_select`, below the query cache), without the `QueryIntent` Rails makes for each
  query. Not taken: queries without prepared statements, and query log tags (`test/rails/ar_direct_reads.rb`).
- **A query is one native call or two** (`RuBEAM.Native.SQLite.run`): reset, bind, every row, the count of changed rows.
  exqlite's calls run on dirty schedulers, so a call per row costs more than the row. Batches, a `SQLite3::Blob` and
  named binds run Rails' code.
- **Short reads.** Finding a row by its id takes SQLite about 1 µs, and waking a dirty scheduler for it 5-20. A SELECT
  starts on the scheduler its process is on (`read_step`, added to exqlite by `patches/exqlite.patch`, which `mix.exs`
  applies). It goes to a dirty one when it isn't done after 0.2 ms (the statement's next 64 runs then go there
  directly), when the database is locked, when another process is using the connection, or when the statement can write.
  The clock is read after each row and every 20 of SQLite's opcodes, because each opcode may wait for the disk: counting
  4,000 opcodes instead let a sum over uncached pages hold a scheduler for 21 ms, and with the clock nothing did for 1
  ms. What the clock can't interrupt is one slow read from the disk (about 0.1 ms on a laptop's SSD, more on a network
  disk) or one slow opcode, such as sorting many rows. One row by id takes 1.0 µs this way and 6.5-8.4 on a dirty
  scheduler, 10 rows 3.6 and 8.3-12.4 (load average 20-45).
- **Prepared statements are kept**, also for SQL given as text of up to 4,000 bytes (`Native.SQLite.query`: 64 texts a
  connection, then all are dropped). SQLite prepares a kept statement again when the schema changes.
- **Writes** go the same way: INSERT (`__direct_insert`), a record's UPDATE and DELETE (`__direct_change`),
  `update_all`, `delete_all`, and SQL given to `update` or `delete` (`test/rails/ar_inserts.rb`, `ar_updates.rb`).
  Rails' way: an insert without a primary key to return or without values, prepared statements off, query transformers
  or `db_warnings_action` set, a model with a `default_scope` for all queries. A save asks only the columns that were
  read or assigned (`__touched_names`, `ar_touched.rb`).
- **SQL functions in Ruby** take 4.8 µs a call (CRuby 0.6; load average 4-6). SQLite needs the value before it goes on,
  so the query's thread sends the arguments to a process kept for this and waits. A query that calls none pays nothing.

### The connection

A request keeps the connection Rails gives back after each query, until its next query or its end
(`RuBEAM.Native.Pool.keep/3`). Moving it to the pool and back took 14 µs, 2 in CRuby. To Rails it was given back:
`active_connection?` is nil. It's kept only while at most half of the pool is out, and only in a pool of RuBEAM's own
size: **an app that sets `max_connections` or `pool` doesn't gain this.**

**Taking a connection asks no other process.** Each request took its connection from the process of Ecto's `DBConnection`
pool, 6 µs with giving it back, and all requests asked the same one. How many are out is an atomic counter now, and who
has them is in a table (`:rubeam_pool_held`), for when a process dies with one: the server tells of a request's process
(`Pool.died/1`), and the pool's own process watches any other from its first checkout. Callers who wait look too, every 50
ms. Any new way to end a request's process early has to call `Pool.died/1`. A place given back while others wait goes
straight to the first in line: left for anyone to take, a pool of 5 answered 20% fewer requests/s on the page of ten
queries. Now it answers 4,862-5,955 with 32 connections, and 4,144-4,544 before (256: the same).

With 32 connections and RuBEAM's own pool size, `/posts` and `/posts/3` take 6-8% less CPU a request (347-353 µs, from
369-373, and 290-297, from 319), and the page of ten queries answers 16,073-16,534 requests/s, from 14,080-15,073.

µs, in a new thread, CRuby 4.1 with YJIT beside it, load average 5-9:

| | before | now | CRuby |
|---|---:|---:|---:|
| the first `with_connection { }` | 13.2-14.9 | 6.1-6.4 | 4 |
| each one after it | 2.5 | 0.7 | 0.75 |
| the first `Post.find(3)` | 34-36 | 27-28 | 22 |

Each query's `with_connection` asked twice whether the adapter has checkout or checkin callbacks, 0.46 µs each time:
that's asked once a lease (`AbstractAdapter.__no_lease_callbacks?`).

### What a query asks of its model

A query reads about twenty class-level settings: the pool, the primary key, the inheritance column, strict loading,
callbacks, scopes. What they come to is kept (`RuBEAM.Native.Facts`) until any class-level state is written, a method is
defined at run time, or a pool is made or removed (`test/rails/ar_settings_changed.rb`). A model with its own method for
one of these (`def self.primary_key`) is asked each time, as is the pool inside `connected_to`. A stale fact is replaced
at most once a second, as replacing it makes the VM scan every process, so a program that keeps writing class-level
state gains nothing.

### Building SQL

Four shortcuts, tried in this order:

1. **Queries kept by how they're written** (`RuBEAM.KeptQueries`, `test/rails/ar_kept.rb`). In
   `Post.where(id: x).order(:id).to_a` only `x` changes, so the compiler passes the values and the chain to
   `__kept_query`, which keeps the statement as `Post.find` does. It takes the application's chains on a constant that
   end in `to_a`, `first`, `last`, `exists?`, `count`, `pluck` of literal column names, or `each`, `map` and the like with a block, of `where(column: value)`,
   `order` by literal symbols, `limit` with a literal number (before `to_a` or a block), and scopes that take nothing and hold only
   literals. (`last` took 50 µs before, and `pluck` 46: the page of ten queries, with one `last`, answers 6-10% more
   requests/s.) The chain runs as written under a default scope or `scoping`, for a value that isn't a number, string, symbol or boolean, a key that isn't a column,
   an encrypted attribute, or a model with its own `where`, `order`, `limit` or `all`. A gem that changes those on
   `ActiveRecord::Relation` isn't seen. Not yet: a relation loaded later (`@posts = Post.order(:id)`).
   Chains on an association are kept too, `shop.products.listed.order(:id).limit(20).to_a`, for the name of a `has_many`
   of the application's (`__kept_through`, `test/rails/ar_kept_through.rb`), and `where.not(column: value)` in both. Whether `shop` is a
   record, and its association a plain one (no scope of its own, no `through`, no methods of its own), is asked when it
   runs, and is kept with the class's facts. Not for a record that created others through the association, which keeps Rails'
   scope, and for no chain that may start at a query builder of the
   program's own, which may change itself: one whose reader (`items`) is also defined as something else than an association
   and whose calls (`where`) the program defines too, in whatever way. Nor with a scope that's also defined with more than literals. One record through its shop: 67 to 33 µs (CRuby 35); `count` 29 (32), `pluck` of
   two columns of 19 rows 60 to 36 (36), its values cast in one native call (M1 Pro, load average 4; a process for each run).
   Integers, strings and booleans are bound to a kept statement natively, also by the name of an association's key
   (`Native.Record.bind`, `test/rails/ar_plain_binds.rb`): these take another 3-6 µs less (28 for the record through its shop).
2. **A relation's SQL kept by its shape** (`RuBEAM::Native::Shape`). The values sent as binds are taken out of the
   relation and the rest is looked up; a hit builds no Arel tree. Rails builds each shape's first query, and it's kept
   only if every value taken out is one bind of its SQL. Not taken: `nil`, `select`, `group`, `from`, arrays, eager
   loading, and joins of an association that has a scope.
3. **SQL kept by Arel tree** (`QueryIntent#compile_arel!`, `RuBEAM::Native::Memo`), for SQL without bound values.
4. **SQL written natively from the tree** (`RuBEAM::Native::Arel`). It knows the nodes of common reads by exact class
   and answers `:fallback` for any other, and for a bind that is nil or out of its type's range. It mirrors Arel's
   `visitors/to_sql.rb` and `sqlite.rb`: **a change there to one of its nodes must be made in it too.** A program that
   redefines a method of SQLite's visitor isn't seen. `test/rails/ar_sql.rb` compares the SQL with CRuby's.

The links of a chain are kept too: `where(status: x)` and `order(:id)` put their value into the first call's predicate,
for columns of the model's own table with one plain value (`test/rails/ar_chains.rb`). So is the scope of an association
that has none of its own, no extension, and no default or current scope (`ar_association_scopes.rb`), and what a
reflection works out about its class and keys. `owner.records.find(id)` through such an association keeps its statement:
104 to 45 µs under the query cache (CRuby 33; `ar_association_find.rb`; M1 Pro, load average 3-8, as the next group's).

**A relation that hasn't been read is its own copy** (`Relation#spawn`): as a value it can't be changed by what's made from it.
A model's new relation is kept with its other facts, unless it's one by its type (STI). Each link lost a copy and a
reset: `where(column: value)` 5.9 to 3.1 µs (CRuby 2.7), `limit` 4.3 to 1.7 (0.7), `all` 3.4 to 0.8 (0.5)
(`ar_relation_copies.rb`).

**The query cache** answers a query asked again in a request until something is written
(`test/rails/ar_query_cache.rb`). A query's key is its SQL with its plain values, where Rails asks each bind and its type
for a hash, 15 calls for a query by id: 10 µs less a query (M1 Pro, load average 3-8). Decimal and float columns, and values that are objects, have
Rails' key.

### Records

- **Built from a template** (`Native.Record.build_rows`). The records of a query differ only in `@attributes`, so the
  first one is built as Rails does and the rest are copies with their own row: 10 rows take 12.5-13 µs (CRuby 20). A
  model with `after_find` or `after_initialize`, an inheritance column, or a block goes Rails' way
  (`test/rails/ar_loading.rb`). A model whose own `init_internals` reads its attributes isn't seen.
- **Attributes read natively** (`Native.Record.value_at`): integer, string, float and boolean columns are cast at each
  read, so a read changes nothing. Any other type, or a record that has been written to, goes through Rails.
- **Readers compiled from the schema** ([rails.md](rails.md#activerecord-on-sqlite)) take 130-160 ns a read (CRuby 74,
  YJIT 19; load average 5). `NO_SCHEMA_CACHE=1` runs the bench app without them.
- **JSON** made of core values only is checked, written and escaped in one native call; any other object goes Rails'
  way.
- **Stored times** are parsed and written natively in the one form a database holds: 1.0 µs a read (CRuby 0.5), 5.3 through
  the steps of the time zone's type (`ar_time_zones_read.rb`; M1 Pro, load average 3-8).
- **Records loaded through an association note their owner** (`shop.products`) as its name and key, and take the owner's
  value when something asks `product.shop`. Setting the owner in each one built an association object a record: 20 products
  through a shop 430 µs to 135 (CRuby 72). They're noted in one pass when none has been changed (`ar_inverse_lists`). (`bench/rails/shop_pieces.rb`, this and the next two; M1 Max, load average 3-5.)

## Views and tags

- **Tags natively** (`RuBEAM.Native.View`). `content_tag` and a tag's attributes are written in one call when names,
  keys and values are strings, `SafeBuffer`s, symbols, integers, booleans or nil. So are `data:` and `aria:` hashes of
  such values. Hashes and arrays in those, class arrays, a textarea and anything else go to Rails.
  `test/rails/tag_helpers.rb` compares the results.
- **Links in one call.** `link_to` with a text, a path and such attributes is written natively: 770 ns (CRuby 855), with a
  class 990 (1,573), with `data:` 1,520 (2,816; M1 Max, load average 3-5). A block, `method:`, `remote:` or a record for its
  path go Rails' way (`views_tag_hashes`).
- **A path helper called in a view** (`shop_path(shop)`) goes from the compiled code to its route (`Native.Routes.quick`),
  past `method_missing`, the route set and the helper, once a view has used it. A method defined or a route drawn since, or
  a default changed, makes them be asked again (`railtie_paths_called_in_views`). The shop's page of 20 products, with its
  links, prices and partials: 1,500 µs to 1,145 (CRuby 870).
- **A long text is escaped by the VM's search** for the five characters, with a pattern kept compiled: 2,000 bytes 7.0 µs to 2.5.
- **The CSRF tag** takes 15 µs (CRuby 8), 38 before: Base64, the mask and the token are native (M1 Pro, load average 3-8).
- **Partial collections** are set up once, and each item only sets its locals and calls the template's compiled method:
  1.66 µs a row for an empty partial (CRuby 1.5). Only for templates compiled with the program, without a block or
  spacer.
- **A template writes to the buffer it's given**, not to `@output_buffer`, except in a block, which `with_output_buffer`
  may run with another.
- **Template searches, layouts and view paths** are kept by the resolvers, the details and what's asked for: 0.3-0.45 µs
  a search. `clear_cache` on any resolver makes everything be found again. Only for Rails' own `FileSystemResolver`,
  with the cache on and no option but `formats`; at most 10,000 searches, as names can come from outside
  (`test/rails/lookup_templates.rb`).
- **A lookup context's details** (locale, fallbacks, the 35 formats, handlers) are kept until a setting changes
  (`test/rails/lookup_details.rb`).
- **Templates compiled as they're rendered** (outside the view directories, with declared locals, or of another handler
  such as `builder`) run their handler once. Not kept: `render inline:`, whose text can be anything, and a handler that
  is a lambda (`test/rails/views_kept.rb`).
- **I18n's translations** are loaded once and published to every process; `I18n.t` takes 8 µs. Each `store_translations`
  after boot publishes them again, which makes the VM scan every process. Fallbacks are native
  (`RuBEAM.Native.I18nFallbacks`).
- **`pluralize`** keeps the pattern of the uncountable words and up to 2,000 words' plurals: 20.8 µs to 2.0 (CRuby 3.0).
- **Numbers:** `number_to_currency`, `number_with_delimiter`, `number_to_rounded` and `number_to_percentage` write an Integer, Float or
  BigDecimal natively (`RuBEAM.Native.Number`) when the options are the plain ones, with each locale's format kept until its
  translations change: `number_to_currency` 55 µs to 5.8 (CRuby 11.2; M1 Pro, load average 4). Other options (`significant`, `round_mode`, …) go Rails' way.
  With the two above, 20 products rendered with a partial take 1.28 ms, 2.25 before (CRuby 0.41).

## Requests, events and logging

- **Who hears an event is kept** (`RuBEAM.Native.Notify`). Rails asks every subscriber before each event. The answer is
  kept by event name until class-level state, a logger's level or a subscriber list changes, and no event is built that
  nobody would take. What one process has alone (`silence`, `log_at`, `with_level`, `EventReporter#with_debug`, EXPLAIN
  collecting) is asked each time while it lasts, as are an `if:` condition of a log level and a subscriber of the app's
  own with a `silenced?` (`test/rails/ar_event_settings.rb`, `event_silencing.rb`).
- **Rails' four built-in kinds of subscriber** are started and finished without a Handle for each event
  (`test/rails/notifications.rb`).
- **No body, no body parsing:** a GET or HEAD without one gets empty parameters directly; Rack's own
  `rack.request.form_*` keys aren't set for it. Path parameters go through Rails' check only when a native pass finds
  something that isn't valid UTF-8.
- **Parameters** (`RuBEAM.Native.Params`): with neither a query string nor a body, a request's are its path's, copied in
  one pass (4.5 → 2.4 µs with what it writes in `env`; CRuby 2.6). The ones filtered for the log are gone through once,
  their keys held against a tree of the filters' words: 8.2 → 2.2 µs with the list Rails generates (CRuby 2.3). Filters
  with procs, dotted keys or keys matched whole, and keys that aren't ASCII, are Rails' (`test/rails/param_filters.rb`).
  A request for `render plain:` with that list takes 58-59 µs instead of 70-72 (CRuby 30; load average 8-12).
- **Fixed work on every request** (`/admin/orders` of `bench/rails/shop`, which only answers `head :ok`): a path that is no
  file in `public/` is told without the VM's file threads (20 → 3 µs, [more](rails.md)); the executor's hooks are one list
  made when they're set (`executor_hooks`); a `Rack::Response` made of Rack's own headers copies them, where each was set
  again (the cookies' part 17 → 13 µs, `cookies_written`); an `Accept` header is taken apart once (`accept_headers`); a request
  with no header of a proxy's isn't searched for its scheme, host and port (`rack_forwarded`); `symbolize_keys` and
  `stringify_keys` are one native pass (`hash_keys`). The whole stack: 211 → 192 µs (CRuby 85), served 378 → 350 (CRuby 159;
  M1 Max, load average 2-4).
  What's left is flat: about 7,000 calls, none over 5%.
- **The first run after a pause is slower:** served to one client at a time, that page takes 35 µs more than when it's run twice in a
  request (CRuby: 5), in any process and with any heap or number of schedulers. It's the CPU's caches, and goes under load.
- **HTML formats:** a request with no format in its parameters or path, not from XMLHttpRequest, and with no `Accept` or
  a browser's asks for HTML; any other goes Rails' way (`test/rails/request_formats.rb`). `env` is gone through natively:
  2.5 → 1.5 µs, and 2.2 → 0.95 for the `Vary` header.
- **`render plain:` and `body:`** with a String and nothing a view or a layout would need make no view, renderer or
  template: the text is the body, with the event of its rendering and the format it leaves in the controller. A
  controller that has `view_context`, `_render_template` or another of the methods left out from anywhere but Rails
  renders as Rails does (`test/rails/render_text.rb`). What any render asks first (a variant, a renderer named in the
  options, options to normalize, the content type) is answered in one pass each. The `render` takes 8.6 µs instead of
  20-21 (CRuby 10.4), the request with its route 44-48 instead of 59-60 (CRuby 29), and `/posts` 333-337 µs of the
  server's CPU instead of 343-351 (load average 5-20).
- **Around an action:** its events are opened and closed with no block, and the controller's name and logger are kept by
  its class. An action that renders nothing takes 12.1-12.3 µs instead of 13.6-14.1 (CRuby 7.0), and Active Record's
  part of each render 0.6 instead of 2.9-3.1 (CRuby 0.2; load average 5-10). In whole pages it can't be told from noise.
  Most of what's left is the event's payload (1.6), its two events (3.0), the formats (1.3) and making the calls.
- **What a controller's class says** (its renderers, view paths and prefixes) is kept by `Native.Facts` until a setting
  changes. Which methods are Rails' own takes longest to find out (7 µs each), so it's kept apart, until a method is defined.
- **A response** starts as a copy of an empty one's state (`Native.Response`), unless its class has an `initialize` of
  its own. A commit with a content type, a status that has a body and nothing about caching has nothing to do
  (`test/rails/response_sending.rb`).
- **`IsolatedExecutionState`** is the process's own state, an entry for each key (`RuBEAM.Native.ExecutionState`).
- **A controller's config** reads its superclass's as it is, so a setting made on `ActionController::Base` later reaches
  controllers already loaded (`test/rails/controller_config.rb`). A read costs 1.8 µs against CRuby's 0.16.
- **A log file belongs to a process of its own** (`RuBEAM.Native.LogFile`), as a file closes when the process that
  opened it ends. Every copy of a logger writes through it, so rotation and `reopen` hold for all. A line is with the
  system when the call returns: 13 µs (CRuby 5; load average 6), 14 through the logger Rails makes and 18 in a `tagged`
  block (CRuby 5 and 6; load average 10).
- **What the application remembers** (`@x ||= …` on it, or on an object it holds) is gone with the request that worked
  it out, unless it's shared. `RuBEAM.Holder.set_here` lists what a request set on objects published to every process:
  that's how to find such work. Shared so far: the settings each request's env starts with, `Importmap::Map` and the
  message verifiers. A page Campfire has in its cache takes 5.4 ms through HTTP (CRuby on Puma 0.9; load average 7-14).

## Enqueueing with Sidekiq

Jobs a second into a Redis on the same machine, one process (`bench/rails/enqueue.rb`), best of three rounds taken in
turns, M1 Pro, load average 3.9-5.6:

| | threads | before | RuBEAM | CRuby 4.1, YJIT |
|---|---:|---:|---:|---:|
| `perform_async` | 1 | 5,194 | 5,833 | 8,276 |
| | 4 | 13,936 | 16,528 | 19,941 |
| | 8 | 24,319 | 28,009 | 20,353 |
| `perform_later` (Active Job) | 1 | 2,568 | 3,836 | 7,129 |
| | 4 | 8,481 | 10,979 | 15,713 |
| | 8 | 14,459 | 19,367 | 15,482 |
| `perform_bulk` of 1,000 | 1 | 49,837 | 99,335 | 311,975 |

CRuby runs one thread at a time, so it needs more processes to go further. Of the 166 µs of a `perform_async`, about 111
are the round trip to Redis, which plain Erlang takes too (CRuby's: 100). What made the difference:

- **`JSON.generate`** writes core values in one native pass, and asks only the objects among them for their `to_json`
  (4.0 → 2.1 µs for a job). Sidekiq's check that a job's arguments survive JSON is one native walk (8.3 → 0.6 µs).
- **A Redis command** is written in one go (`shims/patches/redis_client/`), and the client waits for its answer once, where
  it read, found nothing, and waited: 161 → 145 µs for the two commands of a job.
- **`caller_locations`** keeps the lines of the methods it was asked about: Rails' event reporter asks where each event
  came from, and unpacking a class's lines took 19 µs of that.
- **Active Job's events** cost nothing when nobody listens (`EMITS`, as for Action Controller's).
- **`SecureRandom.uuid`** 3.9 → 0.6 µs, **`Time#iso8601`** 6.2 → 0.8, `Integer("12")` without a regular expression.

Erlang's newer socket backend (`inet_backend: :socket`) gained nothing on a job's two commands, nor did busy-waiting
(`+sbwt`).

## Calls and method lookup

The usual costs of a call, with YJIT's in brackets: a compiled method returning its argument 4 ns (32), `s.to_s` 4 (32),
`a.size` 9 (33), `a.map {}` 29 (71), `split` 223 (209).

**Decided when compiling.**

- **Objects of compiled classes** are called in their module directly, also where the class isn't known: the method of
  the object's class, when at most 12 classes have one of the name, else its module's function. `self.class` and `nil?`
  are answered at the call unless a method of the name was defined at run time.
- **Literal keywords** go to a keyword entry of the method, `krb_x(self, a, kw values…, blk)`: 17 ns, where a list taken
  apart is 136. A call that leaves every keyword out goes there too: 82 → 9 ns (YJIT 4).
- **`*rest`, and keywords with it:** the method matches each count of arguments it takes as a pattern, and only what fits
  none goes to `RT.bind`. `f(1)` of `def f(*xs)` is 43 → 10 ns (YJIT 43), of `def f(a, b = 2, *xs, **o)` 66 → 11 (YJIT
  59). ZRuby has a like idea, a second body of a core method for one argument. A page makes about 34 such calls, so it
  gains 1% at most.
- **`x.send(:hook)`** with the name written out is an ordinary call: 194 → 9 ns (YJIT 6).
- **`self.class::LIMIT`**, found in a superclass, is kept by class and name until a constant is set or a module
  included: 2.7 → 0.4 µs. `const_defined?` answering no is 11.5 → 0.3. (These, and the three above: a call in a loop, the
  loop included, on an M1 Pro at a load average of 5-7.)
- **Mutating names** ([how](compiler.md#instance-variable-types)). A call by a name that some class mutates through
  returns the receiver as well, and the caller stores it back only when it changed. It costs about 4 ns more between
  compiled methods, 12 on a core value the compiler can't type. A holder's methods don't count, as their writes are
  outside the value.
- **Reads of a Hash or Array** (`[]`, `size`, `key?`, `empty?`) are inline even where some class's `[]` mutates.
- **Two Strings' `+`** is a concatenation wherever the compiler doesn't know the operands' types (`String#+` is sealed,
  and a String subclass is an object): the two tests cost less than the dispatch through `RT.op`, which allocated the
  argument list too. A million `s = S + ONE` in a loop: 0.224 → 0.003 s, 2.9 ns each (CRuby and YJIT 55; load average
  6.4-6.8). An Integer test comes first where the types could be numbers, and `RT.op` still runs when one isn't a String.
- **Core methods** are found by the name's atom, and the busiest come before the look for a method the program added. A
  name added to a core class (`class String; def squish`) costs one lookup, a name nobody added none.
- **Constant hashes** of 16 pairs or more keep a map beside them, which `CONST[k]`, `fetch` and `key?` read
  (`RT.const_hash`).
- **Sentinels first:** `:__missing__ == v` compiles to `:erlang.==`, where `v == :__missing__` dispatches `==` on
  whatever `v` is.
- **Constructors that only set variables** are written out where a chain of `super` starts (`Compiler.Constructors`):
  `PostsController.new` takes 0.24 µs (CRuby 0.15).

**Methods defined at run time** (`define_method`, `class_eval`, Rails' attribute readers) go through the method cache: a
shared ETS table, versioned, published as one persistent term that a lookup reads first. A call on an object of a
compiled class keeps what it found in the process, by the class's module and the name: 93 ns a call for `class_eval`, 67
for `define_method`. A name nobody defined at run time skips it. `send` to a compiled method takes 115 ns (YJIT 68-113),
and `respond_to?` is kept per class and name.
An object's methods are published by its class's module, then by name, so a lookup hashes an atom and a string, not a
tuple with two strings (95 → 45 ns): `send` where the object's class isn't known 261 → 123 ns, `instance_exec` 495 → 272,
`dup` 425 → 306.

**`yield`.** A block may change what it's given (`yield @config`), so the method takes the values back. They come in a local,
not in the process dictionary: 44 → 18 ns a `yield` with a variable, where `block.call` is 4.5 (YJIT 32 and 37). `h[k]` on a
Hash the compiler doesn't know to be one is 103 → 42 ns, `==` of two objects 413 → 195, `Time.now` 685 → 200 (YJIT 45). A
page gains 1-2% from all of these: `GET /posts` 172 → 168 µs (M1 Max, load average 2-5, best of three runs each).

**Strict mode:** from the server's start, defining a method in a core class or including a module into one raises, so
what the compiler decided holds for every request. `RUBEAM_STRICT=0` turns it off.

**Class-level state.** `class_attribute` readers read a box from its persistent term (`RT.class_attr`). A memo in a
class method (`@h[k] ||= v`) is stored once per key.

**Holders** keep their state in the process dictionary under an integer (`Holder.new_id`), which the VM finds without
hashing: 8-13 ns a read, 10-14 a write. `:erlang.unique_integer` as it comes is no good for this: its values are 32
apart and the dictionary's buckets go by the low bits, so with 10,000 holders a read took 78 ns. The bits that never
change go to the top.

## Core methods

**Characters are codepoints** (`RuBEAM.Str`), as in Ruby. Elixir's `String` functions go by grapheme, which gives other
answers on combining marks and is slow. Rules that came out of making them fast: take one-byte strings from a tuple of
literals; check UTF-8 with `:unicode.characters_to_binary` (49 ns for a line of 46 characters, where `String.valid?`
takes 168); keep every clause of a byte loop matching a binary, so the match context is kept (17 → 4 ns a byte); test
ASCII sets against small integers, as a 128-bit mask is a bignum.

On a line of 46 characters, ns, load average 2.3-6.6:

| | RuBEAM | YJIT |
|---|---:|---:|
| `chars` | 216 | 1,853 |
| `each_char` | 453 | 2,326 |
| `reverse` | 254 | 63 |
| `strip` | 117-119 | 182 |
| `[2...-2]` | 139 | 77 |
| `count("aeiou")` | 395-402 | 148 |
| `delete("aeiou")` | 803-845 | 196 |
| `squeeze` | 470 | 101 |
| `swapcase` | 730 | 393 |
| `rindex` | 409 | 100 |
| `partition` | 403 | 177 |

**On large data:**

- **Lists are built in reverse** and turned round once (`Builtins.lmap`). `:lists.map` builds on the stack: a block over
  2,000,000 elements left that many frames, which every minor collection scanned, and took 482 ms where it takes 65 now
  (YJIT 62). A large default heap hid it.
- **A large Hash is a map, whoever makes it.** Those that `to_h`, `group_by`, `tally`, `select`, `invert` or `Hash[]` gave, and any
  with a default, were lists of pairs at any size, and most were built by a search for each key. With 4,000 string keys (M1 Pro, load
  average 5-10; `hash_large`):

  | | before | now | YJIT |
  |---|---:|---:|---:|
  | a read of what `select` or `to_h` gave, µs | 18.6 | 0.09 | 0.07 |
  | `h = Hash.new(0)`, `h[k] += 1` each, ms | 172 | 1.7 | 0.43 |
  | `h = Hash.new { … }`, `h[k] << x` each, ms | 248 | 4.8 | 0.56 |
  | `pairs.to_h`, ms | 87 | 0.5 | 0.34 |
  | `merge` of two with a block, ms | 471 | 1.7 | 0.16 |
  | `values_at` of them all, ms | 73 | 0.23 | 0.14 |
  | `a - b` of 4,000 strings, ms | 43 | 0.55 | 0.17 |

  Costs more than in Ruby, as the keys' order is a list: deleting from a large Hash looks the key up in it, the newest first. Taking
  out all of 8,000 keys, the oldest first (`shift`, or a queue), takes 0.4-0.6 s; the newest first, 2 ms.

- **A large instance of a Hash subclass is a map**, as a large Hash is: with 4,000 keys, `h[k] = v` takes 0.5 µs where
  it took 360 (load average 4). `fast_gettext` keeps a file's 5,000 texts in one: 0.7 s to read, from 3.8.
  `each` looks each key up: 60 ns a pair where a list took 19, as in any large Hash. What needs the pairs (`select`,
  `map`, `sort_by`) makes them first.
- **`split` on whitespace** is a byte loop: 0.2 µs for `"alpha beta 7"` (YJIT 0.3).
- **`tally` counts in the process dictionary**, as a small map copies its values at every write: 600,000 strings into 21
  keys, 46-55 ms (YJIT 29). Elements that may have an `eql?` of their own are counted in a map.

[`bench/duel`](../bench/duel/README.md) compares whole programs with YJIT by CPU time.

## Startup

An empty program takes 0.20-0.21 s, 0.12 of it a bare `erl` that halts, and 96-99 MB. What would slow it down again:

- **RuBEAM's modules.** The build's id is the escript's zip directory (each file's name, CRC and size). Asking each
  module for its md5 loaded all of them: 142 ms for the cache's key, now 10. `mix test` uses the md5s.
- **Applications.** `app: nil` in `mix.exs`: the escript used to start 21 before `main`. Logger starts in `main`, and
  Bandit when it's used.
- **Crypto's NIF** (9 ms to load): the cache's key and the sources' check use the VM's own `md5`.

<a id="slim-classes"></a>**Slim classes.** Most methods of Rails that an app loads never run, so they're left out until one is
called ([how](compiler.md)). The bench app from the cache, five alternated rounds, load average 5-15, M1 Max (each build's
first server after a compile left out: it holds more memory):

| | whole | slim |
|---|---:|---:|
| memory when ready, MB | 214-225 | 193-201 |
| memory with 32 clients on `/posts`, median, MB | 259-268 | 231-238 |
| `/posts`, requests/s | 25,340-26,600 | 25,968-26,819 |
| `/compute` with 256 clients, requests/s | 6,301-6,486 | 6,189-7,716 |

## The VM's tables

The BEAM has fixed limits: a million atoms (never freed: past the limit the VM stops), a million processes, a million
ports. `RUBEAM_TIME=1` prints each with what's in use. The bench app served (`/posts`, `/posts/3`, `/posts/new` under
wrk, 64 connections), warm, load average 9:

| | ready | after load | limit |
|---|---:|---:|---:|
| atoms | 50,874 | 53,387, then no more | 1,048,576 |
| processes | 594 | ~720 under load, 595 after | 1,048,576 |
| ports | 2 | 66 under load | 1,048,576 |
| ETS tables | 225 | 225 | none |
| persistent terms | 2,468 | 2,907 (the first requests) | none |
| modules | 691 | 775 (loaded as first used) | none |

A cold compile leaves 120,000 atoms. Of the idle processes, 300 are Bandit's acceptors and their supervisors, 160 the
connection pool's slots. 10 acceptors instead of 100 saved ~2 MB and answered 1-3% fewer requests/s.

**Names from outside.** What a program does with a name it gets at run time must not last, as a million new atoms stop
the server. `instance_variable_get(params[:x])` with a name that is no atom answers without making one
(`Values.existing_atom`). `respond_to?`, `send`, `public_send` and `method_defined?` keep that they didn't find such a
name only until 5,000 are kept, 1 MB (`test/fixtures/names_from_outside.rb`).

## Where a request's time goes

`bench/rails/phases.rb` times the pieces of a request alone. A route and `render plain:` take 56 µs, `/posts/3` 165
and `/posts` 175 (2026-12-29, the best of 3 runs, load average 4-14; 71, 171 and 191 before `render` got its shortcuts). When last taken apart, on 2026-12-27, half of the difference from YJIT was routing and the controller. Its steps now, in µs, each measured
alone on 2026-12-29 (the first two measured another way, after the parameters got their native pass):

| | RuBEAM | CRuby 4.1 |
|---|---:|---:|
| finding the route and the controller | 7.4-7.9 (before: 10.3-11.2), and 3 less since 2026-12-31 | 1.6 |
| the filtered parameters, with Rails' list | 2.2 (before: 8.2) | 2.3 |
| the request's `formats` | 1.5 (before: 2.5) | 0.5 |
| `render plain:` in the action | 8.6 (before: 20-21) | 10.4 |
| the view context | 2.4 | 2.0 |
| the `Vary` header | 0.95 (before: 2.2) | 0.5 |
| the server's question whether the body is an array | 0.9 | 0.2 |
| `view_assigns` | 0.8 | 0.5 |
| making the response | 0.75 | 1.6 |
| the rendering context | 0.7 | 0.2 |
| sending the response (`to_a`) | 0.6 | 1.5 |
| closing the body | 0.45 | 0.2 |

A `/posts` request made 3,420 compiled Ruby calls, 3,190 into the runtime, 1,550 of core builtins, 1,110 holder reads,
560 `persistent_term` reads and 330 `MethodCache` lookups when they were counted, before most of this. About 80 are
attribute reads.

## Tried, and not worth doing

Each was measured in December 2026.

- **Fewer names that change an argument:** 357 calls a `/posts` request would gain about 4 ns each, 1-2 µs.
- **Core methods' return types from Ruby's RBS signatures:** at most 2.3 µs a request, as knowing a type saves 10-12 ns
  a call.
- **Types taken from the booted app:** ~5 µs for all 1,340 calls by mutating names, plus the 2 µs above.
- **Specializing after boot**, with boot state read as constants: at most ~10 µs a request, for code made again whenever
  one changes.
- **Calling a core value's builtin directly at each site:** the check that no core class changed costs what the dispatch
  did.
- **Fixed object layouts** (ivars as tuple slots): at most ~2 µs. The VM keeps a map of up to 32 keys as an array
  already: a read takes 2.5-8 ns, from a tuple ~1, and a write 9 ns in both. Time such loops with a large
  `min_heap_size`: in a small heap a map update seemed to take 45-130 ns, nearly all of it garbage collection.
- **Joining the holder writes that are left:** 16 of about 90 a page follow one to the same object with no read between,
  about 1 µs.
- **Inlining the whole holder read:** 1 ns less, for 1.6% more code.
- **Each ivar of a holder under its own process-dictionary key:** 3-20 times faster in a loop, but `/posts/3` got
  slower, as every dictionary entry is scanned at each collection.
- **Short lists kept as lists** in vector locals (8 or fewer elements): no gain.
- **`:erlang.get` in place of Elixir's `Process.get`** (`RuBEAM.PD`): 10% fewer reductions, no change in time.
- **`Mime[]`** (0.16 µs a call, three a request) and **`current_role`** and **`current_shard`** (0.03).
- **A hand-written `String#downcase`**: 188,000 calls in a loop are 197 ns of their own time, of which Elixir's
  C-backed `String.downcase` is 184 (`:ascii` mode and a hand-written loop are 270). No site of `/posts` dispatches
  it (0 of 436).

## Small benchmarks against YJIT

`bench/run.sh` (needs `hyperfine`). Apple M1 Max, OTP 29, Ruby 4.1.0, 2026-12-30, load average 2-4. Every benchmark is
valid Ruby, and its output is checked to be identical to CRuby's before timing.

In-program time in seconds (median of 5; excludes VM boot and compilation):

| benchmark       | ruby --yjit | ruby  | rubeam | rubeam --interp |
|-----------------|------------:|------:|---------:|------------------:|
| fib(32)         | **0.024** | 0.196 | 0.034 | 32.3 |
| fib(32), typed  | **0.024** | 0.198 | 0.027 | 32.0 |
| integer loop    | 0.430 | 1.082 | **0.268** | – |
| value objects   | **0.137** | 0.507 | 0.216 | 73.7 |
| collections     | 0.370 | **0.270** | 0.373 | – |
| strings / tally | 0.209 | **0.181** | 0.268 | 2.8 |
| `<<` and `a[i]` in a loop | **0.001** | 0.001 | 0.005 | 0.9 |

- Wall time adds about 260 ms to RuBEAM's (startup, the compiled program from the cache) and 35 to YJIT's.
  `bench/results/` has each.
- Loop benchmarks put the hot loop in a method called 100 times: YJIT has no on-stack replacement, so a single top-level
  loop would never be JIT-compiled.
- **Arrays in loops.** An array is an immutable linked list, good for pipelines and bad for `a[i]` (O(n)) and `a << x`
  (a copy). Two patterns are compiled otherwise. An array only appended to in a loop (`while`, or the block of `each`, `times` and
  the like, also one inside another) is built in reverse and turned round at the end: 20,000 appends in an `each` take 0.1 ms,
  not 500. An instance variable isn't (`@list << x`): build it in a local. A local indexed in a loop (`a[i]`, `a[i] = v`, `a.pop`) is a [persistent
  vector](compiler.md#the-compiler) for that scope, also when it's passed on to a function or a method of self that
  indexes it. Calls on other receivers (`obj.m(a)`) convert it back to a list, as they may reach builtins.
