#!/bin/zsh
# Serve the app on port 9378, check its pages, load it with wrk.
#   BIN=./corundum zsh bench/rails/load.sh   (BIN=ruby: CRuby YJIT under Falcon, N processes)
#   WRK="-t1 -c1 -d5s" for one connection at a time
cd "${0:A:h}/../.."
V=${RAILS:-~/corundum-vendor/rails-master}
I="-I $V/activesupport/lib -I $V/activemodel/lib -I $V/activerecord/lib -I $V/actionview/lib -I $V/actionpack/lib"
export APP_DB=$(mktemp -d)/app.db
LOG=$(mktemp)
if [ "$BIN" = ruby ]; then
  ruby $=I -e 'require "./bench/rails/app"' || exit 1
  SEED=0 ruby --yjit $=I -S falcon serve -b http://127.0.0.1:9378 -n ${N:-8} -c bench/rails/config.ru > $LOG 2>&1 </dev/null &
else
  ${BIN:-./corundum} $=I serve bench/rails/config.ru -p 9378 -o 127.0.0.1 > $LOG 2>&1 </dev/null &
fi
SP=$!
for i in $(seq 1 900); do nc -z 127.0.0.1 9378 2>/dev/null && break; kill -0 $SP 2>/dev/null || break; sleep 1; done
if kill -0 $SP 2>/dev/null; then
  ruby bench/rails/check.rb | head -1
  for u in posts posts/3; do echo "== /$u"; wrk ${=WRK:--t4 -c32 -d5s} http://127.0.0.1:9378/$u | grep -i "requests/sec\|latency\|non-2xx"; done
  kill $SP; wait $SP 2>/dev/null
else
  tail -5 $LOG | cut -c1-400
fi
