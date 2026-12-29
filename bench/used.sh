#!/bin/zsh
# Writes lib/rubeam/cold/used.txt: the methods of Rails and the gems that programs call,
# which slim classes keep (RuBEAM.Cold). Taken from every Rails script and the bench app,
# in a VM that notes each function that runs. Run it when Rails or the scripts have
# changed a lot: a method that isn't in the list costs its class one load.
#   zsh bench/used.sh            (as long as test/rails/run.sh takes)
#   zsh bench/used.sh <dir>      puts recordings made before together
cd "${0:A:h}/.."
D=${1:-$(mktemp -d)}
if [ $# -eq 0 ]; then
  export ERL_FLAGS="+JPcover function" RUBEAM_RECORD_USED=$D
  stop() { echo "$1: the list is as it was. To make it from what was recorded all the same: zsh bench/used.sh $D"; exit 1; }
  zsh test/rails/run.sh || stop "not every Rails script was the same"
  # (a quiet server's list is written every second)
  RAILS=${RAILS:-~/rubeam-vendor/rails-master} I=()
  for l in activesupport activemodel activerecord actionview actionpack; do I+=(-I $RAILS/$l/lib); done
  APP_DB=$(mktemp -d)/app.db ./rubeam $I serve bench/rails/servers.ru -p 9378 -o 127.0.0.1 >/dev/null 2>&1 </dev/null & P=$!
  for i in {1..1200}; do nc -z 127.0.0.1 9378 2>/dev/null && break; kill -0 $P || exit 1; sleep 0.2; done
  ruby bench/rails/check.rb >/dev/null; ok=$?; sleep 3; kill $P
  (( ok == 0 )) || stop "the bench app's check failed"
fi
# (a class that a script or the bench app defines isn't the library's: one with a superclass, or
# without one and not at the start of a line in Rails, a gem, Ruby's library or a shim, which a script may reopen)
RAILS=${RAILS:-~/rubeam-vendor/rails-master}
mine=(test/rails/*.rb bench/rails/*.rb bench/rails/app/**/*.rb(N))
theirs=$(find $RAILS/*/lib $RAILS/*/app $(ruby -e 'puts Gem.path.map { |d| "#{d}/gems" }.select { |d| File.directory?(d) }, RbConfig::CONFIG["rubylibdir"]') shims lib -name '*.rb' -print0 | xargs -0 sed -nE 's/^(class|module) ([A-Z][A-Za-z0-9_:]*).*/\2/p' | sort -u)
own=$({ cat $mine | sed -nE 's/^ *class ([A-Z][A-Za-z0-9_:]*) *<.*/\1/p'
  comm -23 <(cat $mine | sed -nE 's/^ *class ([A-Z][A-Za-z0-9_]*) *($|[;#]).*/\1/p' | sort -u) <(echo $theirs) } | sort -u | sed 's/::/__/g; s/^/C_/' | tr '\n' ' ')
cat $D/*.used | awk -v own="$own" '
  BEGIN { n = split(own, o, " "); for (i = 1; i <= n; i++) mine[o[i]] = 1 }
  $1 in mine { next }
  { for (i = 2; i <= NF; i++) print $1, $i }' | LC_ALL=C sort -u | awk '
  $1 != last { if (last != "") print line; last = $1; line = $1 }
  { line = line " " $2 }
  END { print line }' > $D/list
(( $(wc -w < $D/list) > 4000 )) || { echo "too few methods to be right: $D/list"; exit 1; }
cp $D/list lib/rubeam/cold/used.txt
wc lib/rubeam/cold/used.txt
