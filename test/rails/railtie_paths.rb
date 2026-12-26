# An application's paths are one object, however they're reached
# (shims/patches/rails/paths.after.rb), and a module that a hook in
# `config.after_initialize` includes is in the class (Propshaft's railtie)
require "rails"
require "rails/paths"
class Site
  attr_reader :paths
  def initialize = @paths = Rails::Paths::Root.new("/srv/site")
end
s = Site.new
s.paths.add "app", eager_load: true, glob: "*"
s.paths.add "app/models", eager_load: true
s.paths.add "public"
add = ->(site) { site.paths.add "config/cable", with: "config/cable.yml" }
add.call(s)
p s.paths.keys, s.paths["config/cable"].first
s.paths["public"].concat(["static"])
s.paths["public"] << "more"
p s.paths["public"].to_a, s.paths["public"].expanded
s.paths["public"] = "www"
p s.paths["public"].to_a
s.paths["app/models"].skip_eager_load!
p s.paths["app/models"].eager_load?, s.paths["app"].children.map(&:to_a), s.paths.all_paths.size
p s.paths["app"].glob
s.paths.path = "/srv/other"
p s.paths["app/models"].expanded

module Badge
  def badge = "badge of #{self.class}"
end

module Titled
  extend ActiveSupport::Concern
  included { class_attribute :title, default: "Untitled" }
end

module Stamped
  def stamp = "stamped"
end

class Page
  ActiveSupport.run_load_hooks(:page, self)
end

class Leaflet
  ActiveSupport.run_load_hooks(:page, self)
end

class PageRailtie < Rails::Railtie
  initializer("page.cable") { |app| app.paths.add "config/cable", with: "config/cable.yml" }

  config.after_initialize do |app|
    puts app.config.paths["config/cable"].first
    ActiveSupport.on_load(:page) do
      include Badge
    end
  end

  initializer :page_stamp do |app|
    ActiveSupport.on_load :page do
      Page.send :include, Stamped
    end
  end

  initializer "page.title" do
    ActiveSupport.on_load(:page) do
      if defined?(Rails::Paths)
        include Titled
      end
      include Missing::Titled if defined?(Missing)
    end
  end
end

class PathsApp < Rails::Application
  config.root = "/srv/app"
  config.eager_load = false
  config.enable_reloading = false
  config.logger = Logger.new(nil)
end
PathsApp.initialize!
puts Page.new.badge
p Page.title, Page.new.title, Page.new.stamp, Leaflet.new.respond_to?(:stamp), Leaflet.title
