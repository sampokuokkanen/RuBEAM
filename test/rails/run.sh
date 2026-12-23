#!/bin/zsh
# Every Rails script against its recorded CRuby output (test/rails/*.out).
#   zsh test/rails/run.sh [name ...]
# Every test/rails/<name>.rb with a <name>.out runs: a new script is its two
# files. JOBS=4 (the default) runs that many at once, each in its own VM; a
# line is printed as each finishes.
# RAILS: a Rails master checkout (default ~/corundum-vendor/rails-master).
cd "${0:A:h}/../.."
zmodload zsh/parameter
V=${RAILS:-~/corundum-vendor/rails-master}
AR="-I $V/activesupport/lib -I $V/activemodel/lib -I $V/activerecord/lib"
AP="-I $V/activesupport/lib -I $V/activemodel/lib -I $V/actionview/lib -I $V/actionpack/lib"
OUT=$(mktemp -d)
names=($@)
if [ $#names -eq 0 ]; then
  for p in test/rails/*.rb(N); do [ -f ${p:r}.out ] && names+=(${p:t:r}); done
fi
# SHARD=2/4: the second of four parts, every fourth script (CI runs them side by side)
if [ -n "$SHARD" ]; then
  n=${SHARD%/*} of=${SHARD#*/} part=()
  for i in {1..$#names}; do (( (i - 1) % of == n - 1 )) && part+=($names[i]); done
  names=($part)
fi

run_one() {
  local f=$1 I
  case $f in
    am_*|i18n*|arel*|concern*|class_attr|ar_*) I=$AR ;;
    rails_json|event_silencing) I="-I $V/activerecord/lib $AP" ;;
    aj_*) I="$AR -I $V/activejob/lib" ;;
    cable_*) I="$AP -I $V/actioncable/lib" ;;
    active_storage*|action_text*) I="-I $V/activestorage/app/models -I $V/activestorage/app/jobs -I $V/activerecord/lib -I $V/activejob/lib -I $V/activestorage/lib -I $V/actiontext/lib $AP" ;;
    railtie_*) I="$AP -I $V/railties/lib" ;;
    *) I=$AP ;;
  esac
  ./corundum --compile $=I test/rails/$f.rb </dev/null 2>$OUT/$f.err | grep -v "^$" > $OUT/$f.out
  if [ -f test/rails/$f.out ] && grep -v "^$" test/rails/$f.out | diff -q - $OUT/$f.out >/dev/null; then
    echo "$f same"
  else
    echo "$f DIFFERENT (output and errors in $OUT)"; tail -3 $OUT/$f.err | cut -c1-300; touch $OUT/$f.failed
  fi
}

for f in $names; do
  while (( ${#jobstates} >= ${JOBS:-4} )); do sleep 0.2; done
  run_one $f &
done
wait

failed=($OUT/*.failed(N))
exit $(( $#failed > 0 ))
