# (with a locale in front of its pages, as `default_url_options` gives it)
class GuidesController < ApplicationController
  def default_url_options = { locale: params[:locale] }
  def index = @products = Product.listed.order(:id).limit(20).to_a
  def show = render(plain: "guide #{params[:id]}")
end
