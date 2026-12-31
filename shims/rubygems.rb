# Gem::Version for RuBEAM: libraries compare versions with it as they load, and
# Gem::Specification: the gems of the program's Gemfile.lock.
module Gem
  # no gem directories: programs are compiled from their load path
  def self.path = []
  def self.default_dir = ""
  def self.loaded_specs = Specification.to_h { |spec| [spec.name, spec] }
  def self.win_platform? = false
  def self.ruby_version = Version.new(RUBY_VERSION)

  class Version
    include Comparable
    attr_reader :version

    PATTERN = /\A\s*([0-9]+(?>\.[0-9a-zA-Z]+)*(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?)?\s*\z/

    def self.create(v) = v.is_a?(Version) ? v : new(v)
    def self.correct?(version) = version.nil? || PATTERN.match?(version.to_s)

    def initialize(version)
      raise ArgumentError, "Malformed version number string #{version}" unless Version.correct?(version)
      @version = version.to_s.strip
      @version = "0" if @version.empty?
    end

    # the next one up, but for its last number: "5.3.1" -> 5.4
    def bump
      numbers = segments.take_while { |x| x.is_a?(Integer) }
      numbers = numbers[0..-2] if numbers.size > 1
      Version.new([*numbers[0..-2], numbers.last + 1].join("."))
    end

    # numbers, and letters for prereleases ("8.2.0.alpha1")
    def segments = @version.gsub("-", ".pre.").scan(/\d+|[a-z]+/i).map { |s| s.match?(/\d/) ? s.to_i : s }
    def prerelease? = @version.match?(/[a-z]/i)
    def to_s = @version
    def inspect = "#<Gem::Version #{@version.inspect}>"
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

  # "~> 3.1", ">= 1", "< 3"
  class Requirement
    class BadRequirementError < ArgumentError; end
    PATTERN = /\A\s*(=|!=|>=|<=|~>|>|<)?\s*([0-9]+(?>\.[0-9a-zA-Z]+)*(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?)\s*\z/
    attr_reader :requirements

    def self.default = new(">= 0")

    def self.create(*inputs)
      return new(*inputs) if inputs.size > 1
      input = inputs.first
      case input
      when Requirement then input
      when Version, Array then new(input)
      when "!" then raise(NotImplementedError, "Gem::Requirement.source_set isn't supported by RuBEAM")
      else input.respond_to?(:to_str) ? new(input.to_str) : default
      end
    end

    def self.parse(obj)
      return ["=", obj] if obj.is_a?(Version)
      op, version = obj.to_s.match(PATTERN)&.captures
      raise BadRequirementError, "Illformed requirement [#{obj.inspect}]" unless version
      [op || "=", Version.new(version)]
    end

    def initialize(*requirements)
      given = requirements.flatten.compact.uniq
      @requirements = given.empty? ? [Requirement.parse(">= 0")] : given.map { |r| Requirement.parse(r) }
    end

    def satisfied_by?(version)
      raise ArgumentError, "Need a Gem::Version: #{version.inspect}" unless version.is_a?(Version)

      @requirements.all? do |op, wanted|
        case op
        when "=" then version == wanted
        when "!=" then version != wanted
        when ">" then version > wanted
        when "<" then version < wanted
        when ">=" then version >= wanted
        when "<=" then version <= wanted
        else version >= wanted && version.release < wanted.bump
        end
      end
    end
    alias === satisfied_by?
    alias =~ satisfied_by?

    def none? = @requirements.size == 1 && @requirements[0] == [">=", Version.new("0")]
    def exact? = @requirements.size == 1 && @requirements[0][0] == "="
    def prerelease? = @requirements.any? { |_, version| version.prerelease? }
    def as_list = @requirements.map { |op, version| "#{op} #{version}" }
    def to_s = as_list.join(", ")
    def ==(other) = other.is_a?(Requirement) && as_list.sort == other.as_list.sort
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

    # where the program runs, not where it was compiled
    def full_gem_path
      __native__(:Gemfile, :directory_of, @name) || raise(MissingSpecError, "Could not find the files of '#{@name}' (#{@version}) in the gem directories")
    end
    alias gem_dir full_gem_path
  end

  # `extend Gem::Deprecate; deprecate :old, "new", 2026, 1`: the warning that a
  # call of the method would print is left out
  module Deprecate
    def deprecate(name, replacement, year, month) = nil
    def rubygems_deprecate(name, replacement = :none, version = nil) = nil
  end
end
