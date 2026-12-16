p [1, "a", :b, "c"].grep(String)
p %w(apple bob avocado).grep(/\Aa/)
p %i(V1_0 V2_1 X).grep(/\AV\d+_\d+\z/)
p %w(apple bob avocado).grep_v(/\Aa/)
p (1..10).grep(3..5) { |x| x * 2 }
p %w(a1 b2).grep(/(\d)/) { $1 }
n = 0
[1, 2, "x"].grep(Integer) { |x| n += x }
p n
p({ a: 1 }.grep(Array))
module V; V1_0 = 1; V2_1 = 2; Other = 3
  def self.vs = @vs ||= constants.grep(/\AV\d+_\d+\z/).map { |n| const_get(n) }
end
p V.vs
p(/a/ === :abc, /a/ === nil, /a/ === 1, /a/ === "xa", /z/ === :abc)
p(/a/.match?(:abc), /a/ =~ :bar, :bar =~ /r/, /(b)/.match(:abc)[1])
p(case :foo_bar when /\Afoo_(.*)/ then $1 else 0 end)
