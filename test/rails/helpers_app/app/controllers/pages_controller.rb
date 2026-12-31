class PagesController < ActionController::Base
  def about = render(plain: "#{about_path} #{Sitemap.new(3).paths.first}")
end
