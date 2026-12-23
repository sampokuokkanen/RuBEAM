# Corundum: `record.x = v` for a store accessor changes the Hash it reads from the
# record, which is a copy here: the changed Hash is written back.
module ActiveRecord
  module Store
    private
      def write_store_attribute(store_attribute, key, value)
        accessor = store_accessor_for(store_attribute)
        store = accessor.__writable(public_send(store_attribute))
        key = accessor.__key(key)
        store[key] = value if value != store[key]
        public_send(:"#{store_attribute}=", store)
      end

      class HashAccessor
        def self.__writable(store) = store.nil? ? {} : store
        def self.__key(key) = key
      end

      class StringKeyedHashAccessor < HashAccessor
        def self.__key(key) = key.to_s
      end

      class IndifferentHashAccessor < HashAccessor
        def self.__writable(store) = IndifferentCoder.as_indifferent_hash(store)
      end
  end
end
