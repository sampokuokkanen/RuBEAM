class Feed
  include Rails.application.routes.url_helpers

  def default_url_options = { host: "feeds.test", locale: "fi" }
  def links = [about_url, shop_path(7), url_for(controller: "pages", action: "about", only_path: true)]
end
