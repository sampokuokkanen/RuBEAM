# Sessions in cookies, through the middlewares an application has: what a
# request writes is there in the next one, and what a client changed isn't read.
require "action_controller"
require "action_dispatch/middleware/flash"
require "action_dispatch/middleware/cookies"
require "action_dispatch/middleware/session/cookie_store"
require "active_support/key_generator"
require "active_support/messages/rotation_configuration"

module Rails
  class Railtie; end
end

class ApplicationController < ActionController::Base
  protect_from_forgery with: :exception
end

class SessionsController < ApplicationController
  def show = render(plain: "user=#{session[:user].inspect} visits=#{session[:visits].inspect} notice=#{notice.inspect}")

  def login
    session[:user] = { "id" => params[:id].to_i, "roles" => ["admin", "käyttäjä"] }
    session[:visits] = 1
    redirect_to "/", notice: "welcome"
  end

  def visit
    session[:visits] += 1
    head :no_content
  end

  def forget
    session.delete(:visits)
    head :no_content
  end

  def logout
    reset_session
    redirect_to "/", notice: "bye"
  end

  def skip
    request.session_options[:skip] = true
    session[:visits] = 99
    head :no_content
  end

  def untouched = head(:no_content)

  def token = render(plain: form_authenticity_token)
  def create = render(plain: "created")

  # tokens are random bytes: many of them, as made and with a character changed
  def tokens
    made = Array.new(100) { form_authenticity_token }
    changed = made.map { |t| (t[0] == "A" ? "B" : "A") + t[1..] }
    render plain: [made, changed].map { |ts| ts.count { |t| valid_authenticity_token?(session, t) } }.inspect + " #{made.uniq.size}"
  end
end

class CookiesController < ApplicationController
  def set
    cookies[:plain] = "a b"
    cookies[:path] = { value: "x", path: "/admin", httponly: true, same_site: :strict }
    cookies[:secure] = { value: "x", secure: true }
    cookies.signed[:signed] = [1, "two"]
    cookies.encrypted[:secret] = { value: { "n" => 3 } }
    cookies.permanent[:long] = "y"
    head :no_content
  end

  def get = render(plain: [cookies[:plain], cookies.signed[:signed], cookies.encrypted[:secret], cookies[:long]].inspect)

  def remove
    cookies.delete(:plain)
    head :no_content
  end
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw do
  root "sessions#show"
  %w(login visit forget logout skip untouched token tokens).each { |a| get "/#{a}" => "sessions##{a}" }
  post "/create" => "sessions#create"
  %w(set get remove).each { |a| get "/cookies/#{a}" => "cookies##{a}" }
end

APP = ActionDispatch::Cookies.new(ActionDispatch::Session::CookieStore.new(ActionDispatch::Flash.new(ROUTES), key: "_app"))
KEYS = ActiveSupport::CachingKeyGenerator.new(ActiveSupport::KeyGenerator.new("a" * 64, iterations: 10))
CONFIG = {
  "action_dispatch.key_generator" => KEYS, "action_dispatch.secret_key_base" => "a" * 64,
  "action_dispatch.signed_cookie_salt" => "signed cookie",
  "action_dispatch.authenticated_encrypted_cookie_salt" => "authenticated encrypted cookie",
  "action_dispatch.use_authenticated_cookie_encryption" => true, "action_dispatch.use_cookies_with_metadata" => true,
  "action_dispatch.encrypted_cookie_cipher" => "aes-256-gcm", "action_dispatch.cookies_serializer" => :json,
  "action_dispatch.cookies_rotations" => ActiveSupport::Messages::RotationConfiguration.new,
  "action_dispatch.cookies_same_site_protection" => ->(_) { :lax }
}

# the cookies the browser has after the response; values that differ from run
# to run (encrypted ones have a random iv) are shown as their length
def hit(path, jar = {}, method: "GET", input: "", show: true)
  env = Rack::MockRequest.env_for(path, CONFIG.merge(method: method, input: input))
  env["HTTP_COOKIE"] = jar.map { |k, v| "#{k}=#{v}" }.join("; ") unless jar.empty?
  env["CONTENT_TYPE"] = "application/x-www-form-urlencoded" if method == "POST"
  status, headers, body = APP.call(env)
  out = +""
  body.each { |s| out << s }
  body.close if body.respond_to?(:close)
  puts "#{method} #{path} -> #{status} #{headers["location"]} #{out if show}"
  jar = jar.dup
  Array(headers["set-cookie"]).each do |line|
    first, *attributes = line.split("; ")
    name, value = first.split("=", 2)
    attributes = attributes.map { |a| a.start_with?("expires=") && !a.include?("1970") ? "expires=(later)" : a }
    puts "  #{name}=#{value.size > 60 ? "(long)" : value} #{attributes.join("; ")}"
    value.empty? ? jar.delete(name) : jar[name] = value
  end
  [jar, out]
rescue => e
  puts "#{method} #{path}: #{e.class}"
  [jar, nil]
end

puts "-- a session"
jar, = hit("/")
jar, = hit("/untouched", jar)
jar, = hit("/login?id=7", jar)
jar, = hit("/", jar)
jar, = hit("/", jar)
jar, = hit("/visit", jar)
jar, = hit("/visit", jar)
jar, = hit("/skip", jar)
jar, = hit("/", jar)
jar, = hit("/forget", jar)
jar, = hit("/", jar)
logged_in = jar
jar, = hit("/logout", jar)
jar, = hit("/", jar)
hit("/", jar)

puts "-- changed by the client"
session = logged_in["_app"]
flipped = session[0] == "A" ? "B" : "A"
hit("/", { "_app" => flipped + session[1..] })
hit("/", { "_app" => session[0..-6] })
hit("/", { "_app" => "nonsense" })
hit("/", { "_app" => "" })
hit("/", { "_other" => session })
hit("/", { "_app" => session })

puts "-- cookies"
jar, = hit("/cookies/set")
hit("/cookies/get", jar)
hit("/cookies/get", jar.merge("signed" => jar["signed"].sub(/\A./) { |c| c == "A" ? "B" : "A" }))
# one cookie's value isn't valid as another's
hit("/cookies/get", jar.merge("secret" => session))
jar, = hit("/cookies/remove", jar)
hit("/cookies/get", jar)

puts "-- CSRF"
jar, token = hit("/token", show: false)
form = "authenticity_token=#{Rack::Utils.escape(token)}"
hit("/create", jar, method: "POST", input: form)
hit("/create", jar, method: "POST", input: "authenticity_token=no")
hit("/create", jar, method: "POST")
hit("/create", {}, method: "POST", input: form)

hit("/tokens", jar)

puts "-- a session CRuby wrote"
CRUBY_SESSION = "xnc%2BGuYb0eltvQTfETdSpUZxY8O2PvQis6XR9txxCN7c9Z%2FRV4%2F6vl%2BPss3WLLcIS1tFOHj88oFM09u8IOu43fyqmdfkE%2FLKe17cSfFTut1%2FN9qZfb6HW6KMGckoG1FRpnSo5ha9vG%2BhwEt7%2B3YfA42odCUUPFmu2jMRWdV9RbaQBMFfSD71427Gatj9P%2F8XX4arXjVttavQZ8Gllz0yqxIfr9%2F7RzqeEtosNPWy5D4oWXvcmMEyngRiVAU%3D--InbgPKLPqmElECl7--R9zgtLJ7I3o0037VwCTIlA%3D%3D"
hit("/", { "_app" => CRUBY_SESSION })
puts "WROTE #{logged_in["_app"]}" if ENV["SHOW_SESSION"]
hit("/", { "_app" => ENV["READ_SESSION"] }) if ENV["READ_SESSION"]
