# A chat over Action Cable, for test/cable.sh and bench/cable
require "action_cable"
require "logger"

# (each by its full path: a config kept in a variable would be a copy)
ActionCable::Server::Base.config.logger = Logger.new(ENV["CABLE_LOG"] || nil)
ActionCable::Server::Base.config.logger.level = Logger::INFO
ActionCable::Server::Base.config.cable = { "adapter" => "async" }
ActionCable::Server::Base.config.allowed_request_origins = ["http://ok.test"]

class ChatChannel < ActionCable::Channel::Base
  after_unsubscribe { ActionCable.server.broadcast("left", { "by" => current_user, "room" => params["room"] }) }

  def subscribed
    params["room"] ? stream_from("room_#{params["room"]}") : reject
    stream_from("left") if params["watch"]
    if params["loud"]
      stream_from("room_#{params["room"]}", coder: ActiveSupport::JSON) { |m| transmit({ "loud" => m["said"].to_s.upcase }) }
    end
  end

  def speak(data)
    @said = @said.to_i + 1
    ActionCable.server.broadcast("room_#{params["room"]}", { "said" => data["text"], "by" => current_user, "nth" => @said })
  end

  def whisper(data) = transmit({ "only" => data["text"] })
  def fail(_data) = raise("no")
  def leave = stop_all_streams
  def bye = connection.close(reason: "bye", reconnect: false)
end

class TickChannel < ChatChannel
  periodically :tick, every: 0.3

  private
    def tick
      @ticks = @ticks.to_i + 1
      transmit({ "tick" => @ticks }) if @ticks <= 2
    end
end

class UserConnection < ActionCable::Connection::Base
  identified_by :current_user

  def connect
    self.current_user = request.params["user"] || reject_unauthorized_connection
    logger.add_tags "chat", current_user
  end

  def disconnect = ActionCable.server.broadcast("left", { "gone" => current_user })
end
ActionCable::Server::Base.config.connection_class = -> { UserConnection }

# /cable, and what a request does to those connected
CHAT = lambda do |env|
  case env["PATH_INFO"]
  when "/cable" then ActionCable.server.call(env)
  when "/say"
    room, text, times = env["QUERY_STRING"].split("&")
    (times || 1).to_i.times { |i| ActionCable.server.broadcast("room_#{room}", { "said" => text, "i" => i }) }
    [200, { "content-type" => "text/plain" }, ["said"]]
  when "/kick"
    ActionCable.server.remote_connections.where(current_user: env["QUERY_STRING"]).disconnect
    [200, { "content-type" => "text/plain" }, ["kicked"]]
  when "/restart"
    ActionCable.server.restart
    [200, { "content-type" => "text/plain" }, ["restarted"]]
  else [200, { "content-type" => "text/plain" }, ["up"]]
  end
end
