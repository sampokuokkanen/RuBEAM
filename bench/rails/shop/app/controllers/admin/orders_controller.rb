module Admin
  class OrdersController < ApplicationController
    before_action :sign_in
    def index = head(:ok)
    private
      def sign_in = (redirect_to(root_path) unless request.headers["X-Admin"] == "yes")
  end
end
