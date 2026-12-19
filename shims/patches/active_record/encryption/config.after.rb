# Corundum: Config defines these with define_method over its attr_accessor
# readers, which are compiled; methods made at run time can't replace those, so
# a missing credential read as nil instead of raising. The same methods, written
# out.
module ActiveRecord
  module Encryption
    class Config
      def has_key_derivation_salt? = @key_derivation_salt.presence
      def has_primary_key? = @primary_key.presence
      def has_deterministic_key? = @deterministic_key.presence

      def key_derivation_salt
        has_key_derivation_salt? or
          raise Errors::Configuration, "Missing Active Record encryption credential: active_record_encryption.key_derivation_salt"
      end

      def primary_key
        has_primary_key? or
          raise Errors::Configuration, "Missing Active Record encryption credential: active_record_encryption.primary_key"
      end

      def deterministic_key
        has_deterministic_key? or
          raise Errors::Configuration, "Missing Active Record encryption credential: active_record_encryption.deterministic_key"
      end
    end
  end
end
