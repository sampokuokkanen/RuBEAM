#!/bin/zsh
# Per-request time of /posts and /posts/3, each request in a fresh process.
#   BIN=./corundum zsh bench/rails/request.sh      (BIN=ruby: CRuby with YJIT)
# RAILS: a Rails master checkout (default ~/corundum-vendor/rails-master).
cd "${0:A:h}/../.."
V=${RAILS:-~/corundum-vendor/rails-master}
I="-I $V/activesupport/lib -I $V/activemodel/lib -I $V/activerecord/lib -I $V/actionview/lib -I $V/actionpack/lib"
DB=$(mktemp -d)/bench.db
for p in /posts /posts/3; do
  if [ "${BIN:-./corundum}" = ruby ]; then
    APP_DB=$DB P=$p ruby --yjit $=I bench/rails/request.rb 2>&1 | tail -1
  else
    APP_DB=$DB P=$p ${BIN:-./corundum} --compile $=I bench/rails/request.rb </dev/null 2>&1 | tail -1
  fi
done
