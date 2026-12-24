#!/bin/zsh
# Action Cable on Corundum, Puma and Falcon: zsh bench/cable/run.sh [corundum puma falcon]
# (CONNS="1000"; one process each: Rails' async adapter reaches no further)
cd "${0:A:h}/../.."
V=${RAILS:-~/corundum-vendor/rails-master} PORT=9391
I=(); for l in activesupport activemodel activerecord actionview actionpack actioncable; do I+=(-I $V/$l/lib); done
[ $# -eq 0 ] && set -- corundum puma falcon
ulimit -n 20000
P=; stop() { [ -n "$P" ] && kill $P 2>/dev/null && wait $P 2>/dev/null; P= }
trap stop EXIT; trap 'exit 1' INT TERM HUP PIPE
for s in $@; do for n in ${=CONNS:-1000}; do
  if nc -z 127.0.0.1 $PORT 2>/dev/null; then echo "something is listening on port $PORT already"; exit 1; fi
  LOG=$(mktemp)
  case $s in
    corundum) ${BIN:-./corundum} $I serve bench/cable/config.ru -p $PORT -o 127.0.0.1 ;;
    puma) RACK_ENV=production ruby --yjit -W0 $I -S puma --no-config -e production -t 5:5 -b tcp://127.0.0.1:$PORT bench/cable/config.ru ;;
    falcon) RACK_ENV=production ruby --yjit -W0 $I -S falcon serve -b http://127.0.0.1:$PORT -n 1 -c bench/cable/config.ru ;;
  esac > $LOG 2>&1 </dev/null &
  P=$!
  for i in {1..600}; do nc -z 127.0.0.1 $PORT 2>/dev/null && break; kill -0 $P 2>/dev/null || break; sleep 0.3; done
  echo "$s, load average $(uptime | sed 's/.*averages*: //')"
  elixir bench/cable/load.exs $PORT $n $P 2>&1 | head -30
  stop
done; done
