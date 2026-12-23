#!/bin/zsh
# Corundum's server against Puma and Falcon (CRuby with YJIT), on the same app.
#   zsh bench/rails/servers.sh [corundum puma falcon]     (SECS=3 a measurement)
# Puma and Falcon run N=8 processes, Puma with THREADS=3 each; Corundum is one
# process. Database connections: 5 a process for Puma and Falcon (40 in all), 16
# for Corundum (POOL): 5 for all its cores made requests wait for one another.
# For each server:
#   /posts, /posts/3   with 1, 32 and 256 connections
#   /wait              50 ms of sleeping, 256 connections: how much waits at once
#   /posts, 2, 8 busy  its latency while 2 or 8 other connections ask for 200 ms of
#                      computing (by the clock: a server that shares a core between
#                      requests computes less in it)
#   memory             of all its processes, before and after the load
# wrk runs on the same machine and takes its share of the cores.
cd "${0:A:h}/../.."
V=${RAILS:-~/corundum-vendor/rails-master}
I=(-I $V/activesupport/lib -I $V/activemodel/lib -I $V/activerecord/lib -I $V/actionview/lib -I $V/actionpack/lib)
export APP_DB=$(mktemp -d)/app.db
U=http://127.0.0.1:9378 N=${N:-8} S=${SECS:-3}s
[ $# -eq 0 ] && set -- corundum puma falcon
ruby $I -e 'require "./bench/rails/app"' || exit 1

# resident memory of a process and everything under it, in MB
mem() {
  ps -Ao pid=,ppid=,rss= | awk -v root=$1 '{p[$1]=$2; m[$1]=$3} END {
    for (i in p) { j=i; while (j != root && (j in p) && j > 1) j=p[j]; if (j == root) t+=m[i] } printf "%d MB", t/1024 }'
}
load() { # name, path, connections
  [[ $1 == *${ONLY}* ]] || return
  local t=$(( $3 < 4 ? $3 : 4 ))
  wrk -t$t -c$3 -d$S --latency $U$2 | awk -v n="$1" '
    /50%/ {a=$2} /99%/ {b=$2} /Requests\/sec/ {r=$2} /Non-2xx|Socket errors/ {e=e " " $0}
    END {printf "  %-24s %8.0f req/s   p50 %-9s p99 %-9s%s\n", n, r, a, b, e}'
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
    corundum) SEED=0 POOL=${POOL:-16} ${BIN:-./corundum} $I serve bench/rails/servers.ru -p 9378 -o 127.0.0.1 ;;
    puma) SEED=0 RACK_ENV=production ruby --yjit $I -S puma --no-config -e production -w $N -t ${THREADS:-3}:${THREADS:-3} -b tcp://127.0.0.1:9378 bench/rails/servers.ru ;;
    falcon) SEED=0 RACK_ENV=production ruby --yjit $I -r ./bench/rails/fibers -S falcon serve -b $U -n $N -c bench/rails/servers.ru ;;
  esac > $LOG 2>&1 </dev/null &
  P=$!
  for i in {1..600}; do nc -z 127.0.0.1 9378 2>/dev/null && break; kill -0 $P 2>/dev/null || break; sleep 0.5; done
  if ! ruby bench/rails/check.rb > $LOG.pages 2>&1 || ! grep -q '^/posts/3 200' $LOG.pages; then
    echo "$s didn't serve the pages:"; tail -5 $LOG $LOG.pages | cut -c1-300; stop; continue
  fi
  sleep 2
  echo "$s (pages $(grep -v "^/posts/99" $LOG.pages | cksum | cut -d" " -f1)), at start $(mem $P), load average $(uptime | sed 's/.*averages*: //')"
  for u in posts posts/3; do wrk -t4 -c32 -d2s $U/$u >/dev/null; done   # warm up: YJIT compiles, connections open
  for u in posts posts/3; do for c in 1 32 256; do load "/$u, $c conn." /$u $c; done; done
  load "/wait, 256 conn." /wait 256
  for b in 2 8; do
    wrk -t1 -c$b -d$(( ${S%s} + 2 ))s $U/busy >/dev/null & B=$!
    sleep 1; load "/posts, 32, $b busy" /posts 32; wait $B
  done
  echo "  after the load $(mem $P)"
  stop
  for i in {1..50}; do nc -z 127.0.0.1 9378 2>/dev/null || break; sleep 0.2; done
done
