class PagesController < ActionController::Base
  def index = render(plain: "index #{latest_path} #{Page.new("a").name}")
  def show = render(plain: "#{@greeting} #{params[:id]}")
  def edit = @page = Page.new(params[:id])
  def http_info = render(plain: "#{HTTPInfo.new} #{filtered("x")} #{Rails.application.config.x.filter}")
end
