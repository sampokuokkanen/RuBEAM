class Admin::Reports::DailyController < ActionController::Base
  def index = render(plain: "daily")
end
