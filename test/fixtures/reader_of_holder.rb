require "corundum/holder"
class Req
  include Corundum::Holder
  attr_reader :env
  def initialize = @env = {}
end
class Ctl
  def request = @_request
  def request=(r)
    @_request = r
  end
  def tags = @_tags
  def initialize = @_tags = []
  def a = request.env["x"] = 1
  def b = request.env["y"] ||= 2
  def c = request.env["y"] += 2
  def tag(t)
    tags << t
    self
  end
end
r = Req.new
c = Ctl.new
c.request = r
c.a
p r.env
c.b
c.c
p r.env
c.tag(1)
p c.tags
