# The shop behind a server (servers.sh, APP=shop, which makes its database)
require_relative "config/environment"
run Rails.application
