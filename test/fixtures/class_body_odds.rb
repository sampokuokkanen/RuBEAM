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
