class Sitemap
  include Rails.application.routes.url_helpers

  attr_reader :shop
  def initialize(shop) = @shop = shop
  def paths = [about_path, shop_path(shop), shop_books_path(shop, page: 2), edit_shop_book_path(1, 2)]
  def full = shop_url(shop, host: "shops.test", protocol: "https")
end
