# (see dirtyable: `mark_dirty :<<, :comment=, :delete` written out)
module Zip
  class CentralDirectory
    def <<(entry)
      @dirty = true
      @entry_set << entry
    end

    def comment=(value)
      @dirty = true
      @comment = value
    end

    def delete(entry)
      @dirty = true
      @entry_set.delete(entry)
    end
  end
end
