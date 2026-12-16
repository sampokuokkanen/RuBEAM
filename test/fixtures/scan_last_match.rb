def a(sql)
  sql.scan(/\?|([^?]+)/) { p [$1, $~[0]] }
end
def b(sql)
  i = 0
  sql.scan(/\?|([^?]+)/) do
    if $1
      p $1
    else
      i += 1
    end
  end
  i
end
def c(sql)
  nb = lambda { |v| puts v }
  sql.scan(/\?|([^?]+)/) { nb.call(1); p $1 }
end
def d(sql, x)
  if x
    sql.scan(/\?|([^?]+)/) { p $1 }
  end
end
a("x ? y"); p b("x ? y"); c("x ?"); d("x ?", 1)
"a1b2".scan(/[a-z](\d)/) { |(d)| p [d, $1, $~.pre_match] }
p $1

class Named
  def m = __method__
  def k = [1].map { __method__ }
  alias z m
  def who(*args) = [__method__, __callee__]
  alias_method :other, :who
end
n = Named.new
p n.m, n.k, n.z, n.who, n.other
