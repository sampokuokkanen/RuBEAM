module Words
  @all = ["words"]
  class << self
    attr_reader :all
    def add(word) = @all += [word]
  end
end
