# RuBEAM: a list of parts is one object for the message, its body and its
# attachments. It wraps an Array, which Delegator would hold a second copy of:
# here there's only @parts, and what changes an Array changes that one.
require "rubeam/holder"

module Mail
  class PartsList
    include RuBEAM::Holder

    def __getobj__ = @parts
    def __setobj__(parts)
      @parts = parts
    end

    def <<(part)
      @parts << part
      self
    end

    def push(*parts)
      @parts.concat(parts)
      self
    end
    alias_method :append, :push

    def unshift(*parts)
      @parts = parts + @parts
      self
    end
    alias_method :prepend, :unshift

    def concat(*lists)
      lists.each { |list| @parts.concat(list.to_a) }
      self
    end

    def []=(index, part)
      @parts[index] = part
    end

    def pop = @parts.pop
    def shift = @parts.shift
    def delete_at(index) = @parts.delete_at(index)

    def insert(index, *parts)
      @parts.insert(index, *parts)
      self
    end

    def clear
      @parts = []
      self
    end

    def replace(parts)
      @parts = parts.to_a
      self
    end

    def delete(part)
      found = @parts.include?(part)
      @parts = @parts.reject { |p| p == part }
      found ? part : nil
    end

    def delete_if(&block)
      @parts = @parts.reject(&block)
      self
    end

    def reject!(&block)
      size = @parts.size
      delete_if(&block)
      size == @parts.size ? nil : self
    end

    def select!(&block)
      size = @parts.size
      @parts = @parts.select(&block)
      size == @parts.size ? nil : self
    end

    def keep_if(&block)
      select!(&block)
      self
    end

    # `mail.attachments["a.txt"] = "…"` adds to this list, not to a copy of its Array
    def attachments = Mail::AttachmentsList.new(self)
  end
end
