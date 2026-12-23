# ActionCable without a socket: broadcasting, and a connection whose channels
# subscribe, stream, perform actions and unsubscribe.
require "action_cable"
require "active_support/json"
require "logger"

ActionCable::Server::Base.config.logger = Logger.new(nil)
ActionCable::Server::Base.config.cable = { "adapter" => "inline" }

class ChatChannel < ActionCable::Channel::Base
  after_subscribe { @greeted = true }

  def subscribed
    params["room"] ? stream_from("room_#{params["room"]}") : reject
  end

  def unsubscribed = puts("bye #{current_user}")

  def speak(data)
    ChatChannel.broadcast_to(params["room"], { "ignored" => true })
    ActionCable.server.broadcast("room_#{params["room"]}", { "said" => data["text"], "by" => current_user, "greeted" => @greeted })
  end
end

class UserConnection < ActionCable::Connection::Base
  identified_by :current_user
  def connect = self.current_user = "ann"
end

# where a WebSocket would be
class Wire
  attr_reader :logger, :env
  def initialize = (@logger = Logger.new(nil); @env = {})
  def transmit(data) = puts("-> #{data.to_json}")
  def raw_transmit(data) = puts("=> #{data}")
  def close(...) = puts("closed")
  def perform_work(receiver, method, *args) = receiver.send(method, *args)
end

p ChatChannel.channel_name, ChatChannel.broadcasting_for("a"), ChatChannel.broadcasting_for(["a", :b])
p ChatChannel.action_methods.map(&:to_s).sort
p UserConnection.identifiers.to_a

conn = UserConnection.new(ActionCable.server, Wire.new)
conn.handle_open
p conn.current_user, conn.connection_identifier
room = { channel: "ChatChannel", room: 1 }.to_json
conn.handle_channel_command({ "command" => "subscribe", "identifier" => room })
p conn.subscriptions.identifiers
ActionCable.server.broadcast("room_1", { text: "hello", n: [1, nil] })
ActionCable.server.broadcast("room_2", { text: "nobody" })
conn.handle_channel_command({ "command" => "message", "identifier" => room, "data" => { action: "speak", text: "hi" }.to_json })
conn.handle_channel_command({ "command" => "subscribe", "identifier" => { channel: "ChatChannel" }.to_json })
p conn.subscriptions.identifiers.size
begin
  conn.handle_channel_command({ "command" => "message", "identifier" => { channel: "Nope" }.to_json, "data" => "{}" })
rescue => e
  puts e.class
end
conn.handle_channel_command({ "command" => "unsubscribe", "identifier" => room })
ActionCable.server.broadcast("room_1", { text: "gone" })
p conn.subscriptions.identifiers
conn.close(reason: "done", reconnect: false)
