# An application in files, as `rails new` lays one out: its environment, its
# initializers and its routes run when Rails loads them, in Rails' order.
require_relative "startup/config/environment"
require "rack/mock"

config = Rails.application.config
puts Rails.env, Rails.application.class, Rails.application.initialized?
puts config.x.order
puts config.x.greeting, "hi".shouted
puts Rails.application.routes.routes.map { |r| "#{r.verb} #{r.path.spec} #{r.defaults[:action]}" }
puts defined?(value).inspect

request = Rack::MockRequest.new(Rails.application)
%w[/ /pages/3 /pages/4/edit /http_info /dev].each do |path|
  response = request.get(path, "HTTP_HOST" => "localhost")
  puts "#{path} #{response.status} #{response["x-stamp"]} #{response.body}"
end

puts Connection.new.open
begin
  Connection.new.close
rescue NoMethodError => e
  puts e.message[/private method 'close'/]
end

p config.tracing.level, config.tracing.rate, config.tracing.writers.to_h, config.x.named

p I18n.t(:wheels), I18n.t(:greet, name: "Ada")
