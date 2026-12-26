class Conn
  def initialize(host, port = 1, *rest, open_timeout: nil, **opts, &blk) = nil
  def call(a) = a
end
class SubConn < Conn; end

m = Conn.instance_method(:initialize)
p m.parameters, m.arity, m.name
c = SubConn.instance_method(:call)
p c.parameters, c.arity, c.name, c.owner, c.bind(Conn.new(1)).call(3)
