require "corundum/holder"
class Resp
  include Corundum::Holder
  attr_accessor :headers
  def initialize = @headers = {}
end
class Ctl
  def initialize(r) = @r = r
  def headers(...) = @r.headers(...)
  def __back_headers=(v)
    @r.headers = v
  end
  def go(x)
    headers["a"] = x if x
  end
end
r = Resp.new
Ctl.new(r).go(1)
p r.headers
