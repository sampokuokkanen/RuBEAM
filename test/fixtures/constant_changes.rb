# What a method adds to a constant is there for everybody
module Registry
  ALL = []
  NAMES = +"names:"
  BY_NAME = {}
  LISTS = {}
  FIXED = [1, 2].freeze

  def self.add(name, kind, list = nil)
    ALL.insert(-1, name)
    NAMES << " #{name}"
    BY_NAME[name] = kind
    if list
      LISTS[kind] ||= []
      LISTS[kind].concat(list)
      LISTS[kind].uniq!
    end
    nil
  end

  def self.all = ALL
end

class Other
  ALL = %w[mine]
  def all = ALL
end

Registry.add(:a, :x, [1, 2])
Registry.add(:b, :y)
Registry.add(:c, :x, [2, 3])
p Registry::ALL, Registry.all, Registry::NAMES, Registry::BY_NAME, Registry::LISTS, Registry::FIXED
p Thread.new { [Registry::ALL, Registry::NAMES] }.value
p Other.new.all, Other::ALL
Registry::ALL.push(:d)
Registry::ALL.delete(:a)
p Registry.all
module Registry
  ALL.each { |name| puts "#{name}!" }
end
