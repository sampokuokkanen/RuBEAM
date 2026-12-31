class ApplicationController < ActionController::Base
  before_action :set_locale, :count_visit
  helper_method :visits

  private
    def set_locale = @locale = params[:locale] || "en"
    def count_visit = session[:visits] = session[:visits].to_i + 1
    def visits = session[:visits]
end
