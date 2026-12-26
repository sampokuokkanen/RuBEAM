# a constant path whose first name is defined nearer, but later
module Net2
  class Bad < StandardError; end
end
module Sen
  class T
    ERRS = [Net2::Bad].freeze
    def self.errs = ERRS
  end
end
module Sen
  module Net2
    class Own; end
    def self.own = Own
  end
end
p Sen::T.errs, Sen::Net2.own
