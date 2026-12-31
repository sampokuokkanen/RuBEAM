# Threads defining methods at the same time: none are lost
class One; end
class A; end
class B; end
class Other
  def m0_7 = :other
end

4.times.map do |i|
  Thread.new do
    100.times do |j|
      One.define_method(:"m#{i}_#{j}") { j }
      (i.even? ? A : B).define_method(:"n#{i}_#{j}") { j }
      One.send(:private, :"m#{i}_#{j}") if j % 10 == 9
    end
  end
end.each(&:join)

p One.instance_methods(false).size, One.private_instance_methods(false).size, One.new.m0_7
p A.instance_methods(false).size, B.instance_methods(false).size
p 4.times.sum { |i| 100.times.count { |j| (i.even? ? A : B).new.public_send("n#{i}_#{j}") == j } }
