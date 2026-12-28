# Enumerator::Lazy, loaded where a program calls `lazy`. A source and the steps
# put on it, run element by element when something asks for the elements: the
# blocks run in Ruby's order, and no further than needed (`(1..).lazy`).
class Enumerator
  class Lazy
    include Enumerable

    def initialize(source, steps = [])
      @source = source
      @steps = steps
    end

    def __with(kind, arg = nil, &blk) = Lazy.new(@source, @steps + [[kind, arg, blk]])

    def map(&blk) = __with(:map, &blk)
    def collect(&blk) = __with(:map, &blk)
    def select(&blk) = __with(:select, &blk)
    def filter(&blk) = __with(:select, &blk)
    def reject(&blk) = __with(:reject, &blk)
    def filter_map(&blk) = __with(:filter_map, &blk)
    def flat_map(&blk) = __with(:flat_map, &blk)
    def collect_concat(&blk) = __with(:flat_map, &blk)
    def take_while(&blk) = __with(:take_while, &blk)
    def drop_while(&blk) = __with(:drop_while, &blk)
    def grep(pattern, &blk) = blk ? __with(:grep, pattern).map(&blk) : __with(:grep, pattern)
    def grep_v(pattern, &blk) = blk ? __with(:grep_v, pattern).map(&blk) : __with(:grep_v, pattern)
    def take(n) = __with(:take, n)
    def drop(n) = __with(:drop, n)
    def compact = __with(:compact)
    def with_index(offset = 0, &blk) = __with(:with_index, offset || 0, &blk)
    def each_with_index = __with(:with_index, 0)
    def tap_each(&blk) = __with(:tap_each, &blk)

    def lazy = self
    def eager = to_a
    def force = to_a
    def size = nil
    def inspect = "#<Enumerator::Lazy: ...>"

    def to_a
      out = []
      each { |x| out << x }
      out
    end

    def first(n = nil)
      return take(n).to_a if n
      each { |x| return x }
      nil
    end

    # (a range without an end isn't expanded anywhere else)
    def __each_of_source
      if @source.is_a?(Range) && (@source.end.nil? || @source.end == Float::INFINITY)
        x = @source.begin
        while true
          yield x
          x = x.succ
        end
      else
        @source.each { |x| yield x }
      end
    end

    def each
      counts = @steps.map { |kind, arg, _| kind == :with_index ? arg : 0 }
      return self if @steps.any? { |kind, arg, _| kind == :take && arg == 0 }

      __each_of_source do |x|
        values = [x]
        done = false
        i = 0
        while i < @steps.size && !values.empty?
          kind, arg, blk = @steps[i]
          kept = []
          values.each do |v|
            case kind
            when :map then kept << blk.call(v)
            when :tap_each
              blk.call(v)
              kept << v
            when :select then kept << v if blk.call(v)
            when :reject then kept << v unless blk.call(v)
            when :filter_map
              r = blk.call(v)
              kept << r if r
            when :flat_map
              r = blk.call(v)
              r.is_a?(Array) ? kept.concat(r) : kept << r
            when :grep then kept << v if arg === v
            when :grep_v then kept << v unless arg === v
            when :compact then kept << v unless v.nil?
            when :with_index
              if blk
                blk.call(v, counts[i])
                kept << v
              else
                kept << [v, counts[i]]
              end
              counts[i] += 1
            when :take
              if counts[i] < arg
                counts[i] += 1
                kept << v
              end
              done = true if counts[i] >= arg
            when :drop
              if counts[i] < arg
                counts[i] += 1
              else
                kept << v
              end
            when :take_while
              if counts[i] == 0 && blk.call(v)
                kept << v
              else
                counts[i] = 1
                done = true
              end
            when :drop_while
              counts[i] = 1 if counts[i] == 0 && !blk.call(v)
              kept << v if counts[i] == 1
            end
          end
          values = kept
          i += 1
        end
        values.each { |v| yield v }
        break if done
      end
      self
    end
  end
end

class Array
  def lazy = Enumerator::Lazy.new(self)
end

class Hash
  def lazy = Enumerator::Lazy.new(to_a)
end

class Range
  def lazy = Enumerator::Lazy.new(self)
end

module Enumerable
  def lazy = Enumerator::Lazy.new(to_a)
end
