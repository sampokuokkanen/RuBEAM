# RuBEAM: `geocoded_by` includes the module by its name, which the compiler does in the model (RuBEAM.Lower, mixing). The
# gem looks it up by the name of the ORM.
require 'geocoder/stores/active_record'

module Geocoder
  module Model
    module ActiveRecord
      def geocoded_by(address_attr, options = {}, &block)
        include Geocoder::Store::ActiveRecord
        geocoder_init(
          geocode: true, user_address: address_attr,
          latitude: options[:latitude] || :latitude, longitude: options[:longitude] || :longitude,
          geocode_block: block, **__geocoder_given(options)
        )
      end

      def reverse_geocoded_by(latitude_attr, longitude_attr, options = {}, &block)
        include Geocoder::Store::ActiveRecord
        geocoder_init(
          reverse_geocode: true, fetched_address: options[:address] || :address,
          latitude: latitude_attr, longitude: longitude_attr,
          reverse_block: block, **__geocoder_given(options)
        )
      end

      private
        def __geocoder_given(options)
          { units: options[:units], method: options[:method], lookup: options[:lookup], language: options[:language], params: options[:params] }
        end

        def geocoder_init(options)
          @geocoder_options = (defined?(@geocoder_options) ? @geocoder_options : {}).merge(options)
        end
    end
  end
end
