# Checks that guard a request: OmniAuth's CSRF check by Rails' token, and Rack::Protection's
# needs the gem omniauth 2.4.2
# needs the gem hashie 5.2.0
# needs the gem rack-protection 4.2.2
# needs the gem omniauth-rails_csrf_protection 2.0.1
require "action_controller"
require "omniauth"
require "omniauth/rails_csrf_protection/token_verifier"
require "rack/protection"
require "rack/mock"

ActionController::Base.allow_forgery_protection = true
ActionController::Base.forgery_protection_verification_strategy = :header_only
TOKEN = Base64.urlsafe_encode64("0123456789abcdef" * 2, padding: false)
OTHER = Base64.urlsafe_encode64("x" * 32, padding: false)
verifier = OmniAuth::RailsCsrfProtection::TokenVerifier.new

def asked(path, session, **options)
  Rack::MockRequest.env_for(path, **options).merge("rack.session" => session)
end

# (where a browser says the request comes from)
[["POST", "same-origin"], ["POST", "cross-site"], ["POST", "none"], ["POST", nil], ["GET", "cross-site"]].each do |method, site|
  env = asked("https://example.org/auth/github", {}, method: method)
  env["HTTP_SEC_FETCH_SITE"] = site if site
  result = begin
    verifier.call(env)
    "passes"
  rescue ActionController::InvalidCrossOriginRequest
    "refused"
  end
  puts "#{method} #{site.inspect}: #{result}"
end

APP = ->(env) { [200, { "content-type" => "text/html" }, ["in #{env["PATH_INFO"]} #{env["rack.session"].keys.inspect}"]] }

def through(guard, path, session = {}, **options)
  status, headers, body = guard.call(asked(path, session, **options))
  text = +""
  body.each { |part| text << part }
  [status, headers.except("content-length", "content-type"), text]
end

class Dropping < Rack::Protection::Base
  default_reaction :drop_session
  default_options allowed: "/open"
  def accepts?(env) = env["PATH_INFO"] == options[:allowed]
end
class Denying < Dropping
  default_reaction :deny
  default_options message: "No."
end

quiet = { logging: false }
origin = Rack::Protection::HttpOrigin.new(APP, quiet)
token = Rack::Protection::AuthenticityToken.new(APP, quiet)
p through(Dropping.new(APP, quiet), "/open", { user: 1 }), through(Dropping.new(APP, quiet), "/shut", { user: 1 })
p through(Denying.new(APP, quiet), "/open", { user: 1 }), through(Denying.new(APP, quiet), "/shut", { user: 1 })
told = Rack::Protection::HttpOrigin.new(->(env) { [200, {}, ["reported: #{env["protection.failed"].inspect}"]] }, quiet.merge(reaction: :report))
p through(told, "/x", method: "POST", "HTTP_ORIGIN" => "http://evil.test")[2], through(told, "/x")[2]
p through(origin, "/x", method: "POST", "HTTP_ORIGIN" => "http://evil.test"), through(origin, "/x", method: "POST", "HTTP_ORIGIN" => "http://example.org")
p through(token, "/x", { csrf: TOKEN }, method: "POST"), through(token, "/x", { csrf: TOKEN }, method: "POST", params: { authenticity_token: TOKEN })
p through(token, "/x", { csrf: TOKEN }, method: "POST", params: { authenticity_token: OTHER })[0]
p through(Rack::Protection::PathTraversal.new(APP, quiet), "/a/%2e%2e/b")[2], through(Rack::Protection::FrameOptions.new(APP, quiet), "/")[1]

# reactions of one's own, and methods of theirs overridden
class Softly < Dropping
  def soft(env)
    drop_session(env)
    nil
  end
  default_reaction :soft
end
class Keeping < Dropping
  def drop_session(env) = nil
  default_reaction :drop_session
end
class Overriding < Denying
  def default_reaction(env) = drop_session(env)
end
class Explaining < Dropping
  def report(env)
    env["why"] = "x"
    super
  end
  default_reaction :report
end
[Softly, Keeping, Overriding].each { |guard| p through(guard.new(APP, quiet), "/shut", { user: 1 })[2] }
p through(Explaining.new(->(env) { [200, {}, [env["why"].inspect, env["protection.failed"].inspect]] }, quiet), "/shut")[2]
hijack = Rack::Protection::SessionHijacking.new(->(env) { [200, {}, [env["rack.session"].inspect]] }, quiet)
p through(hijack, "/x", { user: 1 }, "HTTP_USER_AGENT" => "A")[2]
p through(hijack, "/x", { user: 1, tracking: { "HTTP_USER_AGENT" => "a" } }, "HTTP_USER_AGENT" => "A")[2]
p through(hijack, "/x", { user: 1, tracking: { "HTTP_USER_AGENT" => "a" } }, "HTTP_USER_AGENT" => "B")[2]
