# A method that never asks for its last match has its matches run without match
# data (Compiler.quiet_match). What the caller sees of its own is unchanged.
class Quiet
  LINE = /(\d+)/

  def test(s) = (s =~ /b(c)/) ? :yes : :no
  def where(s) = s =~ /b(c)/
  def flipped(s) = /b(c)/ =~ s
  def isnt(s) = s !~ /b(c)/
  def data(s) = s.match(/b(c)/)
  def data2(s) = /b(c)/.match(s)
  def eqq(s) = /b(c)/ === s
  def unless_(s)
    unless s =~ /b(c)/
      return :no
    end
    :yes
  end

  def kind(s)
    case s
    when /\Aab(.)/, /zz/ then :ab
    when Integer then :int
    when LINE then :line
    when /x(y)/ then :xy
    else :none
    end
  end

  def changing(list)
    case (w = list.shift)
    when /b(c)/ then [w, list]
    else [:none, list]
    end
  end

  def block(xs) = xs.select { |x| x =~ /b(c)/ }
  def nested(s) = (/b/ === (s =~ /q(q)/ ? "b" : "c"))
  def constant(s) = s =~ LINE
  def index(s) = s[/b(c)/, 1]
  def subbed(s) = s.sub(/b(c)/, '<\1>')
  def split(s) = s.split(/b(c)/)
  def by_const(s) = s[LINE] && (s =~ /(\d)/)
  def grepped(xs) = [xs.grep(LINE), xs.first =~ /b(c)/]
end

class Reads
  def one(s) = s =~ /b(c)/ ? $1 : nil
  def in_block(s)
    s =~ /b(c)/
    [1].map { $1 }
  end
  def refs(s) = (s =~ /b(c)/) && [$~[0], $&, $`, $']
  def last(s) = (s =~ /b(c)/) && Regexp.last_match(1)
  def failed(s)
    s =~ /b(c)/
    s =~ /nothing/
    $~
  end
  def in_case(s)
    case s
    when /b(c)/ then $1
    end
  end
end

class Named
  def =~(other) = [:mine, other.source]
  def match(re) = [:my_match, re.source]
end

q = Quiet.new
inputs = ["abcd", "éabc", "x", "", nil, :abc, 12, "7", "xy", Named.new]
%i[test where flipped isnt data data2 eqq unless_ kind constant].each do |m|
  inputs.each do |i|
    "outer" =~ /o(u)t/
    r = begin
      q.send(m, i)
    rescue NoMethodError, TypeError => e
      e.class
    end
    # (the caller's own match, still)
    p [m, i.class, r.is_a?(MatchData) ? [r[0], r[1], r.pre_match] : r, $1, $~[0]]
  end
end

"outer" =~ /o(u)t/
p q.changing(["abc", 1]), $1
p q.block(["abc", "x"]), $1
p q.nested("abc"), $1
p q.index("abc"), $1, q.subbed("abc"), $1, q.split("1bc2"), $1
p q.by_const("a12"), $1, q.grepped(["12", "abc"]), $1
r = Reads.new
p r.one("abc"), r.in_block("abc"), r.refs("abcd"), r.last("abc"), r.failed("abc"), r.in_case("abc"), $1
