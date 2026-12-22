# `inherited` runs when a class is made, not when it's opened again
class Root
  class << self
    attr_accessor :settings
    def inherited(k)
      puts "inherited #{k.name}"
      k.settings = { from: k.name }
      super
    end
  end
end
class Mid < Root
  puts "body"
  self.settings = settings.merge(a: 1)
end
class Mid
  self.settings = settings.merge(b: 2)
end
class Mid < Root
  puts "again"
end
class Leaf < Mid; end
class Leaf
  self.settings = settings.merge(c: 3)
end
module Space
  class Leaf < Mid; end
end
p Mid.settings, Leaf.settings, Space::Leaf.settings
p Root.subclasses, Mid.subclasses.size
