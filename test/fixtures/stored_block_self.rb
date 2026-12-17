class B
  def self.keep(&b) = @b = b
  def self.kept = @b
  def self.render(x) = p([:class, x])
  def render(x) = p([:inst, x])
  def go = instance_exec(1, &self.class.kept)
  def self.via(o)
    r = kept
    h = -> e { o.instance_exec(e, &r) }
    h.call 2
  end
end
class K < B
  keep do |e|
    render e
  end
end
K.new.go
K.via(K.new)
