#!/bin/zsh
# RuBEAM's server against Puma and Falcon (CRuby with YJIT), on the same app.
#   zsh bench/rails/servers.sh [rubeam puma falcon]     (SECS=3 a measurement)
# Puma and Falcon run N=8 processes, Puma with THREADS=3 each; RuBEAM is one
# process. Database connections: 5 a process for Puma and Falcon, 16 a core for
# RuBEAM, which are Rails' default and RuBEAM's (POOL=n sets another).
# For each server:
#   /posts, /posts/3   with 1, 32 and 256 connections
#   /queries           ten queries and little else, 1, 32 and 256 connections
#   /posts, first      the first load of 256 connections, after a warmup with 32
#                      (the others are warmed up with as many as they measure)
#   /compute           a fixed amount of Ruby work, 1, 32 and 256 connections
#   /wait              50 ms of sleeping, 32 and 256 connections: how much waits at once
#   /posts, 2, 8 busy  its latency while 2 or 8 other connections ask for 200 ms of
#                      computing (by the clock: a server that shares a core between
#                      requests computes less in it)
#   memory             of all its processes: at the start, the most during each measurement
#                      ("max", looked at twice a second) and in the whole run, and after the
#                      load. It's resident memory added up, so pages that forked processes
#                      share are counted in each.
# APP=shop serves the Rails application of shop.rb instead (183 routes, all of Rails' middleware, a session, pages
# with up to 21 records): each of its pages with 1 and 32 connections, and the memory.
# wrk runs on the same machine and takes its share of the cores.
cd "${0:A:h}/../.."
V=${RAILS:-~/rubeam-vendor/rails-master}
I=(-I $V/activesupport/lib -I $V/activemodel/lib -I $V/activerecord/lib -I $V/actionview/lib -I $V/actionpack/lib -I $V/railties/lib)
export APP_DB=$(mktemp -d)/app.db SHOP_DB=$(mktemp -d)/shop.db
CONFIG=bench/rails/servers.ru VIEWS=()
SHOP=(${=PAGES:-/shops /shops/2-shop-1 /shops/2-shop-1/products/25 /ja/guides /things7/3/parts/4 /admin/orders})
FIRST=(${=PAGES:-/posts/3})
U=http://127.0.0.1:9378 N=${N:-8} S=${SECS:-3}s
[ $# -eq 0 ] && set -- rubeam puma falcon
if [ "$APP" = shop ]; then
  CONFIG=bench/rails/shop/config.ru VIEWS=(--views bench/rails/shop/app/views)
  export PAGES="$SHOP" DATABASE_URL=sqlite3:$SHOP_DB RUBEAM_SCHEMA_CACHE=$PWD/bench/rails/shop/db/schema.rb
  ruby $I -e 'require "./bench/rails/shop/config/environment"; load "./bench/rails/shop/db/seeds.rb"' || exit 1
else
  ruby $I -e 'require "./bench/rails/app"' || exit 1
fi

# resident memory of a process and everything under it, in MB
mem() {
  ps -Ao pid=,ppid=,rss= | awk -v root=$1 '{p[$1]=$2; m[$1]=$3} END {
    for (i in p) { j=i; while (j != root && (j in p) && j > 1) j=p[j]; if (j == root) t+=m[i] } printf "%d MB", t/1024 }'
}
# its memory twice a second, a line each, as long as it runs
watch_memory() {
  trap - EXIT
  while kill -0 $1 2>/dev/null; do mem $1 | awk '{print $1}'; sleep 0.5; done
}
load() { # name, path, connections
  [[ $1 == *${ONLY}* ]] || return
  local t=$(( $3 < 4 ? $3 : 4 ))
  # (warm at this many connections: the first load of 256 opens database
  # connections and fills caches, which is the "first" line's to measure)
  [ -n "$4" ] || { wrk -t$t -c$3 -d1s -H 'X-Admin: yes' $U$2 >/dev/null; sleep 0.5; }
  local from=$(( $(wc -l < $MEM) + 1 )) out
  out=$(wrk -t$t -c$3 -d$S -H 'X-Admin: yes' --latency $U$2)
  print -r -- $out | awk -v n="$1" -v m="$(tail -n +$from $MEM | sort -n | tail -1)" '
    /50%/ {a=$2} /99%/ {b=$2} /Requests\/sec/ {r=$2} /Non-2xx|Socket errors/ {e=e " " $0}
    END {printf "  %-24s %8.0f req/s   p50 %-9s p99 %-9s max %5d MB%s\n", n, r, a, b, m, e}'
}

# (a server left on the port would be measured under another's name)
P=
stop() { [ -n "$P" ] && kill $P 2>/dev/null && wait $P 2>/dev/null; P= }
trap stop EXIT; trap 'exit 1' INT TERM HUP PIPE
for s in $@; do
  if nc -z 127.0.0.1 9378 2>/dev/null; then echo "something is listening on port 9378 already"; exit 1; fi
  # (ONLY=wait: just the measurements whose name has it)
  LOG=$(mktemp)
  case $s in
    rubeam) SEED=0 RACK_ENV=production ${BIN:-./rubeam} $VIEWS $I serve $CONFIG -p 9378 -o 127.0.0.1 ;;
    puma) SEED=0 RACK_ENV=production ruby --yjit $I -S puma --no-config -e production -w $N -t ${THREADS:-3}:${THREADS:-3} -b tcp://127.0.0.1:9378 $CONFIG ;;
    falcon) SEED=0 RACK_ENV=production ruby --yjit $I -r ./bench/rails/fibers -S falcon serve -b $U -n $N -c $CONFIG ;;
  esac > $LOG 2>&1 </dev/null &
  P=$!
  for i in {1..600}; do nc -z 127.0.0.1 9378 2>/dev/null && break; kill -0 $P 2>/dev/null || break; sleep 0.5; done
  if ! ruby bench/rails/check.rb > $LOG.pages 2>&1 || ! grep -q "^$FIRST[1] 200" $LOG.pages; then
    echo "$s didn't serve the pages:"; tail -5 $LOG $LOG.pages | cut -c1-300; stop; continue
  fi
  sleep 2
  MEM=$(mktemp); watch_memory $P > $MEM 2>/dev/null &
  echo "$s (pages $(grep -v "^/posts/99" $LOG.pages | cksum | cut -d" " -f1)), at start $(mem $P), load average $(uptime | sed 's/.*averages*: //')"
  if [ "$APP" = shop ]; then
    for u in $SHOP; do wrk -t4 -c32 -d2s -H 'X-Admin: yes' $U$u >/dev/null; done
    for u in $SHOP; do for c in 1 32; do load "$u, $c" $u $c; done; done
  else
    for u in posts posts/3; do wrk -t4 -c32 -d2s $U/$u >/dev/null; done   # warm up: YJIT compiles, connections open
    load "/posts, 256, first" /posts 256 cold
    for u in posts posts/3; do for c in 1 32 256; do load "/$u, $c conn." /$u $c; done; done
    for c in 1 32 256; do load "/queries, $c conn." /queries $c; done
    for c in 1 32 256; do load "/compute, $c conn." /compute $c; done
    for c in 32 256; do load "/wait, $c conn." /wait $c; done
    for b in 2 8; do
      wrk -t1 -c$b -d$(( ${S%s} + 2 ))s $U/busy >/dev/null & B=$!
      sleep 1; load "/posts, 32, $b busy" /posts 32; wait $B
    done
  fi
  echo "  after the load $(mem $P), max $(sort -n $MEM | tail -1) MB"
  stop
  for i in {1..50}; do nc -z 127.0.0.1 9378 2>/dev/null || break; sleep 0.2; done
done
