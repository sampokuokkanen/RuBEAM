#!/bin/zsh
# Per-request time of /posts and /posts/3, each request in a fresh process.
#   BIN=./rubeam zsh bench/rails/request.sh      (BIN=ruby: CRuby with YJIT)
# RAILS: a Rails master checkout (default ~/rubeam-vendor/rails-master).
cd "${0:A:h}/../.."
# (YJIT needs several thousand requests to warm up: after 1,500 it's still a third slower)
export N=${N:-1000} ROUNDS=${ROUNDS:-12}
V=${RAILS:-~/rubeam-vendor/rails-master}
I="-I $V/activesupport/lib -I $V/activemodel/lib -I $V/activerecord/lib -I $V/actionview/lib -I $V/actionpack/lib"
DB=$(mktemp -d)/bench.db
for p in /posts /posts/3; do
  if [ "${BIN:-./rubeam}" = ruby ]; then
    APP_DB=$DB P=$p ruby --yjit $=I bench/rails/request.rb 2>&1 | tail -1
  else
    APP_DB=$DB P=$p ${BIN:-./rubeam} --compile $=I bench/rails/request.rb </dev/null 2>&1 | tail -1
  fi
done
