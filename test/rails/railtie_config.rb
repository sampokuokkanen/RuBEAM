# Railtie configuration (method_missing on Railtie::Configuration and on
# OrderedOptions, written back through readers), railtie identity, and
# Rails::Paths (shims/patches/rails/*.rb)
require "rails"
require "rails/paths"

class R1 < Rails::Railtie
  config.ad = ActiveSupport::OrderedOptions.new
  config.ad.a = 1
  config.ad.h = {}
  config.ad.h.merge!("x" => 1)
  p config.ad
end

class R2 < Rails::Railtie
  config.ad.h.merge!("y" => 2)
  p config.ad.h
end

p R1.instance == R1.instance, R1.instance == R2.instance, [R1.instance, R2.instance, R1.instance].uniq.size

r = Rails::Paths::Root.new("/tmp/x")
r.add "app", eager_load: true
r.add "app/models", eager_load: true
r.add "lib", load_path: true
p r["app"].expanded, r["lib"].first
r.path = "/srv/y"
p r["app/models"].expanded, r.eager_load, r.load_paths
