# Time.now and .at make a subclass's object without its `new`
class Named < Time
  def self.new(*) = raise("not for this")
end
p Named.now.class, Named.at(0).class, Named.at(5).utc.year
