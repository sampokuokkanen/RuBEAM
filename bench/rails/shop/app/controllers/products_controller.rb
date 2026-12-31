class ProductsController < ApplicationController
  before_action :set_shop

  def index = @products = @shop.products.listed.order(:id).to_a

  def show
    @product = @shop.products.find(params[:id])
    @reviews = @product.reviews.order(:id).to_a
    @others = @shop.products.listed.where.not(id: @product.id).order(:id).limit(5).to_a
  end

  def data
    product = @shop.products.find(params[:id])
    render json: { id: product.id, name: product.name, url: shop_product_path(@shop, product), reviews: product.reviews.order(:id).map { |r| { stars: r.stars, body: r.body } } }
  end

  private
    def set_shop = @shop = Shop.find(params[:shop_id].to_i)
end
