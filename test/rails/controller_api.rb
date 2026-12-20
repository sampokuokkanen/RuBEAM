# A routed request reaching an ActionController::API action, as CRuby answers it.
require "action_controller"

module Rails
  class Railtie; end
end

class UsersController < ActionController::API
  USERS = { 1 => "ann", 2 => "bob" }

  before_action :find_user, only: [:show]
  after_action { response.headers["x-after"] = action_name }

  def index
    render json: USERS.map { |id, name| { id: id, name: name } }
  end

  def show
    render json: { id: params[:id].to_i, name: @user }
  end

  def create
    user = params.require(:user).permit(:name)
    render json: { name: user[:name], keys: user.keys }, status: :created
  end

  def destroy
    head :no_content
  end

  def old
    redirect_to "/users/1"
  end

  def plain
    render plain: "hi #{request.request_method} #{params[:q]}"
  end

  def form
    render plain: "#{request.request_parameters.inspect} #{request.request_parameters.class} #{params.to_unsafe_h.except(:controller, :action).inspect}"
  end

  private
    def find_user
      @user = USERS[params[:id].to_i]
      head :not_found unless @user
    end
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  resources :users, only: [:index, :show, :create, :destroy]
  get "/old", to: "users#old"
  get "/plain", to: "users#plain"
  match "/form", to: "users#form", via: [:get, :post, :head]
end

def hit(verb, path, **opts)
  status, headers, body = ROUTES.call(Rack::MockRequest.env_for(path, method: verb, **opts))
  out = +""
  body.each { |s| out << s }
  body.close if body.respond_to?(:close)
  puts "#{verb} #{path} -> #{status} #{headers.to_h.sort.reject { |k, _| k == "etag" }.inspect} #{out}"
end

hit "GET", "/users"
hit "GET", "/users/1"
hit "GET", "/users/9"
hit "POST", "/users", params: { user: { name: "cy", admin: "1" } }
hit "DELETE", "/users/1"
hit "GET", "/old"
hit "GET", "/plain?q=x"
# request parameters: none without a body; a body is parsed whatever the method
hit "GET", "/form?q=1"
hit "GET", "/form", input: "a=1", "CONTENT_TYPE" => "application/x-www-form-urlencoded"
hit "POST", "/form?q=2", input: "a=2&b[c]=3", "CONTENT_TYPE" => "application/x-www-form-urlencoded"
hit "POST", "/form"
hit "HEAD", "/form"
