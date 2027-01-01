# The application's URL helpers in classes of one's own: include Rails.application.routes.url_helpers
require_relative "helpers_app/config/application"
Rails.application.initialize!
require "rack/mock"
map = Sitemap.new(5)
p map.paths, map.full, map.shop
begin
  map.shop_url(1)
rescue ArgumentError => e
  p e.message[0, 40]
end
p Feed.new.links, Card.new.link, Card.default_url_options, Sitemap.default_url_options
p map.respond_to?(:shop_path), map.respond_to?(:nothing_path), Sitemap._routes.equal?(Rails.application.routes)
begin
  map.nothing_path
rescue NoMethodError => e
  p e.name
end
begin
  map.shop_path(nil)
rescue ActionController::UrlGenerationError => e
  p e.message[0, 30]
end
p Rack::MockRequest.new(Rails.application).get("/about").body
p Rails.application.routes.url_helpers.about_path
[:show, :about].each do |action|
  status, headers, = Moved.action(action).call(Rack::MockRequest.env_for("http://shop.test/x"))
  p status, headers["location"]
end

# (as ViewComponent's base class has it)
class Listed
  include Rails.application.routes.url_helpers if defined?(Rails.application.routes)
end
class ListedToo < Listed; end
p Listed.new.about_path, ListedToo.new.shop_path(3, locale: "ja")
