# Exception#full_message and #detailed_message. (Without a backtrace CRuby names the
# line that asks, and Corundum the script: `at` leaves that out.)
def at(s) = s.sub(/\A[^:]*(:\d+:in '[^']*')?: /, "")
p ArgumentError.new("").detailed_message, ArgumentError.new("").detailed_message(highlight: true), RuntimeError.new("").detailed_message(highlight: true)
p ArgumentError.new(nil).detailed_message, ArgumentError.new.detailed_message, RuntimeError.new("a\n\nb\n").detailed_message(highlight: true), RuntimeError.new("a\n\nb\n").detailed_message
p RuntimeError.new("\nb").detailed_message(highlight: true)
class E < StandardError; def message = "mine"; end
p E.new("x").detailed_message, at(E.new("x").full_message(highlight: false))
class D < StandardError; def detailed_message(highlight:, extra: 0, **) = "d #{highlight} #{extra}"; end
p at(D.new("x").full_message(highlight: false, extra: 5))
c = RuntimeError.new("x"); c.set_backtrace([]); p at(c.full_message(highlight: false))
c.set_backtrace("one.rb:1"); p c.full_message(highlight: false)
c.set_backtrace((1..60).map { |i| "l#{i}" }); p c.full_message(highlight: false).lines.size
begin; E.new("x").detailed_message(highlight: 3); rescue => x; p x.message; end
class Mine < StandardError
  def detailed_message(highlight: false, **) = "#{super} [more]"
end
def boom(m) = raise(m)
def get
  yield
rescue Exception => e
  e
end
a = get { raise "plain" }
p at(a.full_message(highlight: false, order: :top).lines.first)
p a.full_message(highlight: true).include?("\e[1m")
p a.full_message(highlight: false).end_with?("\n")
p at(RuntimeError.new("never raised").full_message(highlight: false))
p at(RuntimeError.new("").full_message(highlight: false))
p at(RuntimeError.new("two\nlines").full_message(highlight: false))
p at(RuntimeError.new("two\nlines").full_message(highlight: true))
p at(RuntimeError.new("one").full_message(highlight: true))
p at(Mine.new("x").full_message(highlight: false))
p a.detailed_message, a.detailed_message(highlight: true), RuntimeError.new("").detailed_message
b = RuntimeError.new("set"); b.set_backtrace(["a.rb:1:in 'x'", "b.rb:2:in 'y'", "c.rb:3"])
p b.full_message(highlight: false), b.full_message(highlight: false, order: :bottom), b.full_message(highlight: true, order: :bottom)
p b.full_message(highlight: true)
i = RuntimeError.new("inner"); i.set_backtrace(["i.rb:1:in 'i'"])
c = get { begin; raise i; rescue; raise ArgumentError, "outer"; end }
c.set_backtrace(["o.rb:1:in 'o'", "o.rb:2"])
p c.full_message(highlight: false), c.cause&.message
p c.full_message(highlight: false, order: :bottom)
[{ order: :side }, { highlight: 3 }].each { |o| begin; b.full_message(**o); rescue ArgumentError => x; p x.message; end }
p Exception.to_tty?
