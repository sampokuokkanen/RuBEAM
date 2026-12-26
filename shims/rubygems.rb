# Gem::Version for RuBEAM: libraries compare versions with it as they load, and
# Gem::Specification: the gems of the program's Gemfile.lock.
module Gem
  # no gem directories: programs are compiled from their load path
  def self.path = []
  def self.default_dir = ""
  def self.loaded_specs = {}
  def self.ruby_version = Version.new(RUBY_VERSION)

  class Version
    include Comparable
    attr_reader :version

    def self.create(v) = v.is_a?(Version) ? v : new(v)

    def initialize(version)
      @version = version.to_s.strip
    end

    # numbers, and letters for prereleases ("8.2.0.alpha1")
    def segments = @version.gsub("-", ".pre.").scan(/\d+|[a-z]+/i).map { |s| s.match?(/\d/) ? s.to_i : s }
    def prerelease? = @version.match?(/[a-z]/i)
    def to_s = @version
    def inspect = "Gem::Version.new(#{@version.inspect})"
    def hash = @version.hash
    def eql?(other) = other.is_a?(Version) && other.version == @version

    def release
      s = segments
      Version.new(s.take_while { |x| x.is_a?(Integer) }.join("."))
    end

    def ==(other) = (self <=> other) == 0

    def <=>(other)
      other = Version.new(other) if other.is_a?(String)
      return nil unless other.is_a?(Version)

      a = segments
      b = other.segments
      [a.size, b.size].max.times do |i|
        x = a[i] || 0
        y = b[i] || 0
        next if x == y
        return -1 if x.is_a?(String) && y.is_a?(Integer)
        return 1 if x.is_a?(Integer) && y.is_a?(String)
        return x <=> y
      end
      0
    end
  end

  class LoadError < ::LoadError; end
  class MissingSpecError < LoadError; end

  # a gem's name and version (its files are the compiler's)
  class Specification
    extend Enumerable
    attr_reader :name, :version

    def self.each(&block) = __native__(:Gemfile, :locked).map { |name, version| new(name, version) }.each(&block)
    def self.find_all_by_name(name) = select { |spec| spec.name == name }

    def self.find_by_name(name, *requirements)
      raise NotImplementedError, "Gem::Specification.find_by_name with a requirement isn't supported by RuBEAM: compare the spec's version" unless requirements.empty?
      find_all_by_name(name).first || raise(MissingSpecError, "Could not find '#{name}' in the Gemfile.lock")
    end

    def initialize(name, version)
      @name = name
      @version = Version.new(version)
    end

    def full_name = "#{@name}-#{@version}"
  end

  # `extend Gem::Deprecate; deprecate :old, "new", 2026, 1`: the warning that a
  # call of the method would print is left out
  module Deprecate
    def deprecate(name, replacement, year, month) = nil
    def rubygems_deprecate(name, replacement = :none, version = nil) = nil
  end
end
