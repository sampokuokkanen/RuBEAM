# Runs ruby/spec's core specs with RuBEAM.
#   ruby test/spec/run.rb [string array/push …]
# SPEC: a checkout of github.com/ruby/spec (default ~/rubeam-vendor/ruby-spec).
# BIN=ruby checks mspec.rb itself: what fails there isn't RuBEAM's doing.
# JOBS=4 files at a time. OUT: a directory to leave each file's results in.
#
# known/<class>.txt lists the examples that don't pass, so that a run fails when
# another one stops passing, or when one of them passes (take it off the list:
# UPDATE=1 writes the lists anew). Each says which kind it is:
#   design  can't pass under value semantics (one object seen from two places,
#           methods of a single object, global variables): see docs/semantics.md
#   runner  mspec.rb's doing: it doesn't pass in CRuby either (RUNNER_GAPS=1 BIN=ruby writes runner.txt)
#   chance  passes now and then (a shuffle that gives the same order): neither is an
#           error. Written by hand; UPDATE=1 keeps it
#   fails   to be done; `*` for a file that doesn't compile
require "fileutils"
require "open3"
require "etc"

HERE = __dir__
SPEC_DIR = File.expand_path(ENV["SPEC"] || "~/rubeam-vendor/ruby-spec")
BIN = ENV["BIN"] || File.expand_path("../../rubeam", HERE)
CLASSES = %w[string array hash integer]
# (seconds a file may take: for what never ends. The largest compiles in 10 on a
# laptop, and took over 40 on a CI machine)
LIMIT = 150

# `x.should.equal?(y)`: `equal?` can't be defined in RuBEAM, and a predicate
# every object has (`frozen?`) would be asked of the matcher itself
def rewrite(src)
  src.gsub(/\.should(_not)?\.equal\?/, '.should\1.same?')
     .gsub(/\.should(_not)?\.(?!same\?)([a-z_]+\?)\(/, '.should\1.ask(:\2, ')
     .gsub(/\.should(_not)?\.(?!same\?)([a-z_]+\?) +(?=[^\s#;}])/, '.should\1.ask :\2, ')
     .gsub(/\.should(_not)?\.(?!same\?)([a-z_]+\?)(?=\s|$|;|\})/, '.should\1.ask(:\2)')
     # `eval("(2..)")`, for Rubies that couldn't parse it: the code itself
     .gsub(/\beval\("(\([-\d. ]+\)[^"#\\]*)"\)/, '\1')
end

# (always the same place: a compiled program is cached under its path. A cache
# of its own: it holds a program for every file.)
work = File.expand_path("~/.cache/rubeam-spec/src")
ENV["RUBEAM_CACHE_DIR"] ||= File.expand_path("~/.cache/rubeam-spec/programs")
ENV["RUBEAM_CACHE_KEEP"] ||= "2000"
(Dir["#{SPEC_DIR}/core/**/*.rb"] + Dir["#{SPEC_DIR}/shared/**/*.rb"] + Dir["#{SPEC_DIR}/fixtures/**/*.rb"]).each do |f|
  to = f.sub(SPEC_DIR, work)
  FileUtils.mkdir_p(File.dirname(to))
  src = File.binread(f)
  src = rewrite(src) if src.include?(".should")
  File.binwrite(to, src) unless File.exist?(to) && File.binread(to) == src
end
File.write("#{work}/spec_helper.rb", "require \"mspec\"\n")

names = ARGV.empty? ? CLASSES : ARGV
files = names.flat_map do |n|
  n.include?("/") ? ["#{work}/core/#{n}_spec.rb"] : Dir["#{work}/core/#{n}/*_spec.rb"].sort
end

flags = BIN.end_with?("ruby") ? ["-W0", "-I", "#{HERE}/cruby"] : ["--compile"]
queue = Queue.new
files.each { |f| queue << f }
results = {}
lock = Mutex.new

Array.new((ENV["JOBS"] || 4).to_i) do
  Thread.new do
    while (f = (queue.pop(true) rescue nil))
      out = err = ""
      Open3.popen3(BIN, *flags, "-I", HERE, f) do |i, o, e, t|
        i.close
        readers = [Thread.new { o.read }, Thread.new { e.read }]
        unless t.join(LIMIT)
          Process.kill("KILL", t.pid)
          err = "took more than #{LIMIT} s"
        end
        out = readers[0].value.scrub
        err += readers[1].value.scrub
      end
      lines = out.lines(chomp: true).filter_map { |l| l.split("\t", 3) if l.match?(/\A(ok|FAIL|ERROR|SKIP)\t/) }
      # (a title may show a lambda: its address and its path are of this run only)
      lines.each { |l| l[1] = l[1].gsub(/#<Proc:0x\h+ [^>]*>/, "#<Proc>") if l[1] }
      name = f.sub("#{work}/core/", "").sub("_spec.rb", "")
      err = err.gsub("#{work}/", "").strip
      lock.synchronize { results[name] = [lines, err] }
      next unless ENV["OUT"]
      FileUtils.mkdir_p(File.dirname("#{ENV["OUT"]}/#{name}"))
      File.write("#{ENV["OUT"]}/#{name}", lines.map { |l| l.join("\t") }.join("\n") + "\n#{"STDERR\t#{err}\n" unless err.empty?}")
    end
  end
end.each(&:join)

names.map { |n| n.split("/").first }.uniq.each do |cls|
  mine = results.select { |n, _| n.start_with?("#{cls}/") }
  count = mine.values.flat_map(&:first).map(&:first).tally
  none = mine.count { |_, (lines, err)| lines.empty? && !err.empty? }
  puts "#{cls}: #{mine.size} files, #{none} ran nothing; #{%w[ok FAIL ERROR SKIP].map { |k| "#{k} #{count[k] || 0}" }.join(", ")}"
end
exit if BIN.end_with?("ruby") && !ENV["RUNNER_GAPS"]

DESIGN = /should (not )?be the same object|ImmutableError|have no identity|a method of one object|global variables don't exist|singleton_class_node|global_variable_target/

# {[file, title] => kind} of what didn't pass (a title used twice passes when both do)
def failing(results)
  results.each_with_object({}) do |(file, (lines, err)), bad|
    lines.each { |status, title, why| bad[[file, title]] = DESIGN.match?(why.to_s) ? "design" : "fails" unless status == "ok" }
    # (an exception outside the examples: what was to follow didn't run)
    bad[[file, "*"]] = DESIGN.match?(err) ? "design" : "fails" if lines.empty? || err.include?("cannot compile") || err.start_with?("took more")
  end
end

def list(cls) = "#{HERE}/known/#{cls}.txt"

def known(cls)
  return {} unless File.exist?(list(cls))
  File.readlines(list(cls), chomp: true).reject { |l| l.empty? || l.start_with?("#") }.to_h { |l| kind, file, title = l.split("\t", 3); [[file, title], kind] }
end

now = failing(results)

if ENV["RUNNER_GAPS"]
  File.write("#{HERE}/known/runner.txt", now.keys.sort.map { |k| k.join("\t") + "\n" }.join)
  exit
end

gaps = File.exist?("#{HERE}/known/runner.txt") ? File.readlines("#{HERE}/known/runner.txt", chomp: true).to_h { |l| [l.split("\t", 2), true] } : {}
now.each_key { |k| now[k] = "runner" if gaps[k] }
clean = true

names.map { |n| n.split("/").first }.uniq.each do |cls|
  mine = now.select { |(file, _), _| file.start_with?("#{cls}/") }

  if ENV["UPDATE"]
    old = known(cls).select { |(file, _), kind| kind == "chance" || !results.key?(file) }
    File.write(list(cls), mine.merge(old).sort.map { |(file, title), kind| "#{kind}\t#{file}\t#{title}\n" }.join)
    next
  end

  was = known(cls).select { |(file, _), _| results.key?(file) }
  dead = results.keys.to_h { |f| [f, now.key?([f, "*"])] }
  broken = mine.keys - was.keys
  fixed = (was.keys - mine.keys).reject { |k| was[k] == "chance" || (k[1] != "*" && dead[k[0]]) }
  broken.each { |file, title| puts "BROKEN #{file}: #{title}#{" (#{results[file][1].lines.first(4).map(&:strip).join(" ")[0, 600]})" if title == "*"}" }
  fixed.each { |file, title| puts "PASSES NOW #{file}: #{title}" }
  clean &&= broken.empty? && fixed.empty?
end

exit(clean ? 0 : 1)
