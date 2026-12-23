# Methods share the names of their temporaries, those compiled one after another
# at run time too: that one's ivar writes can wait for the next (their values
# can't see the object) isn't taken for the other's, whose values can.
require "corundum/holder"

class Page
  include Corundum::Holder
  attr_reader :a, :b
  def one = 1
  def seen = [@a, @b]

  def waits
    @a = one
    @b = one
    [@a, @b]
  end

  def sees
    @a = seen
    @b = seen
    [@a, @b]
  end
end

%w[x y].each do |n|
  Page.class_eval <<~RUBY
    def waits_#{n}
      @a = one
      @b = one
      [@a, @b]
    end
  RUBY
  Page.class_eval <<~RUBY
    def sees_#{n}
      @a = seen
      @b = seen
      [@a, @b]
    end
  RUBY
end

pg = Page.new
%w[waits sees waits_x sees_x waits_y sees_y].each { |m| p pg.send(m) }
p pg.a, pg.b
