module M
  class << self
    attr_accessor :a
  end
  @a = 1
  begin
    @a = Integer("x")
  rescue ArgumentError
    @a = 2
  end
end
p M.a
