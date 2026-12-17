# frozen_string_literal: true

# Corundum: actionview's buffers.rb (MIT) with the buffer's content as iodata
# (Corundum.Native.View): appending nests the content so far in a new list, and
# the page is joined into one string once, when it's read. A buffer is one
# object however many copies refer to it (Corundum::Holder), as helpers swap
# and restore it (`capture`, `with_output_buffer`).

require "active_support/core_ext/string/output_safety"
require "corundum/holder"

module ActionView
  class OutputBuffer # :nodoc:
    include Corundum::Holder

    def initialize(buffer = "")
      @raw_buffer = [String.new(buffer)]
    end

    def raw_string = __native__(:View, :join, @raw_buffer)

    def length = raw_string.length
    def empty? = __native__(:View, :empty, @raw_buffer)
    def blank? = raw_string.blank?
    def encoding = Encoding::UTF_8
    def encode! = self
    def force_encoding(_) = self

    def to_s
      raw_string.html_safe
    end
    alias_method :html_safe, :to_s

    def to_str
      raw_string
    end

    def html_safe?
      true
    end

    def <<(value)
      unless value.nil? || __native__(:View, :out, self, value)
        value = value.to_s
        @raw_buffer = [@raw_buffer, value.html_safe? ? String.new(value) : __native__(:View, :escape, String.new(value))]
      end
      self
    end
    alias :concat :<<
    alias :append= :<<

    def safe_concat(value)
      @raw_buffer = [@raw_buffer, String.new(value.to_s)]
      self
    end
    alias :safe_append= :safe_concat

    def safe_expr_append=(val)
      return self if val.nil?
      @raw_buffer = [@raw_buffer, String.new(val.to_s)]
      self
    end

    def initialize_copy(other)
      @raw_buffer = [other.to_str]
    end

    def capture(*args)
      old_buffer = @raw_buffer
      @raw_buffer = []
      yield(*args)
      raw_string.html_safe
    ensure
      @raw_buffer = old_buffer
    end

    def ==(other)
      other.class == self.class && raw_string == other.to_str
    end

    def raw
      RawOutputBuffer.new(self)
    end

    def raw_buffer = raw_string
    def __append_raw(s) = @raw_buffer = [@raw_buffer, s]
  end

  class RawOutputBuffer # :nodoc:
    def initialize(buffer)
      @buffer = buffer
    end

    def <<(value)
      @buffer.__append_raw(String.new(value.to_s)) unless value.nil?
    end

    def raw
      self
    end
  end

  class StreamingBuffer # :nodoc:
    def initialize(block)
      @block = block
    end

    def <<(value)
      value = value.to_s
      value = ERB::Util.h(value) unless value.html_safe?
      @block.call(value)
    end
    alias :concat  :<<
    alias :append= :<<

    def safe_concat(value)
      @block.call(value.to_s)
    end
    alias :safe_append= :safe_concat

    def capture
      buffer = +""
      old_block, @block = @block, ->(value) { buffer << value }
      yield
      buffer.html_safe
    ensure
      @block = old_block
    end

    def html_safe?
      true
    end

    def html_safe
      self
    end

    def raw
      RawStreamingBuffer.new(self)
    end

    attr_reader :block
  end

  class RawStreamingBuffer # :nodoc:
    def initialize(buffer)
      @buffer = buffer
    end

    def <<(value)
      unless value.nil?
        @buffer.block.call(value.to_s)
      end
    end

    def raw
      self
    end
  end
end
