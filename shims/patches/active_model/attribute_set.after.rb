# RuBEAM: which attributes may have changed, and forgetting the changes,
# without making an Attribute for each column. Rails makes them all, once, and
# keeps them in the object the record and its tracker share. Here the tracker's
# are copies, so a save made them again for each question it asked: a third of
# its time with six columns. A column of the row that was neither read nor
# assigned is as it was loaded.
module ActiveModel
  class AttributeSet
    def __forget_assignments = map(&:forgetting_assignment)
  end

  class ReindexedAttributeSet
    def __forget_assignments = self.class.new(@shared.__forget_assignments, @own.__forget_assignments)

    # (`set_for(name).write_from_user(…)` writes to a copy of the set: becomes! lost
    # the new type)
    def []=(name, attribute)
      if shared?(name) then @shared[name] = attribute else @own[name] = attribute end
    end

    def write_from_database(name, value)
      if shared?(name) then @shared.write_from_database(name, value) else @own.write_from_database(name, value) end
    end

    def write_from_user(name, value)
      raise FrozenError, "can't modify frozen attributes" if frozen?
      if shared?(name) then @shared.write_from_user(name, value) else @own.write_from_user(name, value) end
    end

    def write_cast_value(name, value)
      if shared?(name) then @shared.write_cast_value(name, value) else @own.write_cast_value(name, value) end
    end

    def reset(name)
      if shared?(name) then @shared.reset(name) else @own.reset(name) end
    end
  end

  class LazyIndexedAttributeSet
    # The names to ask about: what `keys` has, less the columns still as loaded
    def __touched_names(forced)
      attrs = @attributes
      names = []
      # (each_key: the indexes of a query with columns of its own have no each_pair)
      indexes.each_key do |name|
        index = indexes[name]
        if attrs && (attribute = attrs[index])
          names << name if attribute.initialized?
        elsif !IndexedRow.key_at?(@row, index)
          # (an attribute of the model's own, with its default)
          names << name if attribute_at(name, index).initialized?
        elsif !UNCAST.equal?(@casted_values.fetch(index, UNCAST)) || forced&.include?(name)
          names << name
        end
      end
      names
    end

    def __forget_assignments
      unless @materialized
        # (their defaults count as assigned, until now)
        indexes.each_key { |name| self[name] unless IndexedRow.key_at?(@row, indexes[name]) }
      end
      dup.__forget_touched
    end

    protected
      def __forget_touched
        row = @row
        # what was read is found in the row again
        @casted_values = Array.new(row.size, UNCAST)
        @attributes = @attributes&.each_with_index&.map do |attribute, index|
          attribute.forgetting_assignment if attribute
        end
        self
      end
  end
end
