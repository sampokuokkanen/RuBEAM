# break out of a call whose method's name changes its receiver or an argument in some class
class Reader
  attr_reader :lines, :sep
  def each_line(sep = nil, limit = 0)
    sep << "!" if sep
    got = yield "from a reader"
    @lines = (@lines || 0) + 1
    got
  end
end

class Parser
  attr_reader :found
  def first_b(text)
    r = 1
    text.each_line { |line|
      @found = line
      break if @found == "b\n"
    }
    [r, text]
  end

  def value(text, args = [])
    seen = []
    got = text.each_line(*args) { |line| seen << line; break seen.size if line.start_with?("b") }
    [got, text, seen]
  end
end

parser = Parser.new
p parser.first_b("a\nb\nc\n"), parser.found
p parser.value("a\nb\nc\n"), parser.value("a\n")
text = "a\nb"
n = 0
got = text.each_line { |line| n += 1; break line if line == "a\n" }
p got, n, text
reader = Reader.new
p reader.each_line { |x| break x }, reader.each_line { |x| break }
sep = +"s"
p reader.each_line(sep) { |x| x }, sep, reader.sep
p [1, 2, 3].each { |x| break x * 2 if x == 2 }
list, hash, string = [1, 2], { a: 1 }, +"abc"
p list.delete(9) { break 3 }, hash.delete(:q) { break 4 }, string.gsub!(/b/) { break 5 }, list, hash, string
