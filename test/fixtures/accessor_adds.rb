# Several adds in one expression, to what a method returns
module Settings
  class << self
    attr_accessor :paths, :title
    def list = @list ||= []
    def list=(list)
      @list = list
    end
  end
  self.paths = []
  self.title = +"a"
end

class Box
  attr_accessor :items, :text
  def initialize
    @items = []
    @text = +""
  end

  def fill
    items << 1 << 2
    self.items.push(3).push(4, 5) << 6
    text << "x" << "y"
    self
  end
end

Settings.paths << "a" << "b" << "c"
Settings.paths.push("d").push("e") << "f"
Settings.title << "b" << "c"
p Settings.paths, Settings.title
Settings.list << 1 << 2
p Settings.list
p (Settings.list << 3 << 4).size
p Settings.list
box = Box.new.fill
box.items << 7 << 8
box.items.push(9).push(10, 11)
p box.items, box.text
boxes = { a: [] }
boxes[:a] << 1 << 2
p boxes
p Settings.paths.map(&:upcase).push("x") << "y"
p Settings.paths.size
Thread.new { Settings.paths << "t" << "u" }.join
p Settings.paths.last(2)
boxes[:a].push(3) << 4
grid = [[[], []]]
grid[0][1] << 1 << 2 << 3
words = Hash.new { |h, k| h[k] = [] }
words["x"] << "a" << "b"
p boxes, grid, words["x"], (grid[0][0] << 1 << 2)
def fresh = [1]
p fresh << 2 << 3, fresh
