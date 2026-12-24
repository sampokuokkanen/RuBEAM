# Dir.glob and Dir[]: braces (with a slash in them, as Rails' fixtures have), order, base:, a block
require "tmpdir"
require "fileutils"

G = Dir.mktmpdir("corundum-glob")
FileUtils.mkdir_p(["#{G}/sub/deep", "#{G}/.hid", "#{G}/x"])
%w[a.yml b.rb sub/c.yml sub/deep/d.yml .hid/e.yml .dot.yml x.yml x/y.yml].each { |f| File.write("#{G}/#{f}", "") }
def s(l) = l.map { |f| f.delete_prefix(G + "/") }
p s(Dir["#{G}/x{.yml,/**/*.yml}"])
p s(Dir["#{G}/{**,*}/*.{yml}"]), s(Dir["#{G}/{**,*}/*.{yml}"].uniq)
p s(Dir["#{G}/{b,a}.{rb,yml}"]), s(Dir["#{G}/{a,{b,x}}.{yml,rb}"])
p s(Dir["#{G}/**/*.yml"]), s(Dir["#{G}/*"]), s(Dir["#{G}/sub/**"]), s(Dir["#{G}/*/"])
p s(Dir["#{G}/x.yml", "#{G}/a.yml"]), s(Dir.glob(["#{G}/x.yml", "#{G}/*.rb"]))
p Dir.glob("*.yml", base: G), Dir.glob("**/*.yml", base: "#{G}/sub")
p s(Dir.glob("#{G}/*.yml", File::FNM_DOTMATCH)), s(Dir.glob("#{G}/none{,x}")), s(Dir["#{G}/a{,.yml}"])
r = []; Dir.glob("#{G}/*.yml") { |f| r << File.basename(f) }; p r
p s(Dir["#{G}/[ab].*"]), s(Dir["#{G}/?.yml"]), s(Dir["#{G}/{a.yml"])
p Dir.glob("*/", base: G), s(Dir["#{G}/sub/**/*"]), Dir.glob("nope/*", base: G), File::FNM_DOTMATCH
FileUtils.rm_rf(G)
