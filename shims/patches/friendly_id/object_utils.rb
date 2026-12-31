# rubeam: friendly_id/object_utils.rb. The classes include the module in their bodies: `klass.send(:include, M)`
# with a class that's only known at run time comes too late for compiled classes.
module FriendlyId
  UNFRIENDLY_CLASSES = [Array, FalseClass, Hash, NilClass, Numeric, Symbol, TrueClass]

  module ObjectUtils
    # Is the object a friendly id (true), a number (false), or can't it tell (nil)?
    def friendly_id?
      true if respond_to?(:to_i) && to_i.to_s != to_s
    end

    def unfriendly_id?
      val = friendly_id?
      !val unless val.nil?
    end
  end

  module UnfriendlyUtils
    def friendly_id? = false
    def unfriendly_id? = true
  end

  def self.mark_as_unfriendly(klass)
    return if klass.include?(UnfriendlyUtils)
    raise NotImplementedError, "FriendlyId.mark_as_unfriendly(#{klass}): write `include FriendlyId::UnfriendlyUtils` in the class's body instead"
  end
end

class Object
  include FriendlyId::ObjectUtils
end

class Array
  include FriendlyId::UnfriendlyUtils
end

class FalseClass
  include FriendlyId::UnfriendlyUtils
end

class Hash
  include FriendlyId::UnfriendlyUtils
end

class NilClass
  include FriendlyId::UnfriendlyUtils
end

class Numeric
  include FriendlyId::UnfriendlyUtils
end

class Symbol
  include FriendlyId::UnfriendlyUtils
end

class TrueClass
  include FriendlyId::UnfriendlyUtils
end

ActiveSupport.on_load(:active_record) { include FriendlyId::UnfriendlyUtils }
