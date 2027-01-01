# A class method that includes modules by name, as gems have them (acts_as_list, geocoded_by)
module Listing
  LIMIT = 3
  module ClassMethods
    def list_column = @column
  end
  module Placed
    def self.included(base) = base.extend(ClassMethods)
    def place = "#{self.class.list_column}/#{LIMIT}"
  end
  module Loud
    def self.included(base)
      base.class_eval do
        attr_accessor :volume
        noted << "loud"
      end
    end
    def shout = "#{volume}!"
  end
  module Macros
    def noted = (@noted ||= [])

    def acts_as_list(column: :position)
      include Placed
      @column = column
    end

    def options_first(column)
      @column = column
      include Placed
    end

    def loud
      include Loud unless include?(Loud)
    end

    def both
      extend Finders
      include Loud, Extra
    end

    def plain = noted << "plain"
  end
  module Finders
    def find_it = "found by #{name}"
  end
  module Extra
    def extra = :extra
  end
end

module Other
  def self.tagged = :other
  def loud = :not_this_one
end

class Record
  extend Listing::Macros
  def self.tagged(*names)
    include Tagged
    @names = names
  end
  def self.names = @names
  module Tagged
    def tags = self.class.names
  end
end

class Song < Record
  acts_as_list
  loud
  loud
  tagged :a, :b
  plain
end

class Album < Record
  options_first :order
  both
end

class Live < Album
  loud
  acts_as_list column: :night
end

class Bare < Record
end

s = Song.new
s.volume = 11
p s.place, s.shout, s.tags, Song.noted
a = Album.new
a.volume = 2
p a.place, a.shout, a.extra, Album.find_it, Album.noted
l = Live.new
p l.place, l.extra, Live.find_it, Live.include?(Listing::Loud)
p Song.include?(Listing::Placed), Bare.include?(Listing::Placed), Bare.new.respond_to?(:place), Bare.respond_to?(:list_column)
p Song.ancestors.take(4).map(&:to_s).sort
