# Set (core in Ruby 4.0), backed by a Hash of member => true. A Set is a value:
# add/delete/merge update it in place (Swift-style), dup is free.
class Set
  # values have no identity: such members are the same when their contents are
  def compare_by_identity
    @hash = @hash.compare_by_identity
    self
  end

  def compare_by_identity? = @hash.compare_by_identity?

  include Enumerable

  def self.[](*items) = new(items)

  def initialize(items = nil, &blk)
    # (built from a literal, so the compiler knows @hash is always a Hash:
    # Compiler.IvarTypes)
    @hash = {}
    if blk
      items&.each { |x| @hash[blk.call(x)] = true }
    else
      items&.each { |x| @hash[x] = true }
    end
  end

  def add(x)
    @hash[x] = true
    self
  end

  def <<(x) = add(x)

  def add?(x)
    return nil if @hash.key?(x)
    @hash[x] = true
    self
  end

  def delete(x)
    @hash.delete(x)
    self
  end

  def delete?(x)
    return nil unless @hash.key?(x)
    @hash.delete(x)
    self
  end

  def merge(*enums)
    @hash = @hash.merge(enums.flat_map(&:to_a).to_h { |x| [x, true] })
    self
  end

  def subtract(enum)
    gone = enum.to_a
    @hash = @hash.reject { |k, _| gone.include?(k) }
    self
  end

  def clear
    @hash = {}
    self
  end

  def include?(x) = @hash.key?(x)
  def member?(x) = @hash.key?(x)
  def ===(x) = @hash.key?(x)
  def contain?(x) = @hash.key?(x)
  def size = @hash.size
  def length = @hash.size
  def count(*args, &blk) = args.empty? && blk.nil? ? @hash.size : to_a.count(*args, &blk)
  def empty? = @hash.empty?
  def any?(&blk) = blk ? to_a.any?(&blk) : !@hash.empty?
  def to_a = @hash.keys
  def entries = @hash.keys
  def to_set = self
  def dup = Set.new(@hash.keys)
  def clone = dup
  def freeze = self
  def frozen? = false
  def hash = @hash.keys.sort_by(&:hash).hash
  def eql?(other) = self == other
  def ==(other) = other.is_a?(Set) && size == other.size && other.all? { |x| @hash.key?(x) }

  def |(enum) = Set.new(to_a + enum.to_a)
  def union(enum) = self | enum
  def +(enum) = self | enum
  def &(enum) = Set.new(enum.to_a.select { |x| @hash.key?(x) })
  def intersection(enum) = self & enum
  def -(enum) = Set.new(to_a - enum.to_a)
  def difference(enum) = self - enum

  def ^(enum)
    other = Set.new(enum.to_a)
    Set.new(to_a.reject { |x| other.include?(x) } + other.to_a.reject { |x| @hash.key?(x) })
  end

  def subset?(o) = size <= o.size && all? { |x| o.include?(x) }
  def <=(o) = subset?(o)
  def superset?(o) = o.subset?(self)
  def >=(o) = superset?(o)
  def proper_subset?(o) = size < o.size && subset?(o)
  def <(o) = proper_subset?(o)
  def proper_superset?(o) = o.proper_subset?(self)
  def >(o) = proper_superset?(o)
  def disjoint?(o) = o.to_a.none? { |x| @hash.key?(x) }
  def intersect?(o) = !disjoint?(o)

  def each(&blk)
    return to_a.each unless blk
    @hash.each_key(&blk)
    self
  end

  def map(&blk) = to_a.map(&blk)
  def collect(&blk) = to_a.map(&blk)
  def flat_map(&blk) = to_a.flat_map(&blk)
  def select(&blk) = to_a.select(&blk)
  def filter(&blk) = to_a.select(&blk)
  def reject(&blk) = to_a.reject(&blk)
  def filter_map(&blk) = to_a.filter_map(&blk)
  def grep(pat, &blk) = to_a.grep(pat, &blk)
  def grep_v(pat, &blk) = to_a.grep_v(pat, &blk)
  def find(&blk) = to_a.find(&blk)
  def detect(&blk) = to_a.find(&blk)
  def all?(&blk) = to_a.all?(&blk)
  def none?(&blk) = to_a.none?(&blk)
  def partition(&blk) = to_a.partition(&blk)
  def group_by(&blk) = to_a.group_by(&blk)
  def each_slice(n, &blk) = (r = to_a.each_slice(n, &blk); blk ? self : r)
  def each_with_index(&blk) = (r = to_a.each_with_index(&blk); blk ? self : r)
  def each_with_object(o, &blk) = to_a.each_with_object(o, &blk)
  def inject(*args, &blk) = to_a.inject(*args, &blk)
  def reduce(*args, &blk) = to_a.inject(*args, &blk)
  def sort(&blk) = to_a.sort(&blk)
  def sort_by(&blk) = to_a.sort_by(&blk)
  def min(&blk) = to_a.min(&blk)
  def max(&blk) = to_a.max(&blk)
  def min_by(&blk) = to_a.min_by(&blk)
  def max_by(&blk) = to_a.max_by(&blk)
  def sum(*args, &blk) = to_a.sum(*args, &blk)
  def first(*n) = n.empty? ? to_a.first : to_a.first(n[0])
  def tally = to_a.tally
  def zip(*o) = to_a.zip(*o)
  def join(sep = "") = to_a.join(sep)

  def select!(&blk)
    @hash = @hash.select { |k, _| blk.call(k) }
    self
  end

  def reject!(&blk)
    @hash = @hash.reject { |k, _| blk.call(k) }
    self
  end

  def keep_if(&blk) = select!(&blk)
  def delete_if(&blk) = reject!(&blk)

  def map!(&blk)
    xs = to_a.map(&blk)
    @hash = {}
    xs.each { |x| @hash[x] = true }
    self
  end

  def inspect = "Set[#{to_a.map(&:inspect).join(", ")}]"
  def to_s = inspect
end
