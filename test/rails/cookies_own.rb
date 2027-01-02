# An application's own: a salt for each tenant, cookies written by a `write` of its own, and an env that isn't a plain Hash
require "action_controller"
require "action_dispatch/middleware/cookies"
require "active_support/messages/rotation_configuration"

module Told
  def write(response)
    super
    response.set_header("x-cookies", "written")
    response.status = 201 if response.status == 200
  end
end
ActionDispatch::Cookies::CookieJar.prepend(Told)
class ActionDispatch::Request
  def authenticated_encrypted_cookie_salt = "salt of #{get_header("HTTP_HOST")}"
end

C = ActionDispatch::Cookies
KEYS = ActiveSupport::CachingKeyGenerator.new(ActiveSupport::KeyGenerator.new("s" * 64, iterations: 10, hash_digest_class: OpenSSL::Digest::SHA256))
BASE = {
  "REQUEST_METHOD" => "GET", "PATH_INFO" => "/", "rack.url_scheme" => "http", "HTTP_HOST" => "localhost", C::GENERATOR_KEY => KEYS, C::SECRET_KEY_BASE => "s" * 64,
  C::AUTHENTICATED_ENCRYPTED_COOKIE_SALT => "auth", C::USE_AUTHENTICATED_COOKIE_ENCRYPTION => true, C::COOKIES_SERIALIZER => :json,
  C::COOKIES_ROTATIONS => ActiveSupport::Messages::RotationConfiguration.new
}
def jar(host, cookie = "") = ActionDispatch::Request.new(BASE.merge("HTTP_HOST" => host, "HTTP_COOKIE" => cookie)).cookie_jar
def sealed(host) = jar(host).then { |j| j.encrypted[:x] = "secret of #{host}"; j[:x] }
def opened(host, cookie) = jar(host, "x=#{Rack::Utils.escape(cookie)}").encrypted[:x]

4.times do
  a, b = sealed("a.example"), sealed("b.example")
  p [opened("a.example", a), opened("b.example", a), opened("b.example", b), opened("a.example", b)]
end

class Env < Hash; end
def filled(hash) = BASE.each { |k, v| hash[k] = v }.then { hash }
[filled(Hash.new(nil)), filled(Hash.new { |_, _| nil }), filled(Env.new)].each do |env|
  cookies = ActionDispatch::Request.new(env).cookie_jar
  cookies.encrypted[:x] = "v"
  p cookies.encrypted[:x], cookies[:x].size
end

def answer(body, headers, status = 200)
  ActionDispatch::Cookies.new(->(env) { ActionDispatch::Request.new(env).cookie_jar[:a] = 1; [status, headers, body] }).call(BASE.dup)
end
p answer(["x"], Rack::Headers["X-One" => "1"]), answer(["x"], { "X-One" => "1" }), answer([], Rack::Headers["content-type" => "text/html"], 204)
given = Rack::Headers["x-one" => "1"]
r = Rack::Response.new(["x"], 200, given)
r["X-Two"] = "2"
p given, r.headers, r.headers.class, Rack::Response.new("text", "404", given.freeze).tap { |x| x["x-three"] = "3" }.to_a
