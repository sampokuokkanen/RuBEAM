# Corundum: in Ruby the tracker and the record hold the same attributes, so a
# tracker made by an early `changed?` sees what's assigned later. Here it held a
# copy: what was assigned after it was left out of `changes`, and of the SQL of
# `save`. So the tracker is made from the attributes as they are at each use, and
# only what it knows itself, the forced changes, is kept in the record (without
# the attributes: a tracker of `self` kept in self would hold every earlier one).
module ActiveModel
  class AttributeMutationTracker
    def __tracking(attributes)
      @attributes = attributes
      self
    end
  end

  module Dirty
    def changes_applied
      @mutations_before_last_save = nil
      tracker = mutations_from_database
      tracker.finalize_changes unless defined?(@attributes)
      @mutations_before_last_save = tracker
      forget_attribute_assignments
      @mutations_from_database = nil
    end
  end

  module Dirty
    private

    def mutations_from_database
      kept = @mutations_from_database

      if defined?(@attributes)
        kept ? kept.__tracking(@attributes) : ActiveModel::AttributeMutationTracker.new(@attributes)
      else
        kept ? kept.__tracking(self) : ActiveModel::ForcedMutationTracker.new(self)
      end
    end

    def forget_attribute_assignments
      @attributes = @attributes.__forget_assignments if defined?(@attributes)
    end

    def clear_attribute_change(attr_name)
      attr_name = attr_name.to_s
      tracker = mutations_from_database
      tracker.forget_change(attr_name)
      @attributes[attr_name] = @attributes[attr_name].forgetting_assignment if defined?(@attributes)
      @mutations_from_database = tracker.__tracking(nil)
    end

    def attribute_will_change!(attr_name)
      tracker = mutations_from_database
      tracker.force_change(attr_name.to_s)
      @mutations_from_database = tracker.__tracking(nil)
    end
  end
end
