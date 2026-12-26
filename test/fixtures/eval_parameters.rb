# a method defined from text knows its parameters
class V; end
V.class_eval("def a(local_assigns, output_buffer, size:, color: \"red\", &_); [size, color]; end")
V.class_eval("def b(x, y = 2, *r, k:, **o, &blk); x; end; def none; 1; end")
class V
  def d(e, f:) = e
end
class W < V; end
p V.instance_method(:a).parameters, V.instance_method(:b).parameters, V.instance_method(:none).parameters
p W.new.method(:b).arity, W.new.method(:none).arity, V.new.method(:a).arity
p W.instance_method(:d).parameters, V.new.a(1, 2, size: 3)
