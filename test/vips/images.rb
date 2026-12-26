# What Active Storage and image_processing do with images (shims/vips.rb), as
# the ruby-vips gem does it: test/vips_test.exs. images.out is CRuby's.
require "vips"
require "tmpdir"

HERE = __dir__

def file(name) = File.join(HERE, name)
def shape(path) = Vips::Image.new_from_file(path).then { |i| [i.width, i.height, i.get("vips-loader")] }

def refused
  yield
  puts "read"
rescue Vips::Error
  puts "Vips::Error"
end

image = Vips::Image.new_from_file(file("wide.jpg"))
p image.width, image.height, image.has_alpha?, image.bands
refused { image.get("orientation") }

rotated = Vips::Image.new_from_file(file("rotated.jpg"))
p rotated.get("orientation"), [rotated.width, rotated.height], [rotated.autorot.width, rotated.autorot.height]

def written(name)
  Dir.mktmpdir do |dir|
    path = File.join(dir, name)
    yield path
    p shape(path)
  end
end

written("a.webp") { |to| Vips::Image.thumbnail(file("wide.jpg"), 60, height: 60, size: :down).write_to_file(to) }
written("a.png") { |to| Vips::Image.thumbnail(file("wide.jpg"), 500, height: 500, size: :down).write_to_file(to) }
written("a.png") { |to| Vips::Image.thumbnail(file("wide.jpg"), 40, height: 40, crop: :centre).write_to_file(to) }
written("a.jpg") { |to| Vips::Image.thumbnail(file("rotated.jpg"), 30, height: 30).write_to_file(to, Q: 40) }
written("a.jpg") { |to| rotated.autorot.thumbnail_image(30, height: 30, no_rotate: true).rot90.write_to_file(to) }

# two operations while untrusted formats are blocked: what's between them isn't untrusted
Vips.block_untrusted(true)
written("a.png") { |to| image.thumbnail_image(60, height: 60).crop(0, 0, 10, 20).write_to_file(to) }
written("no_suffix") { |to| image.write_to_target(Vips::Target.new_to_file(to), ".png") }

%w[broken.png icon.svg none.jpg].each { |name| refused { Vips::Image.new_from_file(file(name)) } }
refused { image.write_to_file(File.join(Dir.tmpdir, "a.nothing")) }

Vips.block("VipsForeignLoadNsgif", true)
refused { Vips::Image.new_from_file(file("wide.gif")) }
Vips.block("VipsForeignLoadNsgif", false)
refused { Vips::Image.new_from_file(file("wide.gif")) }
