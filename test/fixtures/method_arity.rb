class Page
  def render_in(view, locals: {}) = view
  def show(view) = view
  def key(view, a:) = view
  def opt(view, a = 1) = view
  def none = 1
end
%i[render_in show key opt none].each { |m| p Page.new.method(m).arity }
class Sub < Page
  def self.k(a, *b, c) = 1
  def self.kk(**o) = 1
  def f(...) = opt(...)
  def req(a:, b: 2) = 1
end
p Sub.method(:k).arity, Sub.method(:kk).arity, Sub.new.method(:show).arity, Sub.new.method(:f).arity, Sub.new.method(:req).arity
%i[f req].each { |m| p Sub.new.method(m).parameters }
%i[k kk].each { |m| p Sub.method(m).parameters }
p Page.new.method(:render_in).parameters, Page.new.method(:opt).parameters, 1.method(:+).arity == 0
