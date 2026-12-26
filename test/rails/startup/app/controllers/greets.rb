module Greets
  private
    def greet
      @greeting = Rails.configuration.x.greeting
    end
end
