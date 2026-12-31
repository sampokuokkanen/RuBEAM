class ShopsController < ApplicationController
  def index = @shops = Shop.order(:id).to_a
  def show
    @shop = Shop.find(params[:id].to_i)
    @products = @shop.products.listed.order(:id).limit(20).to_a
  end
end
