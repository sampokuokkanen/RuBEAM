#!/bin/zsh
# Every Rails script against its recorded CRuby output (test/rails/*.out).
#   zsh test/rails/run.sh [name ...]
# RAILS: a Rails master checkout (default ~/corundum-vendor/rails-master).
cd "${0:A:h}/../.."
V=${RAILS:-~/corundum-vendor/rails-master}
AR="-I $V/activesupport/lib -I $V/activemodel/lib -I $V/activerecord/lib"
AP="-I $V/activesupport/lib -I $V/activemodel/lib -I $V/actionview/lib -I $V/actionpack/lib"
OUT=$(mktemp -d)
names=($@)
[ $#names -eq 0 ] && names=(am_basics i18n_basics arel_basics ar_basics ar_sql ar_pool ar_events ar_kept boot_order routes_basics routes_dsl concern_base class_attr controller_api rails_json views_basic views_runtime tag_helpers execution_state railtie_config notifications controller_config flash_types)
# SHARD=2/4: the second of four parts, every fourth script (CI runs them side by side)
if [ -n "$SHARD" ]; then
  n=${SHARD%/*} of=${SHARD#*/} part=()
  for i in {1..$#names}; do (( (i - 1) % of == n - 1 )) && part+=($names[i]); done
  names=($part)
fi
fail=0
for f in $names; do
  case $f in
    am_*|i18n*|arel*|concern*|class_attr|ar_*) I=$AR ;;
    rails_json) I="-I $V/activerecord/lib $AP" ;;
    railtie_*) I="$AP -I $V/railties/lib" ;;
    *) I=$AP ;;
  esac
  ./corundum --compile $=I test/rails/$f.rb </dev/null 2>$OUT/$f.err | grep -v "^$" > $OUT/$f.out
  if grep -v "^$" test/rails/$f.out | diff -q - $OUT/$f.out >/dev/null; then
    echo "$f same"
  else
    echo "$f DIFFERENT (output and errors in $OUT)"; tail -3 $OUT/$f.err | cut -c1-300; fail=1
  fi
done
exit $fail
