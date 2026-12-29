# wrap_parameters: a JSON body's keys under the controller's own name too
require "action_controller"
require "rack/mock"
require "logger"
class ItemsController < ActionController::Base
  wrap_parameters format: [:json]
  def create = render(json: [params.to_unsafe_h, request.request_parameters, request.filtered_parameters])
end
class NamedController < ActionController::Base
  wrap_parameters :thing, include: [:a], format: [:json, :url_encoded_form]
  def create = render(json: params.to_unsafe_h)
end
class OffController < ActionController::Base
  wrap_parameters false
  def create = render(json: params.to_unsafe_h)
end
class SubController < NamedController; end
[ItemsController, NamedController, OffController, SubController].each do |c|
  [['{"a":1,"password":"s","b":{"c":[2]}}', "application/json"], ["a=1&b=2", "application/x-www-form-urlencoded"], ['{"item":{"x":1},"thing":3}', "application/json"], ['[1,2]', "application/json"]].each do |body, type|
    env = Rack::MockRequest.env_for("/?q=1", method: "POST", input: body, "CONTENT_TYPE" => type)
    env["action_dispatch.parameter_filter"] = [:password]
    status, _, r = c.action(:create).call(env)
    text = +""
    r.each { |s| text << s }
    puts "#{c.name} #{status} #{text}"
  end
end
