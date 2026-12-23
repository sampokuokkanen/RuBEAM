# What ruby/spec's files use of mspec, small enough for value semantics: mspec
# itself redefines methods on single objects and shares them (mocks, contexts).
# Prints one line per example: `ok`, `FAIL` or `ERROR`, its name, and why.
# CRuby runs it too, which checks it: see run.rb.
require "corundum/holder"

class SpecFailure < StandardError; end
class SpecUnsupported < StandardError; end

class SpecState
  include Corundum::Holder
  attr_accessor :names, :befores, :afters, :examples, :shared, :mocks, :pad, :count

  def initialize
    @names = []
    @befores = []
    @afters = []
    @examples = []
    @shared = {}
    @mocks = []
    @pad = nil
    @count = 0
  end
end

SPEC = SpecState.new
TOLERANCE = 0.00003

# self in an example: its ivars are those `before` set
class SpecEnv
  include Corundum::Holder
end

module SpecRun
  def self.describe(name, block)
    outer = [SPEC.names, SPEC.befores, SPEC.afters, SPEC.examples]
    SPEC.names = outer[0] + [name.to_s]
    SPEC.examples = []
    block.call
    examples = SPEC.examples
    befores = SPEC.befores
    afters = SPEC.afters
    title = SPEC.names.join(" ")
    examples.each { |desc, body| example("#{title} #{desc}", befores, afters, body) }
    SPEC.names, SPEC.befores, SPEC.afters, SPEC.examples = outer
  end

  def self.example(title, befores, afters, body)
    env = SpecEnv.new
    SPEC.mocks = []
    SPEC.count = 0
    result =
      begin
        befores.each do |b|
          if b.is_a?(Array)
            env.instance_variable_set(:@method, b[0])
            env.instance_variable_set(:@object, b[1])
          else
            env.instance_exec(&b)
          end
        end
        env.instance_exec(&body)
        SPEC.mocks.each { |m| m.__verify }
        "ok"
      rescue SpecFailure => e
        "FAIL\t#{e.message}"
      rescue SpecUnsupported => e
        "SKIP\t#{e.message}"
      rescue SystemExit, Interrupt
        raise
      rescue Exception => e
        "ERROR\t#{e.class}: #{e.message}"
      end
    begin
      afters.each { |b| env.instance_exec(&b) }
    rescue Exception
      nil
    end
    status, why = result.split("\t", 2)
    puts [status, title.gsub(/\s+/, " "), why.to_s.gsub(/\s+/, " ")[0, 200]].join("\t")
  end

  def self.fail(msg) = raise(SpecFailure, msg)

  def self.show(v)
    s = v.inspect
    s.size > 80 ? s[0, 80] + "..." : s
  end
end

module SpecMatch
  # what a block raised, or nil
  def self.raised(blk)
    blk.call
    nil
  rescue Exception => e
    e
  end

  def self.same_error?(e, klass, message)
    return false unless klass === e
    case message
    when String then message == e.message
    when Regexp then message.match?(e.message)
    else true
    end
  end
end

class SpecPositive
  def initialize(actual) = @actual = actual
  def ==(x) = @actual == x || SpecRun.fail("#{SpecRun.show(@actual)} should == #{SpecRun.show(x)}")
  def !=(x) = @actual != x || SpecRun.fail("#{SpecRun.show(@actual)} should != #{SpecRun.show(x)}")
  def <(x) = @actual < x || SpecRun.fail("#{SpecRun.show(@actual)} should < #{SpecRun.show(x)}")
  def <=(x) = @actual <= x || SpecRun.fail("#{SpecRun.show(@actual)} should <= #{SpecRun.show(x)}")
  def >(x) = @actual > x || SpecRun.fail("#{SpecRun.show(@actual)} should > #{SpecRun.show(x)}")
  def >=(x) = @actual >= x || SpecRun.fail("#{SpecRun.show(@actual)} should >= #{SpecRun.show(x)}")
  def =~(x) = @actual =~ x || SpecRun.fail("#{SpecRun.show(@actual)} should =~ #{SpecRun.show(x)}")
  # (`equal?` can't be defined: run.rb writes `same?` for it)
  def same?(x) = @actual.equal?(x) || SpecRun.fail("#{SpecRun.show(@actual)} should be the same object as #{SpecRun.show(x)}")

  def raise(klass = Exception, message = nil, **, &blk)
    e = SpecMatch.raised(@actual)
    SpecRun.fail("should raise #{klass}, raised nothing") if e.nil?
    SpecRun.fail("should raise #{klass}#{" #{message.inspect}" if message}, got #{e.class}: #{e.message}") unless SpecMatch.same_error?(e, klass, message)
    blk&.call(e)
    true
  end

  def ask(name, *args) = @actual.__send__(name, *args) || SpecRun.fail("#{SpecRun.show(@actual)}.#{name}(#{args.map { |a| SpecRun.show(a) }.join(", ")}) should be true")
end

class SpecNegative
  def initialize(actual) = @actual = actual
  def ==(x) = @actual == x && SpecRun.fail("#{SpecRun.show(@actual)} should not == #{SpecRun.show(x)}")
  def =~(x) = @actual =~ x && SpecRun.fail("#{SpecRun.show(@actual)} should not =~ #{SpecRun.show(x)}")
  def same?(x) = @actual.equal?(x) && SpecRun.fail("#{SpecRun.show(@actual)} should not be the same object as #{SpecRun.show(x)}")

  def raise(klass = Exception, message = nil, **)
    e = SpecMatch.raised(@actual)
    SpecRun.fail("should not raise #{klass}, got #{e.class}: #{e.message}") if e && SpecMatch.same_error?(e, klass, message)
    Kernel.raise(e) if e
    true
  end

  def ask(name, *args) = @actual.__send__(name, *args) && SpecRun.fail("#{SpecRun.show(@actual)}.#{name}(#{args.map { |a| SpecRun.show(a) }.join(", ")}) should be false")
end

# `x.should be_close(y, d)` and the like: a block that says what's wrong, or nil
class SpecMatcher
  def initialize(&blk) = @blk = blk
  def problem(x) = @blk.call(x)
end

class Object
  def should(m = SpecPositive)
    return SpecPositive.new(self) if m == SpecPositive
    why = m.problem(self)
    SpecRun.fail(why) if why
    true
  end

  def should_not(m = SpecNegative)
    return SpecNegative.new(self) if m == SpecNegative
    SpecRun.fail("#{SpecRun.show(self)} should not match") unless m.problem(self)
    true
  end

  def describe(name, _opts = nil, &blk)
    if _opts.is_a?(Hash) && _opts[:shared]
      SPEC.shared = SPEC.shared.merge(name => blk)
    else
      SpecRun.describe(name, blk)
    end
  end

  def context(name, &blk) = SpecRun.describe(name, blk)

  # (without a block: a note that it's to be written)
  def it(name, &blk)
    return if blk.nil?
    SPEC.examples = SPEC.examples + [[name, blk]]
    nil
  end

  def before(_when = :each, &blk)
    SPEC.befores = SPEC.befores + [blk]
    nil
  end

  def after(_when = :each, &blk)
    SPEC.afters = [blk] + SPEC.afters
    nil
  end

  def it_behaves_like(name, meth, object = nil)
    blk = SPEC.shared[name] || raise(ArgumentError, "no shared spec #{name}")
    befores = SPEC.befores
    SPEC.befores = [[meth, object]] + befores
    SpecRun.describe("(#{meth.inspect})", blk)
    SPEC.befores = befores
    nil
  end

  def it_should_behave_like(name) = SPEC.shared[name].call

  # --- matchers
  def be_close(x, d) = SpecMatcher.new { |a| "#{a.inspect} should be close to #{x.inspect}" unless (a - x).abs < d }
  def be_positive_zero = SpecMatcher.new { |a| "#{a.inspect} should be 0.0" unless a == 0.0 && 1 / a > 0 }
  def be_negative_zero = SpecMatcher.new { |a| "#{a.inspect} should be -0.0" unless a == 0.0 && 1 / a < 0 }

  def be_computed_by(meth, *args)
    SpecMatcher.new do |rows|
      bad = rows.find { |row| row[0].__send__(meth, *row[1..-2], *args) != row[-1] }
      "#{bad[0].inspect}.#{meth}(#{(bad[1..-2] + args).map(&:inspect).join(", ")}) should be #{bad[-1].inspect}, got #{bad[0].__send__(meth, *bad[1..-2], *args).inspect}" if bad
    end
  end

  def raise_consistent_error(klass, message = nil)
    message = nil if RUBY_ENGINE == "ruby" && RUBY_VERSION < "4.1"
    SpecMatcher.new do |blk|
      e = SpecMatch.raised(blk)
      "should raise #{klass} #{message}, got #{e.inspect}" unless SpecMatch.same_error?(e, klass, message)
    end
  end

  def complain(*) = raise(SpecUnsupported, "warnings")
  def ruby_exe(*, **) = raise(SpecUnsupported, "runs another ruby")

  # --- helpers
  def nan_value = 0 / 0.0
  def infinity_value = 1 / 0.0
  def bignum_value(plus = 0) = 2**64 + plus
  def max_long = 2**63 - 1
  def max_length = 2**63 - 1
  def min_long = -(2**63)
  def fixnum_max = 2**62 - 1
  def fixnum_min = -(2**62)
  def fixture(file, *args) = File.join(File.dirname(file), file.include?("/shared/") ? "../fixtures" : "fixtures", *args)
  def flunk(msg = "flunked") = SpecRun.fail(msg)
  def suppress_warning = yield

  # --- guards
  def ruby_version_is(range)
    yes = range.is_a?(Range) ? spec_version_in?(range) : spec_version(RUBY_VERSION) <=> spec_version(range)
    yes = yes >= 0 if yes.is_a?(Integer)
    return yes unless block_given?
    yield if yes
  end

  def spec_version(s) = s.split(".").first(3).map(&:to_i).then { |v| v + [0] * (3 - v.size) }

  def spec_version_in?(range)
    v = spec_version(RUBY_VERSION)
    return false if range.begin.to_s != "" && (v <=> spec_version(range.begin)) < 0
    return true if range.end.to_s == ""
    c = v <=> spec_version(range.end)
    range.exclude_end? ? c < 0 : c <= 0
  end

  def ruby_bug(*) = yield
  def guard(cond, *) = (yield if cond.call)
  def not_supported_on(*) = yield
  def platform_is(*names, **opts) = (yield if spec_platform?(names, opts))
  def platform_is_not(*names, **opts) = (yield unless spec_platform?(names, opts))
  def spec_platform?(names, opts) = names.any? { |n| RUBY_PLATFORM.include?(n.to_s) } || opts.values.include?(64)

  # --- mocks: an object that answers what it was told to
  def mock(name = "mock", _opts = nil) = MockObject.new(name.to_s)
  def mock_numeric(name = "mock", _opts = nil) = MockObject.new(name.to_s)

  def mock_int(n)
    m = MockObject.new("int")
    m.should_receive(:to_int).any_number_of_times.and_return(n)
    m
  end

  def should_receive(*) = raise(SpecUnsupported, "should_receive on #{self.class}: a method of one object")
  def should_not_receive(*) = raise(SpecUnsupported, "should_not_receive on #{self.class}: a method of one object")
end

# (what `should_receive` answers, still being told)
class SpecExpected
  include Corundum::Holder
  attr_reader :name, :calls, :args, :min, :max

  def initialize(name, min, max)
    @name = name
    @min = min
    @max = max
    @calls = 0
    @returns = [nil]
    @args = nil
    @raises = nil
    @yields = nil
  end

  def with(*args) = tell { @args = args }
  def and_return(*vals) = tell { @returns = vals; @min = @max = vals.size if vals.size > 1 && @max }
  def and_raise(e) = tell { @raises = e }
  def and_yield(*vals) = tell { @yields = vals }
  def any_number_of_times = tell { @min = 0; @max = nil }
  def at_least(n) = tell { @min = n == :once ? 1 : n; @max = nil }
  def at_most(n) = tell { @min = 0; @max = n }
  def exactly(n) = tell { @min = @max = n }
  def times = self
  def once = tell { @min = @max = 1 }
  def twice = tell { @min = @max = 2 }

  def tell
    yield
    self
  end

  def answer(blk)
    @calls += 1
    Kernel.raise(@raises) if @raises
    blk.call(*@yields) if @yields
    @calls <= @returns.size ? @returns[@calls - 1] : @returns[-1]
  end

  def problem
    "expected #{@name} #{@min} times, got #{@calls}" if @calls < @min || (@max && @calls > @max)
  end
end

class MockObject
  include Corundum::Holder

  def initialize(name)
    @name = name
    @told = []
    SPEC.mocks = SPEC.mocks + [self]
  end

  def should_receive(name) = __tell(SpecExpected.new(name, 1, 1))
  def should_not_receive(name) = __tell(SpecExpected.new(name, 0, 0))
  def stub!(name) = __tell(SpecExpected.new(name, 0, nil))

  def __tell(e)
    @told = [e] + @told
    e
  end

  def __verify
    @told.each { |e| SpecRun.fail("#{@name}: #{e.problem}") if e.problem }
  end

  def __find(name, args) = @told.find { |e| e.name == name && (e.args.nil? || e.args == args) }
  def respond_to_missing?(name, _all = false) = @told.any? { |e| e.name == name }

  def method_missing(name, *args, &blk)
    e = __find(name, args)
    return super unless e
    e.answer(blk)
  end

  def __told?(name) = @told.any? { |e| e.name == name }

  # what every object answers, unless told otherwise
  def ==(o) = __told?(:==) ? method_missing(:==, o) : super
  def eql?(o) = __told?(:eql?) ? method_missing(:eql?, o) : super
  def hash = __told?(:hash) ? method_missing(:hash) : super
  def to_s = __told?(:to_s) ? method_missing(:to_s) : super
  def inspect = __told?(:inspect) ? method_missing(:inspect) : "#<mock #{@name}>"
  def <=>(o) = __told?(:<=>) ? method_missing(:<=>, o) : super
  def ===(o) = __told?(:===) ? method_missing(:===, o) : super
  def freeze = __told?(:freeze) ? method_missing(:freeze) : super
end

module ScratchPad
  def self.clear = SPEC.pad = nil
  def self.record(x) = SPEC.pad = x
  def self.<<(x) = SPEC.pad = SPEC.pad + [x]
  def self.recorded = SPEC.pad
end
