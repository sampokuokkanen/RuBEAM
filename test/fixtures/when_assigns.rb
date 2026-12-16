def f(x)
  case
  when (t = x[0]) && t != :b && t != :c
    [:first, t]
  when (t == :b || t == :c) && (l = x[1])
    [:second, t, l]
  when l = x[2]
    [:third, t, l]
  else
    [:none, t, l]
  end
end
p f([:a]), f([:b, 1]), f([:b, nil, 3]), f([:b]), f([nil, 1, 2])
class K
  def g(x)
    r = case
    when (@l = x[0]) && @l > 5 then :big
    when @l then :small
    when @m = x[1] then :m
    end
    [r, @l, @m]
  end
  def h(x)
    if (t = x[0]) && t > 5
      :big
    elsif t
      [:small, t]
    elsif (@q = x[1])
      [:q, @q]
    end
  end
end
k = K.new
p k.g([9]), k.g([2]), k.g([nil, 4]), k.h([9]), k.h([2]), k.h([nil, 3])
def w(v)
  case v
  when (z = 1) then [z, :one]
  when z + 1 then [z, :two]
  end
end
p w(1), w(2)
