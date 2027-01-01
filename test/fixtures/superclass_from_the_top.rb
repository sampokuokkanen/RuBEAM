# `class X < ::Chat` in a module that has its own Chat: the one at the top
class Chat
  LIMIT = 1
  def self.kind = "top"
  def url = "top"
end

module Azure
  class Chat < ::Chat
    LIMIT = 2
    def self.kind = "azure"
    def url = "azure, " + super
  end

  class Named < ::Chat
    def limit = LIMIT
    def url = "named, " + super
  end

  class Own < Chat
    def limit = LIMIT
  end
end

[Azure::Chat, Azure::Named, Azure::Own].each { |c| p [c.superclass, c.kind, c.new.url] }
p Azure::Named.new.limit, Azure::Own.new.limit, Azure::Named.ancestors.first(2)
