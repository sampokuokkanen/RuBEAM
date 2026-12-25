# Class bodies as sentry, redis-client and resolv write them.
class Dsn
  REQUIRED = %w[host path].freeze
  attr_reader :port, *REQUIRED
  def initialize = (@port, @host, @path = 80, "h", "/p")
end
d = Dsn.new
p d.port, d.host, d.path

class Client
  class CommandError < StandardError; end
  AuthError = Class.new(CommandError)
  CommandError::ERRORS = { "WRONGPASS" => AuthError }.freeze
  def self.find(code) = CommandError::ERRORS.fetch(code, CommandError)
end
p Client.find("WRONGPASS"), Client.find("X"), Client::CommandError::ERRORS.size

class Port
  case RUBY_PLATFORM
  when "never", *[/nowhere/, /noplace/] then
    def self.pick = :never
  else
    def self.pick = :other
  end
end
p Port.pick

%w[set nothing/like_it].each do |lib|
  begin
    require lib
  rescue LoadError
  end
end
%w[json].each { |lib| require lib }
p JSON.generate([1])

class Integer
  begin
    1.dup
  rescue TypeError
    def copyable? = false
  end
end
p 1.respond_to?(:copyable?)

# as net/http, jwt and resolv write them
module Net
  class HTTP
    def HTTP.version = "1.2"
    class << HTTP
      alias protocol version
      def proxy? = false
    end
  end
end
p Net::HTTP.protocol, Net::HTTP.proxy?

module Signing
  def valid?(alg) = alg == name_of
end
module None
  class << self
    include Signing
    def name_of = "none"
  end
end
p None.valid?("none"), None.valid?("x")

Table = Module.new do
  def self.size = 3
end
p Table.size

class Event
  ALL = %i[id type level]
  WRITABLE = ALL - %i[type level]
  attr_writer(*WRITABLE)
  attr_reader(*ALL)
end
e = Event.new
e.id = 4
p e.id, e.type, e.respond_to?(:type=)

require_relative "class_body_odds/guarded"
p defined?(Guarded::BEFORE), defined?(Guarded::AFTER)

# a block that writes an instance variable and breaks
module Drivers
  @known = { a: nil, b: :bb, c: :cc }
  @default = nil
  def self.driver(name) = @known[name] || raise(LoadError, "no #{name}")
  def self.default
    @known.each_key do |name|
      if @default = driver(name)
        break
      end
    rescue LoadError
    end
    @default
  end
end
p Drivers.default

# constants set inside begin and if
begin
  Drivers::READY = true
rescue LoadError
  Drivers::READY = false
end
if Drivers::READY
  Drivers::MODE = :fast
else
  Drivers::MODE = :slow
end
p Drivers::READY, Drivers::MODE
