# A Ractor of the program's own in some scopes, from another file too, and Ruby's in the others
require_relative "own_ractor/custom"
module Custom
  def self.far
    a = Ractor.make_shareable([1])
    a << 2
  end
  def self.frozen
    a = [1].freeze
    a << 2
  rescue => e
    e.class
  end
  class Inner
    def go
      h = Ractor.make_shareable({ a: 1 })
      h[:b] = 2
      h
    end
  end
end
module Other
  def self.go
    a = Ractor.make_shareable([])
    a << 1
  rescue => e
    e.class
  end
end
p Custom.far, Custom.frozen, Custom::Inner.new.go, Other.go
a = Ractor.make_shareable([])
begin
  a << 1
rescue => e
  p e.class, a
end
