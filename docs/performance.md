# Performance

Times against CRuby with YJIT, and what was done to get there. How to measure is in [AGENTS.md](../AGENTS.md).

- [The numbers](#the-numbers)
- [Against Puma and Falcon](#against-puma-and-falcon)
- [Queries and records](#queries-and-records)
- [Views and tags](#views-and-tags)
- [Requests, events and logging](#requests-events-and-logging)
- [Calls and method lookup](#calls-and-method-lookup)
- [Characters as codepoints](#characters-as-codepoints)
- [Core methods on large data](#core-methods-on-large-data)
- [Startup](#startup)
- [The VM's tables](#the-vms-tables)
- [Where a request's time goes](#where-a-requests-time-goes)
- [Next](#next)
- [Small benchmarks against YJIT](#small-benchmarks-against-yjit)

## The numbers

`bench/rails/` is a small HTML app: a layout, a list of 10 posts with a partial per row, and one
post, from routes through ActionController::Base and ERB to ActiveRecord on SQLite.
`bench/rails/request.sh` times one request, each in a fresh process as the server runs them.
`bench/rails/load.sh` serves it and loads it with `wrk` (`BIN=ruby` for CRuby with YJIT under
Falcon). Both return the same bytes. Apple M1 Max, 2026-12-29:

| | RuBEAM | CRuby 4.1 YJIT |
|---|---:|---:|
| `/posts`, one request | 0.23 ms | 0.16 ms |
| `/posts/3`, one request | 0.19 ms | 0.11 ms |
| `/posts`, 32 connections | 22,400 requests/s | 17,100 requests/s (Falcon, 8 processes) |
| `/posts/3`, 32 connections | 25,300 requests/s | 19,900 requests/s |

A request takes 1.5-1.7× as long here as on YJIT (load average 4-6, medians of three runs, each the best of 12 rounds of
1,000 requests; on CRuby 4.0 it was 1.5-1.7×, with 0.20 and 0.16 ms: YJIT
is still a third slower after 1,500), but a loaded server answers more of them: one process shares its work
between the cores, and a request on CRuby costs more CPU with every process added
([below](#by-the-number-of-cores)). Little of that is one place: when first counted, a request made about
2,600 calls of compiled Ruby and about 10,000 calls into the runtime. Most of the latter come
from value semantics: a call to a method whose name may mutate returns
`{value, receiver, inout args}`, the receiver is stored back, and objects with identity
(controller, view, output buffer) read and write their state in the process dictionary. What's
been done so far is below, by subject. Each entry gives the times of its own day, so older ones start higher.

## Against Puma and Falcon

`zsh bench/rails/servers.sh` serves the same app from RuBEAM's server, Puma 8.2.1 and Falcon 0.58
(CRuby 4.1.0 with YJIT, 8 processes each, Puma with 3 threads a process) and loads each with `wrk`.
Requests/s, with the 99th percentile of the latency in brackets; medians of three rounds of 3 s a cell, the
servers in another order each time, each warmed up with as many connections but the "first" one. Apple M1 Max
(8 fast cores and 2 slow), OTP 29, 2026-12-29 (main at 5e057a0), load average 4-10, the bench's own
included, `kern.ipc.somaxconn` at 1024:

| | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| `/posts`, 1 connection | 2,937 | 3,165 | 3,251 |
| `/posts`, 32 connections | 22,354 (3 ms) | 16,454 (5 ms) | 17,099 (3 ms) |
| `/posts`, 256 connections, first load | 21,858 (26 ms) | 17,336 (37 ms) | 17,744 (87 ms)\* |
| `/posts`, 256 connections | 22,740 (21 ms) | 17,273 (36 ms) | 17,773 (26 ms)\* |
| `/posts/3`, 1 connection | 3,295 | 3,602 | 4,444 |
| `/posts/3`, 32 connections | 25,322 (3 ms) | 18,832 (4 ms) | 19,949 (3 ms) |
| `/posts/3`, 256 connections | 25,110 (19 ms) | 20,148 (27 ms) | 20,508 (20 ms)\* |
| ten queries, 1 connection | 1,914 | 2,577 | 2,791 |
| ten queries, 32 connections | 12,954 (7 ms) | 14,029 (6 ms) | 15,745 (4 ms) |
| ten queries, 256 connections | 12,658 (43 ms) | 16,046 (38 ms) | 17,103 (29 ms)\* |
| about 1.2 ms of computing, 1 connection | 794 | 821 | 822 |
| about 1.2 ms of computing, 32 connections | 5,485 (13 ms) | 6,005 (11 ms) | 6,266 (8 ms) |
| about 1.2 ms of computing, 256 connections | 5,375 (83 ms) | 6,200 (208 ms) | 6,272 (396 ms)\* |
| 50 ms of waiting, 32 connections | 575 (61 ms) | 409 (121 ms) | 587 (59 ms) |
| 50 ms of waiting, 256 connections | 4,883 (58 ms) | 400 (663 ms) | 4,792 (60 ms) |
| `/posts`, 32, while 2 others compute | 19,230 (3 ms) | 13,702 (5 ms) | 14,333 (4 ms) |
| `/posts`, 32, while 8 others compute | 13,499 (9 ms) | 2,296 (260 ms) | 4,093 (16 ms) |
| most memory, `/posts`, `/posts/3` and ten queries | 309 MB | 720 MB | 782 MB |
| most memory in the whole run | 508 MB | 821 MB | 971 MB |
| memory after the load | 312 MB | 821 MB | 971 MB |

\* Falcon closed connections in some rounds: wrk counted 5-3,100 read errors a measurement on the pages and
8,100-10,700 on computing.

The last run on CRuby 4.0 was against 4.0.7, Puma 6.6 and Falcon 0.57: they answered 14,712 and 15,180 `/posts` with 32
connections, and RuBEAM 18,648. All three changed since, so what the newer Ruby gained alone isn't known from
this. The README's table is this run.

- **Plain pages:** RuBEAM answers 1.2-1.4 times as many requests as either with 32 and 256 connections. With one,
  they answer 1.1-1.35 times as many: a request alone is still slower here.
- **Queries:** a page of ten queries is where RuBEAM is furthest behind, 0.82 of Falcon's requests/s with 32 connections
  and 0.74 with 256. A day earlier it was 0.59 and 0.37 (9,464 and 6,429 requests/s): what each query repeats, what it asks of its
  model, and how many requests start at once are all below.
- **Computing** (`/compute`: the same Ruby in every server, its answer the same): behind both, by 3% alone, 9-12% with
  32 connections and 13-14% with 256. On CRuby 4.0 RuBEAM was ahead here. With 256 the others' slowest 1% wait
  200-400 ms, RuBEAM's 83 ms, as the BEAM takes turns between all the requests on a core.
- **Memory** is all of a server's processes added up, looked at twice a second. It's resident memory, so what forked
  processes share is counted in each: Puma's and Falcon's true figures are lower. RuBEAM stays under 325 MB on the pages, and
  the whole run took 507-596 MB at most. That was 894 MB before the requests that start at once were limited: 256
  computing at once each have a heap of their own.
- **Waiting:** Puma is held by its threads, 24 at a time. RuBEAM and Falcon wait for all at once.
- **Computing beside pages:** `/busy` computes for 200 ms by the clock. Falcon runs a request until it
  waits, so 8 of them can hold all 8 of its processes: its rounds gave 3,911-6,904 requests/s. RuBEAM's pages
  carry on, 13,409-13,634.
- **On a Mac, raise `kern.ipc.somaxconn`** (128) before measuring 256 connections: `sudo sysctl
  kern.ipc.somaxconn=1024`, until the next restart. At 128 Puma dropped 1,400-2,200 connections a round.
- **Memory:** a first boot of a new build compiled in the server's own process and held about 750 MB;
  it now compiles in a process of its own ([how](compiler.md#the-compile-cache)), and the server
  holds what a later boot does.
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

**A new build compiles apart.** The server that compiled its program held 715 MB, 20 s after it
started serving, against 199 MB for the next boot of the same build. Code loaded was 129 against 48 MB, the compiler's
context 123 MB of persistent terms, and `literal_alloc` (code constants and persistent terms) had 297 MB
of carriers for 151 MB in use: what was freed sits between live constants, so it can't go back. `serve`
now compiles in a process of its own and loads the cache: 221 MB after every page was asked for, and
46 s to listening, about 4 s more than compiling took ([how](compiler.md#the-compile-cache)).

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

**`RUBEAM_REQUEST_HEAP=<words>`** sets the heap a request's process starts with (46,000 words, 371 KB,
unless set; [why](#a-heap-the-vm-can-reuse)). A request's process grows to what the request needs, and each request running at the time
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

**The Rack env is made in Elixir.** In Ruby (`shims/rubeam/server.rb`) each header was upcased, translated and looked
up: 5 µs a request with the one header `wrk` sends, 30 with a browser's sixteen. Now common names have their keys
ready, and the env starts as a large hash, which Rails reads and writes faster. The response's headers are gone through once, not twice. With a
browser's headers, three alternated rounds, 2 s a load, load average 5-9:

| requests/s | before | after |
|---|---:|---:|
| `/posts`, 1 connection | 1,037-1,773 | 1,151-1,955 |
| `/posts`, 32 connections | 14,144-14,748 | 15,110-15,377 |
| `/posts/3`, 32 connections | 15,131-16,094 | 16,909-16,947 |
| `/posts`, 32 connections, `wrk`'s own header | 16,575-16,804 | 16,605-16,825 |

(The first round's one connection was slow for both.) `wrk` sends almost no headers, so the tables here that use it don't show this.

<a id="a-heap-the-vm-can-reuse"></a>**A heap the VM can reuse.** The VM rounds a heap up to one of its own sizes: 50,000 words were 75,113, 601 KB.
A block over 512 KB (`erts_alloc`'s `sbct`) gets memory of its own from the system, fresh for each request, and
gives it back at the end. 46,000 words are 46,422, 371 KB, which stays with the VM. `/posts` allocates
about 350 KB and `/posts/3` 250, so both finish in it without a collection, `/posts` only just. Four alternated rounds, 2 s a load, load average 5-12:

| | 50,000 words | 46,000 words |
|---|---:|---:|
| `/posts`, 32 connections, requests/s | 8,348-10,360 | 11,103-11,278 |
| `/posts/3`, 32 connections, requests/s | 9,774-11,186 | 12,034-12,196 |
| `/posts`, 256 connections, requests/s | 8,840-10,114 | 10,571-11,136 |
| `/posts`, 32 connections, CPU a request, µs | 635-642 | 575-589 |
| `/compute`, 32 connections (its heap is learned, below) | 4,400-4,525 | 4,402-4,470 |
| peak memory, `/posts`, 256 connections, MB | 261-266 | 303-313 |

Tried with it, and no better: 28,690 words (one collection a request) and 17,731 (two); all blocks up to 4 MB kept by the VM
(`+MHsbct 4096`); the request in the connection's own process, collected after each one or after every five. 600 KB more
of garbage a request costs 100-130 µs of CPU.

**A route's heap, learned.** A request that outgrows its heap collects, copying what it holds, once
or several times. The server keeps what each request used by the shape of its path (`/posts/3` and
`/posts/4` are one; a fixed array of 4,096 slots, so made-up paths can't grow it), and the next
request there starts with that much, up to 8 MB, when it's more than twice the default: a page that
grows once, as `/posts` does (to 75,000 words), was 2-5% slower starting a step bigger. `/compute`
(1.3 ms of Ruby building lists, 3.5 MB) against `main`, three alternating rounds, load average 8-16:

| | `main` | learned |
|---|---:|---:|
| `/compute`, 32 connections, requests/s | 4,652-4,750 | 5,171-5,225 |
| `/compute`, 256 connections, requests/s | 4,166-4,217 | 4,481-4,807 |
| `/compute`, CPU a request, µs | 1,895-1,922 | 1,688-1,736 |
| `/posts`, 32 connections, requests/s | 11,383-11,699 | 11,540-11,564 |

Memory after the load is the same. A fixed `RUBEAM_REQUEST_HEAP` turns it off. With no collection at
all, `/compute` still does 7-10% less at 256 connections than at 32: 256 heaps of 2.5 MB at once are
more than the caches hold.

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

**Requests at once.** <a id="requests-at-once"></a>Every request running holds its heap and its database connection, and with the cores
busy already, one more only makes the others take longer. With 256 connections, 256 requests that compute held 800-1,000 MB,
and a page of ten queries answered a third fewer requests/s than with 32. Now 4 requests a core start at once
(`RuBEAM.Native.Admission`). Past that a request starts when the cores have room, as they do while others wait for
something, or when one is done. `RUBEAM_REQUESTS_AT_ONCE=<n>` sets the number, 0 for no limit. Medians and ranges of four
alternated rounds, load average 11-16:

| | no limit | 4 a core |
|---|---:|---:|
| ten queries, 256 connections, requests/s | 6,432 (5,069-6,877) | 8,729 (7,630-8,930) |
| `/compute`, 256 connections, requests/s | 4,906 (4,736-4,945) | 5,152 (4,939-5,344) |
| the same, most memory, MB | 793 (769-835) | 495 (458-534) |
| `/posts`, 256 connections, requests/s | 18,553 (16,671-19,082) | 17,815 (17,587-18,179) |
| the same, slowest 1%, ms | 25 (23-34) | 31 (28-32) |
| ten queries, 32 connections, requests/s | 8,868 (8,641-9,195) | 9,246 (8,424-9,303) |
| `/posts`, 32, while 64 others compute 200 ms each, requests/s | 4,486 (3,687-5,038) | 4,185 (3,656-4,708) |
| `/posts`, 32, while 200 others wait 50 ms each, requests/s | 16,522 (16,043-16,600) | 14,387 (12,691-15,917) |

Those are for a line that every request stands in, which cost a page of 0.4 ms 4-8% with 256 connections and up to half its
requests/s beside 200 that wait. **So quick pages don't stand in it.** What a page's requests did last is kept in reductions (the
VM's count of work, the same on a busy machine), and one under 30,000 goes ahead: `/posts` takes 20,000, the page of ten queries
38,000, `/compute` 276,000. A page not seen yet counts as slow. And of those in line only the first looks for itself every 5 ms;
all 216 did. Medians and ranges of five alternated rounds on an M1 Pro with 8 cores, load average 8-13, after a warmup:

| | no limit | all in line | quick pages ahead |
|---|---:|---:|---:|
| `/posts`, 256 connections, requests/s | 15,345 (15,214-15,904) | 14,057 (11,236-14,671) | 15,356 (13,616-15,782) |
| the same, slowest 1%, ms | 27 (26-32) | 36 (34-147) | 29 (27-127) |
| `/posts`, 32, while 200 others wait 50 ms each, requests/s | 12,189 (9,585-12,524) | 6,580 (6,295-11,273) | 12,117 (10,693-12,495) |
| ten queries, 256 connections, requests/s | 4,424 (3,625-4,974) | 6,704 (6,426-6,745) | 6,755 (5,932-6,785) |
| `/compute`, 256 connections, most memory, MB | 688 (633-767) | 467 (442-523) | 459 (433-493) |

A cold server's first load of 256 has requests that take 1.3-1.5 s, with or without a limit.
A request counts for its first 20 ms only. With places kept until the end, the 64 computing requests left `/posts` 300 requests/s.
So requests that compute for much longer than that still hold their memory all at once.

**SQL functions in Ruby.** SQLite calls one in the middle of a query and needs the value before it goes on. The thread that
runs the query sends the arguments to the connection's own process for this, and waits. It looks for the answer for 30 µs before it
goes to sleep: 13.4 → 4.8 µs a call (CRuby: 0.6; load average 4-6). A short read runs on a normal scheduler, which must not wait, so
one that meets such a function starts over on a dirty one. Queries that call none do nothing of this, on the same connection too.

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

As in production, `N=8 zsh bench/cable/run.sh`: Puma (3 threads each) and Falcon run 8 processes with a Redis
between them, RuBEAM is still one process without one. 1,000 connections, medians of three alternating rounds with their
ranges, Apple M1 Max, 2026-12-28, load average 5-11 (Redis' own memory and CPU aren't counted):

| | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| broadcasts in a row, messages/s delivered | 571,690 (564,718-579,843) | 132,102 (129,357-137,799) | 119,017 (116,517-120,884) |
| one broadcast reaches everyone, ms | 16.4 (13.5-19.5) | 18.0 (17.1-20.5) | 17.6 (17.4-20.1) |
| actions called and answered, 50 clients, /s | 55,494 (54,416-56,581) | 30,814 (30,118-31,556) | 30,730 (27,888-31,571) |
| connections opened and subscribed, /s | 3,354 (3,289-3,444) | 1,726 (1,678-1,731) | 1,443 (1,341-1,604) |
| memory of the server, MB, with 1,000 connections | 152 | 445 | 493 |
| the same after all of the above | 173 | 502 | 535 |
| idle, % of a core | 0.7 | 2.0 | 2.5 |

(`redis-client` 0.19.1 fails with `connection_pool` 3, and every client is dropped: these ran
with `connection_pool` 2.4.1.)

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

### By the number of cores

`zsh bench/rails/cores.sh`: n processes for Puma and Falcon, n schedulers for RuBEAM, 8 connections a core.
Requests/s with the CPU time of a request in brackets, means of two rounds, Apple M1 Max (8 fast cores and
2 slow), 2026-12-27, load average 4-7, before [a heap the VM can reuse](#a-heap-the-vm-can-reuse):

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

On one core Puma answers 2.7 times as many `/posts`, on six 1.3 times. RuBEAM grows 5.1 times from one core to
six and Puma 2.5, as a request on Puma takes 2.4 times the CPU with six processes that it does with one. On
`/compute`, which reads no database, all three grow alike, 5.4-5.8 times. What makes a page cost more with more processes
hasn't been looked into; they share one SQLite file.

## Queries and records

**What a query after a request's first costs.** `/posts` makes one query, so it never showed: each further one took
62-88 µs where CRuby takes 12-20. A page with ten (`/queries` of `bench/rails/servers_app.rb`), six alternated rounds,
Apple M1 Max, 2026-12-28, load average 7-9:

| | Before | After |
|---|---:|---:|
| ten queries, 32 connections, requests/s | 4,359 | 8,611 |
| the same, CPU a request, µs: mean (range) | 1,764 (1,740-1,787) | 1,000 (988-1,008) |
| the same, 1 connection, CPU, µs | 1,038 (971-1,105) | 789 (778-805) |
| `/posts`, 32 connections, CPU, µs | 454 (448-466) | 444 (442-447) |

- **A relation's values are compiled methods** (`where_clause`, `limit_value`, …: `relation.after.rb`). Rails evals them from
  a list of names while it boots, and each call of a method made then is looked up: 24 for `Post.order(:id).last`, 66 → 58 µs (CRuby: 23).
- **The connection stays between queries.** Rails gives its connection back after each query, for other threads
  to use in between. In CRuby that's 2 µs; here the connection's state moved to the pool and back, 14 µs, and under
  load every query of every request went through the pool. Now a process that lives for one unit of work (a
  request, a `Thread`) keeps what Rails gave back until its next query or its end (`RuBEAM.Native.Pool.keep/3`; a
  request gives it back once its response is sent). To Rails it was given back: `active_connection?` is nil and the adapter is
  expired. It's kept only while at most half of the pool is out, so others always have the rest, and only
  in a pool of RuBEAM's own size: an app that sets `max_connections` or `pool` (as the `database.yml` Rails
  generates does) has all of them for others, and doesn't gain this.
- **What a query asks of its model is kept until a setting changes** (`RuBEAM.Native.Facts`). Ten queries, 32 connections:
  10,704-10,998 → 12,260-12,680 requests/s, and 777-785 → 669-677 µs of CPU a request; `/posts/3` 20,465-21,210 → 21,790-22,251
  requests/s; `/posts` within the noise (four alternated rounds, load average 9-10). µs a call, on a connection held (three
  alternated rounds, load average 6-9):

  | | before | after | CRuby 4.1 |
  |---|---:|---:|---:|
  | finding the model's pool | 1.3 | 0.7 | 0.18 |
  | making one record of its row | 3.3 | 1.9 | 0.7 |
  | `select_all`, one row | 12.8 | 11.0 | 11.6 |
  | `find_by_sql`, one row | 22.2 | 17.6 | 14.2 |
  | `find` | 25.7 | 16.7 | 12.3 |

  A query read about twenty class-level settings: the pool's name, role and shard, the primary key, the inheritance column,
  strict loading, callbacks, scopes. What they come to is now one lookup for the pool, one for `find` and one for loading records.
  Any write of class-level state, a method defined at run time, and a pool made or removed make the next to ask work it out
  again (`test/rails/ar_settings_changed.rb`). A model that has its own method for one of these (`def self.primary_key`)
  is asked each time, as is the pool inside `connected_to`. The facts are persistent terms: one that went stale is
  replaced at most once a second, as replacing it makes the VM scan every process. So a program that keeps writing
  class-level state gains nothing from them.

  A query's `begin … ensure` blocks, three inside each other, are one (1.8 µs).
- **What each query repeats is done once, or not at all.** Ten queries, 32 connections: 9,268-9,555 → 10,636-10,897 requests/s, and
  921-938 → 786-797 µs of CPU a request (four alternated rounds, load average 8-10). µs a call, on a connection held:

  | | before | after | CRuby 4.1 |
  |---|---:|---:|---:|
  | `select_all`, SQL as text | 23.2 | 13.4 | 11.5 |
  | `find_by_sql`, one row | 36.1 | 22.4 | 14.2 |
  | `find` | 31.0 | 26.6 | 12.3 |
  | taking the connection and giving it back | 6.1 | 3.8 | 0.95 |

  The names of a text query's columns were read on a dirty scheduler, and waking one took longer than the query: SQLite has them in memory,
  so they're read where the rows are (`column_names`, `patches/exqlite.patch`). A connection the process keeps (above) isn't expired and
  leased again when neither would change it (`ConnectionPool#checkin`). A `find`'s integer and string binds are made natively,
  a result keeps all but its rows from the last one with those columns, and a query's event is opened and closed around it without
  a block.
- **SQL given as text keeps its prepared statement** (`Native.SQLite.query`, the last 64 texts a connection):
  `select_all` 64 → 30 µs, `find_by_sql` 72 → 39 (CRuby: 15 and 17). Preparing it, reading its columns and closing it
  took longer than running it. SQLite prepares a kept statement again when the schema changes, and the column names are
  asked for after each run. A prepared statement no longer reads its columns' types again each time: `find` 45 → 40 (19).
- **A hash written out with distinct keys is built as it is** (`{ sql: sql, name: name, … }`), not key by key:
  3 keys 146 → 4 ns, 11 keys 1,408 → 42.

With ten queries a page Puma and Falcon still answer more, medians of three rounds before the `find` work below, on CRuby 4.0, load average 7-9 (on 4.1: [the table](#against-puma-and-falcon)):

| `/queries`, requests/s | RuBEAM | Puma | Falcon |
|---|---:|---:|---:|
| 1 connection | 1,245 | 2,465 | 2,340 |
| 32 connections | 8,465 | 12,953 | 13,757 |
| 256 connections | 6,728 | 12,724 | 14,811 |

- **What a `find` asks each time it now asks once, or not at all:** `find` 39-41 → 31 µs (CRuby 4.1: 16; builds alternated
  in fresh threads, load average 5-45). The statement cache runs its query on the connection it was given, not on one
  taken from the pool again (2 µs); whether the model has its own `default_scope` is kept until a method is defined (2);
  with no scope in force the model's name and base class aren't looked up (0.6); `SELECT` isn't upcased to see that it is
  one, a query outside a transaction doesn't ask for the current one, and whether statements are prepared doesn't make a
  Set in each thread (3 together); the rows of a `SELECT *` are used as they are without comparing the columns one by one (0.5).

What's left of a `find` (16.7 µs since) is mostly `select_all`, 11 with the statement's own 3; the record takes 2.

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

- **Short reads.** Finding a row by its id takes SQLite about 1 µs, and waking a dirty scheduler for it 5-20. A
  SELECT now starts on the scheduler its process is on (`read_step`, added to exqlite by `patches/exqlite.patch`,
  which `mix.exs` applies). It goes to a dirty one, from its first row, when it isn't
  done after 0.2 ms (the statement's next 64 runs then go there directly), when the database is locked, when another
  process is using the connection, or when the statement can write. If it has rows by then, it hands those back, and
  a dirty scheduler reads the rest. The clock is read after each row and every 20 of SQLite's opcodes, because each
  opcode may wait for the disk. Counting opcodes instead (4,000 at first) let a sum over 100 pages that weren't in
  memory hold a scheduler for 21 ms, and an unindexed scan of rows that were for 8. With the clock, neither did for
  1 ms (1.2 GB database, each run on a copy the system had no pages of, load average 10-21). What the clock can't
  interrupt is one slow read from the disk, about 0.1 ms on this laptop's SSD and more on a network disk, or one slow
  opcode, such as sorting many rows. The call alone, µs, median and slowest tenth, 3,000 of each interleaved
  (load average 20-45):

  | | dirty | here |
  |---|---:|---:|
  | one row by id, one after another | 6.5, 9.6 | 1.0, 1.1 |
  | one row by id, 200 µs apart | 8.4, 22.0 | 1.0, 2.7 |
  | 10 rows, one after another | 8.3, 13.0 | 3.6, 4.4 |
  | 10 rows, 200 µs apart | 12.4, 26.5 | 3.7, 6.0 |

  With one client, the best of six rounds went from 1,300 to 1,357 requests/s for `/posts` and 1,487 to 1,562 for
  `/posts/3` (load average 31-55: to be measured again on a quiet machine, and with 32 clients, where the noise was
  larger than any difference).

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
- **A lookup context's default details, kept.** Every view and controller makes a `LookupContext`,
  and each worked out its default details again: the locale with its fallbacks, the 35 formats, the
  handlers. They follow from the thread's locale, default locale and fallbacks table, and from
  settings that change only by writes every process sees (`ActionView::Base.default_formats`, a
  template handler registered: each bumps `Native.Notify`'s version), so with no details given
  they're kept in `Memo` under those
  (shims/patches/action_view/lookup_context.after.rb). 1,385 fewer runtime calls a `/posts`
  request (79,710 → 78,325); `/posts` 465-480 → 461 µs, `/posts/3` the same within noise (three
  alternated rounds at load average 7). `test/rails/lookup_details.rb` changes each of them
  between contexts and compares with CRuby. It found `LookupContext#locale=` setting the locale on
  a copy of `I18n.config`, which lost it; it goes through `I18n.locale=` now.

- **Template searches, layouts and view paths, kept.** A request makes four template searches (its view,
  each layout its controller may have, a partial), 2.8 µs each: the details merged and hashed, the
  prefixes gone through, the details compared. `LookupContext#find`
  (shims/patches/action_view/lookup_context.after.rb) keeps what a search found, or that it found
  nothing, in a persistent term (`RuBEAM.Native.View.template_found`), by the resolvers, the details and
  what's asked for: 0.3-0.45 µs. `clear_cache` on any resolver makes everything kept be found again.
  Only for Rails' own `FileSystemResolver`, with the cache on and no option but `formats`; at most 10,000
  searches are kept, as names can come from outside. Around the searches: `controller_path` asked
  `anonymous?` before reading its kept answer (0.5 → 0.05 µs), a layout's name was asked through `send`
  and each superclass through `respond_to?` (finding the layout 13.2 → 3.6-4.1 µs, searches
  included), and `PathRegistry.get_view_paths` calling itself wrote the paths back through each class
  (1.2 → 0.45 µs). With the two changes below (the pool, path parameters), `/posts` 445-461 → 414-419 µs,
  `/posts/3` 393-398 → 360-366 (`request.rb`, four alternated rounds, load average falling from 13 to 7).
  `test/rails/lookup_templates.rb` changes the details, the view paths, the files and the caches between
  searches, against CRuby.

- **Templates compiled as they're rendered, once.** A template that isn't compiled with the program (outside
  the view directories, with declared locals, of another handler such as `builder`) was marked as compiled in
  the request's own copy of it, so each request ran its handler (Erubi) again, only to find the method there.
  The method's name and the declared locals are kept (`RuBEAM.Native.Memo`), by the template's text, handler
  and locals, until a resolver's cache is cleared or a setting changes. A page of four lines,
  alone: 500-526 → 79-84 µs; with a partial that declares its locals 519-535 → 98-100; from
  `builder` 502-516 → 142-146 (three alternated rounds, load average 8-9; CRuby with YJIT 58, 68 and 78).
  Not kept: `render inline:`, whose text can be anything, and a handler that is a lambda (`.ruby`).
  `test/rails/views_kept.rb` changes the files, the handler and a setting between renders, against CRuby.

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
  `Notifications.instrument` also asks `listening?(name)`, which asked every subscriber's
  `silenced?` each time; it's kept with the groups now, under the same rules, with whether every
  group is a built-in one (`__rubeam_start`). `Native.Notify.kept`/`keep` read and keep an answer
  in one call (version, a process's own settings and the map together). `notifier` returns
  `@notifier` (RuBEAM has no Ractor, so `Ractors.main?` is always true), and `instrumenter`
  compares the notifier it was made for with `equal?`: `==` on two Fanouts was a dispatch that
  compared them whole. Calls from notification code 4,802 → 3,115 a `/posts` request (54 events);
  `/posts` 460-469 → 451-459 µs, `/posts/3` 401-408 → 392-397 (`phases.rb`, three alternated
  rounds, load average 4.5-7). What's left, about 19 calls an event in `Instrumenter#instrument`,
  is the compiler's: the protocol for mutating names on `payload` and `@id`, and the block's box.
- **The connection pool read without a copy.** `connection_pool`, twice a request, copied the pool out of
  an ETS table each time (0.77 µs); it's in a persistent term too, written only by
  `establish_connection` and `remove_connection` (1.75 → 1.2-1.3 µs a call).
- **Path parameters checked natively.** `check_param_encoding` goes through Rails' method only when a
  native pass finds something that isn't valid UTF-8 (0.43 → 0.15 µs). An invalid one now raises
  `BadRequest`, as in Rails: its `initialize` reads `$!`, which raised a NameError here.
- **Controller config inherits live.** A controller class's config is an InheritableOptions over
  its superclass's. In Ruby the parent is that object; here it was a copy made with the subclass,
  so a setting made on `ActionController::Base` later (a logger, `config.x = v`) never reached
  controllers already loaded. The options now keep the parent's class and read its config as it
  is (`shims/patches/abstract_controller/base.after.rb`, `active_support/ordered_options.after.rb`).
  And `config.x = v` was lost on any InheritableOptions with a parent: its Hash has a default
  proc, which the runtime didn't count as a Hash, so `x=` went to `method_missing` as a read
  (`test/rails/controller_config.rb`). A config read costs 1.8 µs against CRuby's 0.16 (each
  level a Hash miss and a block); an action makes two.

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

What a call costs, and what was done about it. Each gain is from its own day; the commit that made it
has the details.

**Dispatch on core values.** An empty action makes 303 dispatches through the runtime, at 154
sites (`RUBEAM_PROFILE_SITES`); 287 only ever see one class, mostly a String, Hash or Array. Those
are already cheap: a method call returning its argument 4 ns (YJIT 32), `s.to_s` 4 (32), `a.size`
9 (33), `a.map {}` 29 (71), `split` 223 (209). Calling the builtin directly where the receiver's type is
known would save about 10 ns a call, ~1.5 µs a request: not done. Sending core values straight to
their builtin at each site was tried too: the check that no core class changed at run time costs
what the dispatch did.

- **Core methods by the name's atom.** `Builtins` once matched a method's name, a string, against
  one clause after another (`size` on an Array: 180 ns). The calls Rails makes most are answered
  first, and the per-type functions select their clause on the name as an atom. Compiled code
  passes the atom wherever it names the method (`obj_value_mcall`, `RT.call/7`, `RT.core_call`,
  operator writes like `x[k] ||= v`), and a String or Hash subclass's call into the builtin turns
  the name into an atom once. The ~45 names converted most are matched as binaries before the atom
  table is asked (30 → 9 ns). Last step: `/posts` 448–450 → 425–427 µs, the index's render 263–266
  → 246–248 µs (`phases.rb`, load average 2–7).
- **Reads of a Hash or Array where some `[]` may mutate.** About 40 of Rails' `[]` methods mutate
  (several memoize), and the analysis goes by name. On a plain Hash or Array, `[]`, `size`, `key?`
  and `empty?` are read inline, and a mutating-by-name call on a core value it doesn't mutate goes
  to the core class's own dispatch: `xs.any?` 94 → 46-60 ns, `h.fetch` 107 → 68-85.
- **Fewer names mutate.** The analysis knows self's class in an instance method, and that a call
  on what a computed reader returns can't be written back through it: 6,821 → 6,376 names mutate.
  `blank?`/`present?` on core values are lowered (a Relation's `blank?` loads its records, so the
  name mutates): 2–3% less time for `/posts`.
- **Holders' methods don't count as changing their receiver** ([how](compiler.md#instance-variable-types)):
  they write outside the value, so there's nothing to store back. `Post#title` made every `title` in the program use the
  protocol. 6,557 → 5,292 names mutate, and of the 1,992 calls between compiled methods in a `/posts` request, 1,340 use
  the protocol instead of 1,602. Behind the server, about 2% less CPU a request. Sixteen alternated rounds, load average 9-24;
  the ranges overlap a little, but it was less in 13 of the 16 rounds for `/posts` and in 14 for `/posts/3`:

  | CPU a request, µs: mean (range) | Before | After |
  |---|---:|---:|
  | `/posts`, 32 connections | 500 (487-524) | 490 (479-499) |
  | `/posts/3`, 32 connections | 441 (432-463) | 432 (423-439) |
  | `/posts`, 1 connection | 408 (389-441) | 396 (385-409) |
- **Calls by a mutating name go straight to the method.** A plain call on self, or on an object of a class
  among the few that have the method, calls it directly with its arguments one by one (`prb_x`). A call by a name that
  mutates somewhere went through the object's module (`mod.rb_x`), with the arguments in a list: 641 calls a `/posts`
  request. They're direct now where plain ones are (`Compiler.self_static`, `obj_direct`): on self 22 → 9 ns, on another
  object 21 → 12 (plain ones: 5 and 8). Compiling the bench app takes about 5% longer. CPU a request behind the server, nine
  alternated rounds, load average 8-10, less in every round with 32 connections:

  | µs: mean (range) | Before | After |
  |---|---:|---:|
  | `/posts`, 32 connections | 490 (484-493) | 471 (465-480) |
  | `/posts/3`, 32 connections | 433 (429-439) | 418 (414-421) |
  | `/posts`, 1 connection | 391 (384-409) | 389 (374-404) |
- **Storing back only what changed.** A receiver read through a reader (`klass._find_callbacks.empty?`)
  goes back through the writer only when it changed (2.5 µs a time), and a class's writer is
  called only when the value did (`Runtime.unchanged?`). A block writes its captured variables
  back only when one changed.
- **Extensions by name.** A call on a core value asks whether the program added a method of that
  name to its class (`class String; def squish`). The table is by name first, so a name nobody
  added is one lookup, and a name no core class has a compiled method of skips it
  (`Compiler.ext_names`, `RT.call_plain`; the lookup was ~110 ns). A name ActiveSupport gives one
  core class (`String#first`) no longer slows the others: `Array#first` 174 → 82 ns (YJIT 29).
- **Constant hashes.** A constant Hash of 16 pairs or more keeps a map beside it, which `CONST[k]`,
  `fetch` and `key?` read (`RT.const_hash`): `Rack::Headers::KNOWN_HEADERS` 0.46 → 0.11 µs,
  `Rack::Mime.mime_type` 5.2 → 0.26 µs.
- **Constants kept under an atom.** Compiled code reads one by its name's atom (`RT.const_at`), as
  hashing the name as a string took half the read: 40 → 20 ns for the persistent term. A name made
  at run time (`const_get(params[:x])`) that is no atom is no constant's, and doesn't become one.
- **Sentinels first.** `v == :__missing__` dispatches `==` on whatever `v` is; `:__missing__ == v`
  compiles to `:erlang.==`. The shims' `Concurrent::Map#[]` was the busiest dispatch site of
  `/posts`: `/posts/3` 391-402 → 376-388 µs.

**Methods defined at run time** (`define_method`, `class_eval`, Rails' attribute readers) go
through the method cache: a shared ETS table, versioned, published as one persistent term that a
lookup reads first, with the version's counters inside it. Its key is one atom, and each program's
rows are a map of their own: hashing the module's and the program's names on every lookup was a
fifth of it (`MethodCache.method` 112-117 → 94 ns, timed alone). `/posts` makes ~115 a request.

- **Kept per process.** A call on an object of a compiled class keeps what it found under the
  class's module and the name's atom, with the cache's version: 196 → 93 ns a call (`class_eval`),
  166 → 67 (`define_method`). What `$handle_undefined_function` finds for a method a class's module
  lacks is kept in `persistent_term` for every process, once.
- **Names nobody defined at run time skip it.** Every definition at run time passes `RT.put_dyn`,
  which keeps their names; a call by any other name goes to the compiled method or the builtin
  directly (`x.nil?` 163 → 100 ns).
- **A method a core class gets at run time** (`Array.define_method(:none?)`) is found on every call
  path, which costs one call answering a constant until a core class changes. **Strict mode:** from
  the server's start, defining a method in a core class or including a module into one raises, so
  what the compiler decided holds for every request (`RUBEAM_STRICT=0` turns it off).

**Decided when compiling.**

- **Objects of compiled classes** are called in their module directly (35 ns, YJIT's level), also
  where the compiler can't tell the class: the module's function where it is, not through `apply`.
  `self.class` and `nil?` get Object's answer at the call site unless a method of the name was
  defined at run time: 232 → 111 ns (YJIT 41).
- **Literal keywords** go to a keyword entry of the method, `krb_x(self, a, kw values…, blk)`,
  instead of a list taken apart: 136 → 17 ns a call.
- **`attr_accessor` writers** are compiled functions, and `o.y = v` where `y=` is an accessor's writes
  the ivar at the call site: 177 → 71 ns.
- **`send` to a compiled method** goes to the named method, kept per process: 430 → 115 ns (YJIT
  68–113).
- **`respond_to?`** is kept per class and name in the method cache (1.2 → 0.55 µs in Rails); on a
  core value the call site carries the answers (0.38 → 0.08 µs).
- **`class_attribute` readers** read each class's box from its persistent term (`RT.class_attr`):
  `Post.instantiate` 9.8 → 7.8 µs. The walk up to the class that has one reads the class table, not
  the builtin `superclass` (two classes up: 282 → 204-209 ns). A class-level memo (`@h[k] ||= v` in a class method) is stored
  once per key, not rebuilt on each request.
- **Instance variable types** ([how](compiler.md#instance-variable-types)): a call on an ivar of a
  known type compiles to a direct call; a patch's RBS comments count (`Response#__headers=`).
- **A compiled block answers its parameter list**, so `Proc#arity` and `#parameters` work and Rails
  gives a `subscribe { |event| }` block the Event.

- **The busiest core methods** go ahead of the runtime's look for a method of the program's:
  `String#to_s` and `empty?`, `Symbol#to_s`, `name` and `to_sym`, `Hash#[]` and `[]=`, `Array#first`,
  all sealed. It's about 20 ns a call, 1-2% of a page at most (second table below).

**What objects with identity cost.** Holders keep their state in the process dictionary, under an integer
(`Holder.new_id`): the VM finds an integer there without hashing it. It was `{:rubeam_holder, ref}`.
The dictionary's part of an access, in ns (load average 2-4):

| Holders in the process | Read before | after | Write before | after |
|---:|---:|---:|---:|---:|
| 40 | 37 | 8 | 44 | 10 |
| 1,000 | 45 | 9 | 48 | 12 |
| 10,000 | 56 | 13 | 61 | 14 |

`:erlang.unique_integer` as it comes is no good for this: its values are 32 apart and the dictionary's buckets go
by the low bits, so with 10,000 holders a read took 78 ns. The bits that never change go to the top.

A page request makes about 350 reads and 100 writes. Behind the server, with the core methods above, 32 connections,
five alternated rounds, load average 3-11: about 3% less CPU for `/posts` (less in every round, by 13-23 µs) and 2%
for `/posts/3` (4-16 µs), whose requests/s are the same within the noise:

| | Before | After |
|---|---:|---:|
| `/posts`, CPU a request, µs | 523-545 | 504-530 |
| `/posts`, requests/s | 15,493-15,781 | 15,724-16,413 |
| `/posts/3`, CPU a request, µs | 460-473 | 444-469 |
| `/posts/3`, requests/s | 16,793-18,088 | 15,980-18,460 |

Five requests in one process gain more, as that process collects garbage, which the old keys were part of, where a
request of the server ends before it has to. In µs a request, five alternated rounds, load average 3-5:

| | Before | Core methods first | Integer keys too |
|---|---:|---:|---:|
| `/posts` | 463-472 | 456-465 | 430-438 |
| `/posts/3` | 302-314 | 300-310 | 287-297 |
| `render plain:` from a controller | 124-126 | 122-123 | 113-117 |

A changing write also copies the state's map. (`Holder.miss` reads the dictionary itself; inlining the whole read
saved 1 ns more and made the code 1.6% bigger.)
The VM's own `:erlang.get`/`put` replace Elixir's `Process` wrappers everywhere (`RuBEAM.PD`): 10%
fewer reductions, no change in time.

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

## Where a request's time goes

`/posts`, 2026-12-27, Apple M1 Max, load average 6-8, each part the difference of two pieces timed alone (`bench/rails/phases.rb`), µs:

| | RuBEAM | CRuby 4.0 YJIT |
|---|---:|---:|
| the process, or thread | 20 | 33 |
| routing and the controller | 145 | 40 |
| the query and its records | 84 | 47 |
| the view, and the rest | 143 | 70 |
| all of it | 392 | 190 |

The controller is half of the difference. One action, `self.response_body = "ok"`, with more of `ActionController::Base` each
time, best of 8 rounds, load average 7-20, µs with the process or thread:

| | RuBEAM | CRuby 4.0 YJIT |
|---|---:|---:|
| `Metal` | 49 | 41 |
| with callbacks, then rescue | 50 | 41 |
| and instrumentation | 95 | 61 |
| and parameter wrapping | 97 | 60 |
| `Base` | 119 | 65 |
| `Base`, `head :ok` | 129 | 68 |
| `Base`, `render plain: "ok"` | 170 | 76 |

Instrumentation is mostly reading the request: its parameters, filtered, and its format. **Parameters of a request with
no query and no body** were four `HashWithIndifferentAccess`es, copied and merged, to hold the route's. Now it's one, a
copy of one is `Hash#dup`, and a response without a `Vary` gets it without splitting and comparing (24 → 16 µs for the
parameters, 158 → 148 for `render plain:`, load average 15-20).

**The content type** of a page is set once, and was the busiest place of a request for calls through the runtime: the
charset lowercased, four encodings compared, two patterns matched. The header made of a registered type is kept by the type
and the charset (5.1 → 1.7 µs). `respond_to?` of a class or module is answered from `MethodCache`, as an object's is
(0.45-0.77 → 0.09 µs). Both together, best of each of four alternated rounds, load average 4-5: `/posts/3` 328-341 → 312-323 µs, `/posts`
379-390 → 373-383.

**Making the controller, its request, response and view** took 24 µs a request where CRuby takes 3. Six modules of a
controller have an `initialize` that calls `super` and sets a variable or two. Each one's arguments were bound to `*` and
`**` and spread again for the next, and each variable was a write of the object's state. `Compiler.Constructors` writes
such a chain out where it starts, when it's made of assignments of literals and of the constructor's own parameters: all of
it is one write. That goes for any program (µs):

| | before | now | CRuby |
|---|---:|---:|---:|
| `super` through two constructors, a plain class | 0.22 | 0.03 | 0.04 |
| `PostsController.new` | 1.56 | 0.24 | 0.15 |
| `Request.new` | 1.09 | 0.17 | 0.01 |
| `Response.new` | 2.45 | 1.33 | 0.60 |
| `path_parameters=` | 3.9 | 1.8 | 0.4 |
| `LookupContext.new` | 2.3 | 1.6 | 0.6 |
| all of it, up to the action | 23.9 | 11.4 | 2.6 |

The rest is what Rails works out again for each request, now kept: the default headers as a `Rack::Headers`, the class a
controller's name gives, the lookup context's details (35 formats, read without copying them: `Memo.get_shared`). A class
under another name (`Headers = ::Rack::Headers`) is called as directly as by its own. `empty?` and `key?` of a Hash
subclass, which Rails asks of parameters and headers, went from 0.36 and 0.54 µs to 0.11 and 0.26. Best of each of four
alternated rounds, load average 3-5: `/posts` 346-353 → 332-341 µs, `/posts/3` 303-322 → 303-307.

**What nearly every request asks the same way** is asked once. Four alternated rounds, load average 6-8, best of 6 rounds
of 1,000 requests each: `/posts/3` 227-237 → 201-216 µs, `/posts` 260-264 → 246-250, a route and `render plain:` 111-116 → 102-104.
The steps alone, on a request whose parameters are read (µs):

| | before | now | CRuby 4.1 |
|---|---:|---:|---:|
| the request's `formats` | 6.1 | 3.5 | 0.5 |
| the `Vary` header | 5.3 | 2.3 | 0.5 |
| `view_assigns` | 3.4 | 0.8 | 0.5 |

A request with no format in its parameters or path, not from XMLHttpRequest, and with no `Accept` or a browser's asks for HTML:
that's seen from `env`, read once, and any other goes Rails' way (`test/rails/request_formats.rb`). The first route found, when it's
anchored and has no constraints, is served without going through the blocks that would try the next one, and the request's route and path
parameters are one write. A view's variables are gathered natively.

**The response and the view** start from what's always the same. Three alternated rounds, load average 4-5, best of 6 rounds of
1,000 requests each: `/posts/3` 200-219 → 190-196 µs, `/posts` 245-259 → 231-235, a route and `render plain:` 101-102 → 93-94.
The steps alone, ten to a fresh process so that no garbage collection falls in them (µs, load average 12):

| | before | now | CRuby 4.1 |
|---|---:|---:|---:|
| sending the response (`to_a`) | 3.9 | 0.6 | 1.5 |
| making the response | 3.3 | 0.75 | 1.6 |
| the server's question whether the body is an array | 2.0 | 0.9 | 0.2 |
| closing the body | 1.2 | 0.45 | 0.2 |
| the view context | 3.5 | 2.4 | 2.0 |
| the rendering context | 1.1 | 0.7 | 0.2 |

A new response is a copy of an empty one's state (`Native.Response`), unless the class has an `initialize` of its own. A commit goes
through the headers once: with a content type, a status that has a body and nothing about caching, there's nothing to do, and any
other response goes Rails' way (`test/rails/response_sending.rb`). The lock Rails takes for a streaming action's thread isn't there. A view
gets its variables in one write (0.65 µs each before), and its form builder is asked for by the first form.

What's left of the controller against CRuby 4.1, on the build before these: finding the route and the controller (8.8 µs against 1.3), the
filtered parameters (4.6, 0.3). The I18n configuration is no longer swapped for a proxy around each action
(an action that sets a bare body 32-34 → 30 µs, load average 8-11; not measurable in a whole page): see Locales in [rails.md](rails.md).

## Next

Measured on `/posts` (December 2026): 3,420 compiled Ruby calls a request, 3,190 into the runtime,
1,550 core builtins, 1,110 holder reads, 560 `persistent_term` reads, 330 `MethodCache` lookups.
In that order:

- **Rails code that repeats the same work every request.** Done: the lookup context's default
  details, template searches, layouts and view paths (Views and tags); `listening?`, the
  instrumenter, the connection pool and the path parameters (Requests, events and logging).
- **Specializing after boot.** Boot state read as constants. Done as cheaper reads, which need no
  fallback when something changes after boot: the method cache's snapshot, constants and
  `class_attribute` (`/posts` 390-399 → 381-389 µs, `/posts/3` 335-342 → 330-349: four alternated
  rounds, load average 4-7). An earlier estimate here, 30-40 µs, was too high: `/posts` makes 80
  reads of class variables (~50 ns), 63 of constants, 43 of `class_attribute` boxes and 116 of the
  method cache, and `CoreChanged` (305) costs next to nothing. A generated function answering a
  constant takes ~10 ns, so folding what's left would save at most ~10 µs, for code made
  again whenever one changes. Left: the calls around those reads (a run-time method called
  directly, callback chains).
Measured and not worth doing (December 2026, load average 2–4):

- **Fewer names that change an argument.** Of the 1,340 calls by mutating names a `/posts` request makes, 357 are so only
  because some method of the name may change its argument. A name that changes both costs no more than one that changes
  either, so only those 357 would gain, about 4 ns each now that they're direct: 1-2 µs. Nor are a few definitions behind
  them: most of the methods only call something like `key.name` on the argument, a name that mutates in some other class.
- **Core methods' return types from Ruby's RBS signatures** (`xs.map { … }` is an Array), in place of the few written by
  hand in `Compiler.IvarTypes`. They agree with those, given whether the call has a block. But a `/posts` request makes 293
  calls through the runtime, 208 of them on core values (`RUBEAM_PROFILE_SITES`), and knowing a type saves 10-12 ns: at
  most 2.3 µs with every type known, and many of the values come from ivars, parameters and the Rack env, which these
  signatures say nothing about.
- **Types from the booted app.** Values seen at boot would type more receivers, so fewer calls would go through the protocol
  for mutating names. Now that those calls are direct, the protocol costs about 4 ns each: ~5 µs for all 1,340 of a
  `/posts` request, and the 2 µs above.
- **`Mime[]`**: 0.16 µs a call, three a request. **`current_role` and `current_shard`** without the
  empty stack: 0.03 µs a call.
- **Fixed object layouts** (ivars as tuple slots, as YJIT's shapes, but decided when compiling). At most
  ~2 µs of a request. The VM already keeps a map of up to 32 keys as an array, with its keys shared by
  its copies: a read takes 2.5-8 ns, from a tuple ~1, and a write 9 ns in both. `/posts` makes 257
  reads and 51 writes of ivars kept in the object, `/posts/3` 237 and 36 (counted in compiled code). The
  other 255 and 223 reads are holders', where the process dictionary was the cost: integer keys there were
  worth doing (Calls and method lookup).
  (Time such loops with a large `min_heap_size`: in a small heap a map update seemed to take 45-130 ns,
  all but 9 of it garbage collections.)
- **Short lists kept as lists** in vector locals (lists of 8 or fewer elements): no gain.
- **Typing more receivers of mutating names.** A call by a name some class mutates through, on a
  core receiver the compiler can't type (a method's result, a local), goes through
  `RT.obj_value_mcall`: about 12 ns more a call than the plain path, and `/posts` makes ~140 of
  them that change nothing (another ~45 really mutate). (Those are the calls through the runtime. Compiled
  methods calling each other by such names are many more: Calls and method lookup.) Tuples between compiled methods cost
  2–4 ns a call. Together about 2–3 µs of a 490 µs request.

## Small benchmarks against YJIT

`bench/run.sh` (needs `hyperfine`). Apple M1 Pro, OTP 29, Ruby 4.0.7, 2026-12-26, load average 3-9.
Every benchmark is valid Ruby, and its output is checked to be identical to CRuby's before timing.

In-program time in seconds (median of 5; excludes VM boot and compilation):

| benchmark       | ruby --yjit | ruby  | rubeam | rubeam --interp |
|-----------------|------------:|------:|---------:|------------------:|
| fib(32)         | **0.031**   | 0.189 | 0.035    | 32.3 |
| fib(32), typed  | 0.029       | 0.184 | **0.027** | 34.2 |
| integer loop    | 0.438       | 1.083 | **0.270** | – |
| value objects   | **0.195**   | 0.544 | 0.249    | 70.0 |
| collections     | 0.331       | **0.309** | 0.409 | – |
| strings / tally | 0.207       | **0.186** | 0.282 | 3.1 |
| `<<` and `a[i]` in a loop | **0.001** | 0.001 | 0.006 | 1.2 |

- **Compiled code is at YJIT's level or faster on calls and integer work.** A typed `fib`
  beats YJIT, and so does the integer loop. Loop benchmarks put the hot loop in a method
  called 100 times: YJIT has no on-stack replacement, so a single top-level loop would never
  be JIT-compiled and the comparison would be unfair to it.
- **Objects, collections and strings are 1.2-1.4× YJIT's time** (2-2.5× when last measured, on
  OTP 28, before most of the work above).
- **Wall time** adds about 260 ms to RuBEAM's (startup, the compiled program from the cache) and
  35 to YJIT's: `fib` takes 295 ms against 66. `bench/results/` has each.
- **Arrays in loops.** Arrays are immutable linked lists, which is good for pipelines and
  bad for `a[i]` (O(n)) and `a << x` (O(n) copy). The compiler handles the two loop patterns
  ported Ruby code uses:
  - **append-only accumulators:** prepend in the loop, reverse once on exit.
  - **locals indexed inside a loop (`a[i]`, `a[i] = v`, `a.pop`):** kept as an OTP `:array`
    for that scope. This gives O(log n) get/set/push. Any other read converts back to a list,
    so a vec never leaves its variable.

  `bench/weakness_push.rb` (20k appends + 20k `a[i]`) went 0.80 s → 0.004-0.006 s (YJIT: 0.001 s).
  Parameters take part too, through a whole-program fixpoint.
  A parameter indexed or forwarded *in a loop* is converted once on entry. One indexed or
  forwarded elsewhere is "tolerant": it accepts a vec as-is and still works on lists. At
  implicit-self call sites (top-level helpers, `self` methods), where every target is known
  statically, vec locals are passed to accepting parameters without conversion. A loop calling
  `step(a, i)` → `get(a, i) = a[i]` over 20k elements went 3.7 s → 0.9 ms (YJIT: 2.8 ms). Calls
  on other receivers (`obj.m(a)`) still convert, since they may reach builtins.

### What a request made again (December 2026)

What the first request works out and keeps (`@x ||= …` on the application, or on an object it holds) was its own
process's here, and gone with it. `RuBEAM.Holder.set_here` lists what a request set on objects published to every
process; in Campfire it found the application's `env_config` and the import map. Now shared: the settings each
request's env starts with, `Importmap::Map` (the page's ETag needs it: 208 asset paths and 12 directory searches a
request) and the message verifiers. `ENV["X"]` and `ENV.fetch("X", …)` ask for one variable (55 -> 0.25 µs) and don't
make a hash of all of them.

A request also worked out its `formats` twice: `fetch_header(name, &block)` stored `@env` back as it was before the
call, without the header its block had set. A call on an ivar now stores it back only if the call changed it, compared
with what it was given and not with what the ivar holds by then. `@env` writes went from 13 to 10 a request, holder
writes that change nothing from 29 to 15 on `/posts`; the time is the same within the noise (346-353 against 349-363
µs for `/posts/3`, load average 5-6).

The writes that are left aren't worth gathering. Of about 90 holder writes a page, 16 follow one to the same object in
the same method with no read between: joined, about 1 µs. The ten `@env` writes cost 5.5 µs in all, mostly the copy of
the hash (90-210 ns) and the holder's write (70 ns).

A page Campfire has in its cache: 20.7 -> 3.4 ms in one process (CRuby 0.8), 20.5 -> 5.4 ms through HTTP (CRuby on
Puma 0.9), load average 7-14.
