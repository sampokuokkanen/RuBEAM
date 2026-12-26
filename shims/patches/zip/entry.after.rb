# (see dirtyable: `mark_dirty :comment=, …` written out)
module Zip
  class Entry
    def comment=(value)
      @dirty = true
      @comment = value
    end

    def compressed_size=(value)
      @dirty = true
      @compressed_size = value
    end

    def external_file_attributes=(value)
      @dirty = true
      @external_file_attributes = value
    end

    def fstype=(value)
      @dirty = true
      @fstype = value
    end

    def gp_flags=(value)
      @dirty = true
      @gp_flags = value
    end

    def name=(value)
      @dirty = true
      @name = value
    end

    def size=(value)
      @dirty = true
      @size = value
    end

    def unix_gid=(value)
      @dirty = true
      @unix_gid = value
    end

    def unix_perms=(value)
      @dirty = true
      @unix_perms = value
    end

    def unix_uid=(value)
      @dirty = true
      @unix_uid = value
    end
  end
end
