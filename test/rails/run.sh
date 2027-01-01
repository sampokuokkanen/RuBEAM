#!/bin/zsh
# Every Rails script against its recorded CRuby output (test/rails/*.out).
#   zsh test/rails/run.sh [name ...]
# Every test/rails/<name>.rb with a <name>.out runs: a new script is its two
# files. JOBS=4 (the default) runs that many at once, each in its own VM; a
# line is printed as each finishes.
# RAILS: a Rails master checkout (default ~/rubeam-vendor/rails-master).
cd "${0:A:h}/../.."
zmodload zsh/parameter
V=${RAILS:-~/rubeam-vendor/rails-master}
AR="-I $V/activesupport/lib -I $V/activemodel/lib -I $V/activerecord/lib"
AP="-I $V/activesupport/lib -I $V/activemodel/lib -I $V/actionview/lib -I $V/actionpack/lib"
OUT=$(mktemp -d)
# A cache of their own, with room for every script twice (two builds, see RuBEAM.Cache)
# and more: with less than all of them, each run pushes out what the next needs.
export RUBEAM_CACHE_DIR=${RUBEAM_CACHE_DIR:-~/.cache/rubeam-rails} RUBEAM_CACHE_KEEP=${RUBEAM_CACHE_KEEP:-$(( 3 * $(ls test/rails/*.rb | wc -l) ))}
# Half the time to compile, or less. CI's `shipped` jobs set it to 0, for some of the
# scripts: there they run as programs ship.
export RUBEAM_QUICK_COMPILE=${RUBEAM_QUICK_COMPILE:-1}
names=($@)
if [ $#names -eq 0 ]; then
  for p in test/rails/*.rb(N); do [ -f ${p:r}.out ] && names+=(${p:t:r}); done
fi
# SHARD=2/4: the second of four parts (CI runs them side by side). The longest
# script first, each goes to the part with the least to do so far, by the seconds
# each took to compile and run in CI (seconds.txt; a script not in it counts as
# 150, and goes after the others: adding one leaves them where they were, with
# the programs CI has cached for their part). Old times only make the parts less
# even. One machine takes twice as long as another, so these are the mean of
# seven runs. To take them from a CI run:
#   gh run view <id> --log | sed -nE 's/.*Z ([a-z0-9_]+) same ([0-9]+) s$/\1 \2/p' |
#     sort -k1,1 -k2,2nr | sort -u -k1,1 | sort -k2,2nr -k1,1 > test/rails/seconds.txt
if [ -n "$SHARD" ]; then
  n=${SHARD%/*} of=${SHARD#*/} part=() load=()
  typeset -A took
  while read -r f s; do took[$f]=$s; done < test/rails/seconds.txt
  for i in {1..$of}; do load+=(0); done
  for l in ${(f)"$(for f in $names; do echo "${took[$f]:-150} $f $(( ! ${+took[$f]} ))"; done | LC_ALL=C sort -k3,3n -k1,1nr -k2,2 | cut -d' ' -f1,2)"}; do
    least=1
    for i in {1..$of}; do (( load[i] < load[least] )) && least=$i; done
    (( load[least] += ${l% *} ))
    (( least == n )) && part+=(${l#* })
  done
  names=($part)
fi

# (as Ruby looks for gems without it)
[ -z "$GEM_PATH" ] && export GEM_PATH=$(ruby -e 'print Gem.path.join(":")')

run_one() {
  local f=$1 I from=$SECONDS
  # `# needs the gem noticed 2.9.3`, a line for each: gems that aren't in test/Gemfile (one wants another version of
  # something that's there). CI installs them for the script; here it runs where they are. On the load path by hand: a
  # Gemfile.lock that's read (BUNDLE_GEMFILE) doesn't have them
  local gem at own=
  for gem in ${(f)"$(sed -n 's/^# needs the gem //p' test/rails/$f.rb)"}; do
    at=(${^${(s.:.)GEM_PATH}}/gems/${gem/ /-}(N))
    (( $#at )) && { own+=" -I $at[1]/lib"; continue; }
    if [ -n "$CI" ]; then
      gem install ${gem% *} -v ${gem#* } --ignore-dependencies --no-document -i ${GEM_PATH%%:*} >/dev/null &&
        { own+=" -I ${GEM_PATH%%:*}/gems/${gem/ /-}/lib"; continue; }
      echo "$f DIFFERENT: the gem $gem couldn't be installed"; touch $OUT/$f.failed; return
    fi
    echo "$f skipped: the gem $gem isn't installed"; return
  done
  case $f in
    am_*|i18n*|arel*|concern*|class_attr|ar_*) I=$AR ;;
    rails_json|event_silencing|controller_runtime) I="-I $V/activerecord/lib $AP" ;;
    aj_*) I="$AR -I $V/activejob/lib" ;;
    mailer_*) I="$AP -I $V/activejob/lib -I $V/actionmailer/lib" ;;
    cable_*) I="$AP -I $V/actioncable/lib" ;;
    active_storage*|action_text*) I="-I $V/activestorage/app/models -I $V/activestorage/app/jobs -I $V/activerecord/lib -I $V/activejob/lib -I $V/activestorage/lib -I $V/actiontext/lib $AP" ;;
    railtie_engine_helpers) I="-I test/rails/helpers_engine/lib $AP -I $V/railties/lib" ;;
    railtie_responses) I="-I $V/actioncable/lib $AP -I $V/railties/lib" ;;
    railtie_mailer) I="-I $V/activejob/lib -I $V/actionmailer/lib $AP -I $V/railties/lib" ;;
    railtie_job_hook|railtie_jobs|railtie_signed_ids|railtie_solid_queue|railtie_noticed|railtie_api_only) I="-I $V/activerecord/lib -I $V/activejob/lib $AP -I $V/railties/lib" ;;
    railtie_*) I="$AP -I $V/railties/lib" ;;
    gem_hashie_geocoder) I=$AR ;;
    gem_views) I="-I test/rails/gem_views_gem/lib $AP" ;;
    *) I=$AP ;;
  esac
  # (a script with a schema cache beside it is compiled with its readers: RuBEAM.SchemaReaders)
  local sc=; [ -f test/rails/$f.schema_cache.yml ] && sc=test/rails/$f.schema_cache.yml
  RUBEAM_SCHEMA_CACHE=$sc ./rubeam --compile $=I $=own test/rails/$f.rb </dev/null 2>$OUT/$f.err | grep -v "^$" > $OUT/$f.out
  if [ -f test/rails/$f.out ] && grep -v "^$" test/rails/$f.out | diff -q - $OUT/$f.out >/dev/null; then
    echo "$f same $((SECONDS - from)) s"
  else
    echo "$f DIFFERENT (output and errors in $OUT)"; tail -3 $OUT/$f.err | cut -c1-300; touch $OUT/$f.failed
  fi
}

[ -n "$LIST" ] && { print -l $names; exit; }   # LIST=1: only says what would run
for f in $names; do
  while (( ${#jobstates} >= ${JOBS:-4} )); do sleep 0.2; done
  run_one $f &
done
wait

failed=($OUT/*.failed(N))
exit $(( $#failed > 0 ))
