# A class and its instances, each with a reader of the same name that keeps its value
class Theme
  def styles
    @styles ||= self.class.styles.dup
  end
  def self.styles
    @styles ||= {}
  end
  class << self
    def style(tok, v)
      styles[tok] = v
    end
    def more(tok)
      styles[tok] ||= []
      styles[tok] << 1
    end
  end
  def own(tok, v)
    styles[tok] = v
  end
end
Theme.style(:a, 1)
Theme.more(:b)
t = Theme.new
t.own(:c, 2)
p Theme.styles, t.styles
class Rev
  def self.list = @list ||= []
  def list = @mine ||= [0]
  def add(x) = list << x
  def self.add(x)
    list << x
  end
end
Rev.add(1); Rev.add(2)
r = Rev.new; r.add(5)
p Rev.list, r.list
class Rev
  class << self
    def names = @names ||= {}
    def put(k, v) = names[k] = v
    def count(k) = names[k] += 1
    def two(k) = (names[k] ||= []) && (names[k] << 1)
    def both = list << 8 << 9
  end
  def names = @names ||= {own: 0}
  def put(k, v) = names[k] = v
  def count(k) = names[k] += 1
end
Rev.put(:x, 1); Rev.count(:x); Rev.two(:y); Rev.both
r.put(:x, 5); r.count(:x)
p Rev.names, r.names, Rev.list
