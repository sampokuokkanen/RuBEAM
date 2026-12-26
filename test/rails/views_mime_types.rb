# A type registered after Action View has loaded (Turbo's turbo_stream) can be
# rendered (shims/patches/action_view/base.after.rb)
require "action_controller"
require "action_view"

ActionView::Base
before = ActionView::Base.default_formats.size
Mime::Type.register "text/vnd.turbo-stream.html", :turbo_stream
p ActionView::Base.default_formats.size - before, ActionView::Base.default_formats.last
Mime::Type.register "text/x-card", :card
p ActionView::Base.default_formats.last(2)
p ActionView::LookupContext.new([]).formats.last(2)
Mime::Type.unregister(:card)
p ActionView::Base.default_formats.last

class StreamsController < ActionController::Base
  def show
    respond_to do |format|
      format.html { render plain: "html" }
      format.turbo_stream { render plain: "stream" }
    end
  end
end

[nil, "text/vnd.turbo-stream.html", "text/html"].each do |accept|
  env = Rack::MockRequest.env_for("/", accept ? { "HTTP_ACCEPT" => accept } : {})
  status, headers, body = StreamsController.action(:show).call(env)
  puts "#{status} #{headers["content-type"]} #{body.each.to_a.join}"
end

class PostsController < ActionController::Base
  before_action { request.variant = :phone if params[:phone] }

  def index
    respond_to do |format|
      format.html do |html|
        html.phone { render plain: "phone" }
        html.none { render plain: "desktop" }
      end
      format.json { render json: { formats: request.formats.map(&:to_s) } }
      format.any(:xml, :rss) { render plain: "feed" }
    end
  end

  def show
    respond_to do |format|
      format.html.phone { render plain: "phone, inline" }
      format.html.any { render plain: "any, inline" }
      format.any { render plain: "anything" }
    end
  end
end

[["/"], ["/?phone=1"], ["/?format=json"], ["/?format=rss"], ["/?format=csv"], ["/", "application/json, text/html;q=0.5"], ["/", "text/csv"]].each do |path, accept|
  %i[index show].each do |action|
    status, headers, body = PostsController.action(action).call(Rack::MockRequest.env_for(path, accept ? { "HTTP_ACCEPT" => accept } : {}))
    puts "#{action} #{path} #{accept}: #{status} #{headers["content-type"]} #{body.each.to_a.join}"
  rescue ActionController::UnknownFormat => e
    puts "#{action} #{path} #{accept}: #{e.class}"
  end
end

ActionView::Base.default_formats = [:html]
Mime::Type.register "text/x-late", :late
p ActionView::Base.default_formats
