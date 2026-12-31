# (Devise's failure app has both)
class Moved < ActionController::Metal
  include ActionController::UrlFor
  include ActionController::Redirecting
  include Rails.application.routes.url_helpers
  include Rails.application.routes.mounted_helpers

  def show = redirect_to(main_app.shop_path(3))
  def about = redirect_to(about_url)
end
