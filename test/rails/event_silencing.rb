# An event nobody would take isn't built; one that a logger, a reporter
# subscriber or a notification subscriber would take is, at each log level.
require "active_record"
require "action_controller"
require "logger"
require "stringio"

module Rails
  class Railtie; end
end

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define { create_table(:posts) { |t| t.string :title } }
class Post < ActiveRecord::Base; end
Post.create!(title: "a")

class PagesController < ActionController::Base
  self.view_paths = [File.join(__dir__, "app/views")]
  def show = render(plain: Post.find(1).title)
  def boom = raise(ArgumentError, "no")
  def quiet
    logger&.level = Logger::ERROR
    render plain: "quiet"
  end
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ROUTES.draw { get "/show", to: "pages#show"; get "/boom", to: "pages#boom"; get "/quiet", to: "pages#quiet" }

def visit(path)
  env = { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => "q=1", "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
          "SERVER_PORT" => "80", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http", "rack.input" => StringIO.new("") }
  status, _, body = ROUTES.call(env)
  out = +""
  body.each { |x| out << x }
  [status, out]
rescue ArgumentError => e
  e.message
end

puts "no logger: #{visit("/show").inspect}"
# (after a render: CRuby loads ActionView's subscriber with the first)
p %w[start_processing.action_controller render_template.action_view sql.active_record].map { |n| ActiveSupport::Notifications.notifier.listening?(n) }

# what's logged at each level (times taken out)
class Lines
  @text = ""
  def self.add(s) = @text += s
  def self.take = @text.tap { @text = "" }
  def self.clean(s) = s.gsub(/\e\[[\d;]*m/, "").gsub(/[\d.]+ms/, "Tms").gsub(/^.*?(Started|Processing|Completed|Post Load|  )/, '\1').gsub(/at \d{4}.*$/, "at T")
end
class Device
  def write(s) = Lines.add(s)
  def close = nil
end
[Logger::DEBUG, Logger::INFO, Logger::WARN].each do |level|
  logger = Logger.new(Device.new)
  logger.level = level
  logger.formatter = ->(_, _, _, msg) { "#{msg}\n" }
  ActionController::Base.logger = logger
  ActiveRecord::Base.logger = logger
  puts "level #{level}: #{visit("/show").inspect} #{visit("/boom").inspect}"
    puts Lines.clean(Lines.take)
end
ActionController::Base.logger = nil
ActiveRecord::Base.logger = nil

# a reporter subscriber takes everything
class Reported
  @list = []
  def self.add(x) = @list += [x]
  def self.take = @list.tap { @list = [] }
  def emit(event) = Reported.add([event[:name], event[:payload].keys])
end
ActiveSupport.event_reporter.subscribe(Reported.new)
visit("/show")
Reported.take.each { |e| p e }

# and one with a filter, only its own
class Some
  def emit(event) = Reported.add([:some, event[:name]])
end
ActiveSupport.event_reporter.unsubscribe(Reported)
ActiveSupport.event_reporter.subscribe(Some.new) { |event| event[:name].end_with?("request_completed") }
visit("/show")
Reported.take.each { |e| p e }
ActiveSupport.event_reporter.unsubscribe(Some)

# a notification subscriber sees them whatever the reporter does
ActiveSupport::Notifications.subscribe("process_action.action_controller") { |event| Reported.add([event.name, event.payload[:status], event.payload[:action]]) }
visit("/show")
Reported.take.each { |e| p e }

# a subscriber that inherits Rails' own and has its own handler gets each event, whether or
# not anyone takes the one Rails' handler would make
class Declines
  def emit(event) = nil
end
ActiveSupport.event_reporter.subscribe(Declines.new) { |event| event[:name] == "none" }
class Queries < ActiveRecord::StructuredEventSubscriber
  def sql(event) = puts("query: #{event.payload[:name]}")
  attach_to :active_record
end
class Requests < ActionController::StructuredEventSubscriber
  def process_action(event) = puts("action: #{event.payload[:action]}")
  attach_to :action_controller
end
class Templates < ActionView::StructuredEventSubscriber
  def render_template(event) = puts("template: #{event.payload[:identifier].to_s[/inline/]}")
  attach_to :action_view
end
p visit("/show")
ActionView::Base.with_empty_template_cache.with_view_paths([]).render(inline: "x")
