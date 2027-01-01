# A class method that defines a method for each name it's given, called in the class's body and in its subclasses'
class Protocol
  def self.abstract(*names)
    names.each do |name|
      define_method(name) do |*_args, **_opts|
        raise NotImplementedError, "#{self.class} must implement ##{name}"
      end
    end
  end

  abstract :render, :url
  abstract :parse

  def call = render + url
end

class Chat < Protocol
  def render = "chat"
  def url = "/chat"
end

module Azure
  class Chat < ::Chat
    abstract :url
    undef_method :parse
  end

  class Named < ::Chat
    # (its own, which does something else)
    def self.abstract(*names) = @names = names
    def self.names = @names
    abstract :url
  end
end

def try
  yield
rescue NotImplementedError, NoMethodError => e
  puts e.message.sub(/ for .*/, "")
end
p Chat.new.call, Azure::Named.names, Azure::Named.new.call
try { Chat.new.parse(1, a: 2) }
try { Protocol.new.call }
try { Azure::Chat.new.call }
try { Azure::Chat.new.parse }
