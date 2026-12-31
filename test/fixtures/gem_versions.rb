# Gem::Version and Gem::Requirement, by the names of rubygems' own files too (mime-types requires them)
require "rubygems/version"
require "rubygems/requirement"

def try
  yield
rescue ArgumentError => e
  [e.class, e.message]
end

a = Gem::Version.new("3.2.9")
p a < Gem::Version.new("3"), a.segments, Gem::Version.new("1.0.a").prerelease?, Gem::Version.new(a.to_s) == a, a.release
p %w[5.3.1 5 1.0.a 2.1.b3].map { |v| Gem::Version.new(v).bump.to_s }
p Gem::Version.correct?("1.2"), Gem::Version.correct?("x y"), Gem::Version.new(" 1.4 ").to_s, Gem::Version.new("").to_s, Gem::Version.create(nil)
p try { Gem::Version.new("junk") }
p %w[1.10 1.9 1.9.a 1.2 2].map { |v| Gem::Version.new(v) }.sort.map(&:to_s)

[["~> 3.1"], [">= 1", "< 3"], ["~> 3.2.0"], ["3.2.9"], ["!= 3.2.9"], ["> 3.2.9.a"], ["~> 4"], [], ["<= 3.2.9"], ["~> 3.2.10"]].each do |wanted|
  r = Gem::Requirement.new(*wanted)
  p [r.as_list, r.to_s, r.satisfied_by?(a), r.none?, r.exact?, r.prerelease?]
end
p Gem::Requirement.create("~> 1.0") == Gem::Requirement.new("~> 1.0"), Gem::Requirement.create(a).to_s, Gem::Requirement.default.to_s
p Gem::Requirement.new("~> 1.0") === Gem::Version.new("1.5"), Gem::Requirement.new("~> 2.0.a").satisfied_by?(Gem::Version.new("2.0.b"))
p try { Gem::Requirement.new("about 3") }, try { Gem::Requirement.new("> 1").satisfied_by?("2") }
