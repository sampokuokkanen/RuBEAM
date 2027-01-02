# `tap` with several parameters: what the block changes in them is changed in the Array
def app = [200, { "a" => 1 }, ["ok"]]
p app.tap { |s, h, b| h["x"] = 1 }
p app.tap { |_, h| h["x"] = 1; h.delete("a") }
p app.tap { |s, h, b| h.update("y" => 2) if s == 200; b << "more" }
p app.tap { |r| r[1]["z"] = 3 }
class Mid
  def initialize(app) = @app = app
  def call(env)
    @app.call(env).tap do |status, headers, body|
      set headers
      headers["status"] = status
    end
  end
  def set(h) = h["set"] ||= 1
end
p Mid.new(->(e) { app }).call({})
s, h, b = app.tap { |s1, h1, b1| h1["n"] = s1; h1 = {} }
p s, h, b
p app.tap { |s1, h1| s1 += 1; h1["s"] = s1 }, app.tap { |s1, h1, b1, none| h1["none"] = none; none = 5 }
p "text".dup.tap { |t, none| t << "!" if none.nil? }, 5.tap { |n, m| n + 1 }, [].tap { |a1, b1| a1 }
p app.tap { |s1, h1| [1].each { |i| h1["in"] = i } }
count = 0
p app.tap { |s1, h1| count += s1; h1["count"] = count }, count
p((begin; app.tap { |s1, h1| raise "no" }; rescue => e; e.message; end))
p [[1, [2]], [3, [4]]].map { |pair| pair.tap { |a1, b1| b1 << a1 } }
def early = app.tap { |s1, h1| return h1 if s1 == 200 }
p early
p [1, 2].tap { |(a1, b1), *| a1 }, [[1, 2], 3].tap { |(a1, b1), c1| c1 }
# `next` ends the block: what was changed until then stays
p app.tap { |s1, h1| h1["before"] = 1; next if s1 == 200; h1["after"] = 1 }
p app.tap { |s1, h1| next if s1 == 404; h1["after"] = 1 }, app.tap { |s1, h1, b1| b1 << "x"; next b1.clear if s1 == 200 }
p app.tap { |s1, h1| h1["a"] = 2; next h1 if s1 == 200; h1 = 5 }, app.tap { |s1, h1| h1["a"] = 2; h1 = {}; h1["b"] = 1; next if s1 == 200; p 1 }
p [1].tap { |r| r << 2; next if r.size == 2; r << 3 }, [1].tap { |r| [5, 6].each { |i| next if i == 5; r << i } }
p [1].tap { |r| i = 0; while i < 3; i += 1; next if i == 2; r << i; end }
p [1].tap { |r| r = [2] }, [1].tap { |r| r << 3; r = r.dup; r << 4 }, [1].tap { |r| r << 3; next if r.size > 1; r = 2 }
