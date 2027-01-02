# a `tap` that the program gives Array
class Array
  def tap = (yield 7, 8; :custom)
end
p [1, 2].tap { |a, b| p [a, b] }
