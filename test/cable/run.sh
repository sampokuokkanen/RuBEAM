#!/bin/zsh
# Action Cable over real WebSockets: client.rb talks to bench/cable/app.rb served by
# Corundum, and has to hear what it heard from Puma (chat.out).
#   zsh test/cable/run.sh        RECORD=1 zsh test/cable/run.sh   records Puma's
cd "${0:A:h}/../.."
V=${RAILS:-~/corundum-vendor/rails-master} PORT=${PORT:-9391}
I=(); for l in activesupport activemodel activerecord actionview actionpack actioncable; do I+=(-I $V/$l/lib); done
if nc -z 127.0.0.1 $PORT 2>/dev/null; then echo "something is listening on port $PORT already"; exit 1; fi
LOG=$(mktemp) OUT=$(mktemp)
if [ -n "$RECORD" ]; then
  RACK_ENV=production ruby -W0 $I -S puma --no-config -e production -t 5:5 -b tcp://127.0.0.1:$PORT bench/cable/config.ru > $LOG 2>&1 </dev/null &
else
  ${BIN:-./corundum} $I serve bench/cable/config.ru -p $PORT -o 127.0.0.1 > $LOG 2>&1 </dev/null &
fi
P=$!
trap 'kill $P 2>/dev/null; wait $P 2>/dev/null' EXIT
# (a cold compile takes a while)
for i in {1..1200}; do nc -z 127.0.0.1 $PORT 2>/dev/null && break; kill -0 $P 2>/dev/null || break; sleep 0.5; done
PORT=$PORT ruby -W0 test/cable/client.rb > $OUT 2>&1
if [ -n "$RECORD" ]; then cp $OUT test/cable/chat.out; echo "recorded $(wc -l < $OUT) lines"; exit 0; fi
if diff test/cable/chat.out $OUT; then echo "cable same"; else tail -20 $LOG; exit 1; fi
