# The shop behind a server (servers.sh, APP=shop): its database is made before, at SHOP_DB
ENV["DATABASE_URL"] = "sqlite3:#{ENV.fetch("SHOP_DB")}"
require_relative "config/environment"
run Rails.application
