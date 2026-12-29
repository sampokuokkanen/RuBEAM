# The database's share of a request, as it's logged: what the queries of its action and of
# its views took, how many there were, and none of it left for the next request
# (shims/patches/active_record/runtime_registry). And the layers around an action: its
# logger, wrapped parameters, the execution context and the path in the log.
require "action_controller"
require "action_view"
require "active_record"
require "active_record/railties/controller_runtime"
require "logger"
require "stringio"
ActiveSupport.on_load(:action_controller) { include ActiveRecord::Railties::ControllerRuntime }
R = ActiveRecord::RuntimeRegistry
class TimesController < ActionController::Base
  self.logger = Logger.new(IO::NULL)
  helper_method :spend
  def spend(ms) = (R.record("In view", ms, cached: true); "")
  def none = head(:ok)
  def before = (R.record("Post Load", 1000.0); R.record("SCHEMA", 8.0); render(plain: "x"))
  def both = (R.record("Post Load", 1000.0); render(inline: "<% spend(500_000.0) %>a"))
  def twice = (R.record("A", 1000.0); render_to_string(inline: "<% spend(500_000.0) %>"); R.record("B", 100.0, async: true, lock_wait: 40.0); render(inline: "<% spend(50_000.0) %>a"))
  def after = (render(plain: "x"); R.record("Late", 200.0))
end
ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw { %w[none before both twice after].each { |a| get "/#{a}", to: "times##{a}" } }
ActiveSupport::Notifications.subscribe("process_action.action_controller") do |event|
  q = event.payload
  v = q[:view_runtime]
  # (the time taken less what the view "spent": far more than any machine takes)
  p [q[:action], q[:db_runtime], q[:queries_count], q[:cached_queries_count], v && (v < -400_000 ? :less : v < 0 ? :a_bit_less : :plain)]
end
def visit(path)
  ROUTES.call({ "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => "", "SCRIPT_NAME" => "", "HTTP_HOST" => "x.test",
    "SERVER_NAME" => "x.test", "SERVER_PORT" => "80", "rack.url_scheme" => "http", "rack.input" => StringIO.new("") })
end
%w[none before both twice after].each { |a| visit "/#{a}" }
TimesController.logger.level = Logger::ERROR
%w[before both after].each { |a| visit "/#{a}" }
R.record("Outside", 5.0)
p R.stats.sql_runtime, R.stats.queries_count
visit "/none"
p R.stats.sql_runtime, R.stats.queries_count

# the line in the log
p ActionController::Base.log_process_action(view_runtime: 1.25, db_runtime: 2.0, queries_count: 2, cached_queries_count: 1)

# a logger set later, on the class above, on the class itself, on one controller
class ParentController < ActionController::Base; end
class KidController < ParentController; end
def name_of(logger) = logger&.progname
one, two, three = %w[one two three].map { |n| Logger.new(IO::NULL, progname: n) }
k = KidController.new
p name_of(k.logger)
ParentController.logger = one
p name_of(k.logger), name_of(KidController.new.logger)
KidController.logger = two
p name_of(k.logger), name_of(ParentController.new.logger)
k.logger = three
p name_of(k.logger), name_of(KidController.new.logger)
KidController.logger = nil
p KidController.new.logger

class WrappedController < ActionController::Base
  wrap_parameters :post, format: [:json], include: [:title, :token]
  def show
    c = ActiveSupport::ExecutionContext.to_h[:controller]
    render plain: [params.to_unsafe_h.except("controller", "action"), request.request_parameters, request.filtered_parameters, params.class,
      request.filtered_path, c.class, c.action_name].inspect
  end
  skip_forgery_protection
end
SHOW = ActionDispatch::Routing::RouteSet.new
SHOW.draw { match "/show", to: "wrapped#show", via: [:get, :post] }
def show(more = {})
  body = more.delete(:body) || ""
  env = { "REQUEST_METHOD" => "GET", "PATH_INFO" => "/show", "QUERY_STRING" => "", "SCRIPT_NAME" => "", "HTTP_HOST" => "x.test", "SERVER_NAME" => "x.test",
    "SERVER_PORT" => "80", "rack.url_scheme" => "http", "rack.input" => StringIO.new(body), "action_dispatch.parameter_filter" => [:token] }.merge(more)
  env["CONTENT_LENGTH"] = body.bytesize.to_s unless body.empty?
  text = +""
  SHOW.call(env)[2].each { |x| text << x }
  puts text
rescue => e
  p e.class
end
class Changes
  @seen = 0
  class << self
    attr_reader :seen
    def add = @seen += 1
  end
end
ActiveSupport::ExecutionContext.after_change { Changes.add }
show
show "QUERY_STRING" => "token=1&a=2"
show "SCRIPT_NAME" => "/app"
show "CONTENT_TYPE" => "application/json"
json = { "REQUEST_METHOD" => "POST", "CONTENT_TYPE" => "application/json", body: '{"title":"t","other":1}' }
show json.dup
show json.merge(body: '{"title":"t","token":"secret","post":{"title":"given"}}')
show json.merge(body: '{"token":"secret","title":{"token":"inner"}}')
show json.merge(body: "[1,2]")
show json.merge(body: "{")
show json.merge("CONTENT_TYPE" => "text/plain")
show "REQUEST_METHOD" => "POST", "CONTENT_TYPE" => "application/x-www-form-urlencoded", body: "title=t"
p Changes.seen

# an action that raises: its event has what the controller added
class Grave < Exception; end
class FailsController < ActionController::Base
  self.logger = Logger.new(IO::NULL)
  rescue_from(KeyError) { |e| render plain: "rescued #{e.message}", status: 422 }
  before_action(only: :halted) { head :forbidden }
  def standard = (R.record("Load", 1000.0); raise ActionController::RoutingError, "none here")
  def other = (R.record("Load", 1000.0); raise Grave, "not yet")
  def rescued = (R.record("Load", 1000.0); raise KeyError, "no key")
  def thrown = render(plain: "fine")
  def halted = raise("not reached")
  private def append_info_to_payload(payload)
    super
    payload[:mine] = action_name.upcase
  end
end
class EveryEvent
  def start(name, id, payload) = puts("start #{payload[:action]} #{payload.key?(:status)}")
  def finish(name, id, payload) = puts("finish #{payload[:action]} #{payload.values_at(:status, :mine, :db_runtime, :exception).inspect} #{payload[:exception_object].class} #{payload[:response].class}")
end
FAILS = ActionDispatch::Routing::RouteSet.new
FAILS.draw { %w[standard other rescued thrown halted].each { |a| get "/#{a}", to: "fails##{a}" } }
def failing
  %w[standard other rescued thrown halted].each do |a|
    status, _, body = FAILS.call({ "REQUEST_METHOD" => "GET", "PATH_INFO" => "/#{a}", "QUERY_STRING" => "", "SCRIPT_NAME" => "", "HTTP_HOST" => "x.test",
      "SERVER_NAME" => "x.test", "SERVER_PORT" => "80", "rack.url_scheme" => "http", "rack.input" => StringIO.new("") })
    text = +""
    body.each { |x| text << x }
    p [a, status, text]
  rescue Exception => e
    p [a, e.class, e.message]
  end
end
failing
every = ActiveSupport::Notifications.subscribe("process_action.action_controller", EveryEvent.new)
timed = ActiveSupport::Notifications.subscribe("process_action.action_controller") { |name, start, finish, id, payload| p [name, start.class, finish >= start, id.class, payload[:mine]] }
failing
ActiveSupport::Notifications.unsubscribe(every)
ActiveSupport::Notifications.unsubscribe(timed)

# names of actions and controllers
k = FailsController.new
p %w[thrown a/thrown thrown/ missing append_info_to_payload].map { |n| k.available_action?(n) }, k.available_action?(:thrown)
class NamedController < ActionController::Base
  def self.name = "Shown"
  def go = head(:ok)
end
names = ActiveSupport::Notifications.subscribe("start_processing.action_controller") { |event| p event.payload.values_at(:controller, :action, :method, :format, :path) }
[NamedController, NamedController, FailsController].each do |c|
  c.action(c == FailsController ? :thrown : :go).call({ "REQUEST_METHOD" => "HEAD", "PATH_INFO" => "/n", "QUERY_STRING" => "", "SCRIPT_NAME" => "", "HTTP_HOST" => "x.test",
    "SERVER_NAME" => "x.test", "SERVER_PORT" => "80", "rack.url_scheme" => "http", "rack.input" => StringIO.new("") })
end
ActiveSupport::Notifications.unsubscribe(names)
