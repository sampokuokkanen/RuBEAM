#!/bin/zsh
# Time whole requests of a Rails application (shop.rb).
#   BIN=./rubeam zsh bench/rails/shop.sh      (BIN=ruby: CRuby with YJIT)
# RAILS: a Rails master checkout (default ~/rubeam-vendor/rails-master). SHOW=1 prints the pages' digests instead.
cd "${0:A:h}/../.."
V=${RAILS:-~/rubeam-vendor/rails-master}
I=(); for l in activesupport activemodel activerecord actionview actionpack railties; do I+=(-I $V/$l/lib); done
export SHOP_DB=$(mktemp -d)/shop.db
# (as a Rails application has it beside its config.ru: what its attribute readers are compiled from)
export RUBEAM_SCHEMA_CACHE=$PWD/bench/rails/shop/db/schema.rb
if [ "${BIN:-./rubeam}" = ruby ]; then
  ruby --yjit $I bench/rails/shop.rb </dev/null
else
  ${BIN:-./rubeam} --compile $I bench/rails/shop.rb </dev/null
fi
