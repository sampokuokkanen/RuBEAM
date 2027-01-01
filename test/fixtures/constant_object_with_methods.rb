# A constant's object with methods of its own, given in a `tap` block or after it, one of them frozen
class References
  DEFAULT = Object.new.tap { |default| def default.inspect = "the default store" }.freeze
  LOUD = Object.new.tap do |it_is|
    def it_is.to_s
      "loud"
    end

    def it_is.call(n, by: 2) = n * by
  end
  AFTER = Object.new
  def AFTER.name = "after"

  def self.pick(store = DEFAULT) = store.equal?(DEFAULT) ? "default" : store
end

p References::DEFAULT
puts References::LOUD, References::LOUD.call(3), References::LOUD.call(3, by: 5), References::AFTER.name
p References.pick, References.pick(:memory), References::DEFAULT.equal?(References::LOUD), References::DEFAULT.is_a?(Object)
