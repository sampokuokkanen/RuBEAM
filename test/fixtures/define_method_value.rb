module Renderers
  def self.add(key, &block)
    define_method("render_#{key}", &block)
  end
end
class Page
  include Renderers
  attr_accessor :type
  def show(kind, x) = send("render_#{kind}", x)
  Renderers.add(:json) { |v| self.type = :json; "{#{v}}" }
  Renderers.add(:up) { |v| v.upcase }
end
pg = Page.new
p pg.show(:json, 1), pg.type, pg.show(:up, "a"), pg.render_up("b")
