# an alias ahead of the class's own method of that name, which overrides an
# included module's: the alias keeps the module's (Request's
# `alias raw_request_method request_method`)
module Helpers
  def request_method = "GET"
end

class Req
  include Helpers

  def initialize
    @m = nil
  end

  alias raw_request_method request_method

  def request_method
    @m ||= super.downcase
  end
end

r = Req.new
p r.raw_request_method, r.request_method

# `class ::X::Req` inside module X reopens X::Req (a load hook hoisted into a
# class is written so)
module X
  module M
    def hi = 1
  end

  class Req
    def initialize(env) = (@env = env)
  end
end

module X
  class ::X::Req
    include M
  end
end

p X::Req.new({}).hi
