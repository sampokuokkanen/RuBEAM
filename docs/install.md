# Installing from a fresh clone

Every step from a fresh clone to a Rails app served by RuBEAM, on macOS. [Setup](setup.md) has the
versions and what each test suite needs.

RuBEAM needs Elixir master (built from source; Homebrew's Elixir release can't build it) on Erlang/OTP 29,
and a C compiler for SQLite. Running Rails also needs a Rails checkout and the gems Rails depends on,
installed with Ruby 3.3 or newer. The Elixir and Rails commits are the ones CI uses, read from
`.github/workflows/ci.yml`.

```sh
brew install erlang                     # Erlang/OTP 29
cd RuBEAM
ELIXIR_COMMIT=$(grep -o 'ELIXIR_COMMIT: [0-9a-f]*' .github/workflows/ci.yml | cut -d' ' -f2)
RAILS_COMMIT=$(grep -o 'RAILS_COMMIT: [0-9a-f]*' .github/workflows/ci.yml | cut -d' ' -f2)

# Elixir master
git init -q ~/rubeam-vendor/elixir
git -C ~/rubeam-vendor/elixir fetch -q --depth 1 https://github.com/elixir-lang/elixir $ELIXIR_COMMIT
git -C ~/rubeam-vendor/elixir checkout -q FETCH_HEAD
make -C ~/rubeam-vendor/elixir compile

# Rails master
git init -q ~/rubeam-vendor/rails-master
git -C ~/rubeam-vendor/rails-master fetch -q --depth 1 https://github.com/rails/rails $RAILS_COMMIT
git -C ~/rubeam-vendor/rails-master checkout -q FETCH_HEAD

# The gems Rails needs (Ruby 3.3 or newer)
GEM_HOME=$HOME/rubeam-vendor/gems BUNDLE_GEMFILE=test/Gemfile bundle install

# RuBEAM itself
export PATH=$HOME/rubeam-vendor/elixir/bin:$PATH
mix local.hex --force && mix deps.get && mix escript.build
```

## The benchmark app

The small Rails app the benchmarks use, on http://localhost:9292/posts:

```sh
export PATH=$HOME/rubeam-vendor/elixir/bin:$PATH GEM_PATH=$HOME/rubeam-vendor/gems
R=$HOME/rubeam-vendor/rails-master
APP_DB=/tmp/posts.db ./rubeam -I $R/activesupport/lib -I $R/activemodel/lib -I $R/activerecord/lib \
  -I $R/actionview/lib -I $R/actionpack/lib serve bench/rails/config.ru
```

The first run compiles the app and what it uses of Rails: a script with only Active Record takes 54 s on an M1 Pro, and this app has more. Later runs start from the cache (`~/.cache/rubeam`) in seconds.
