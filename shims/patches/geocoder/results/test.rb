# RuBEAM: the attributes every result has are methods written here, which Geocoder defines over the
# superclass's in a loop. One of the test's own is defined when a result has it.
require 'geocoder/results/base'

module Geocoder
  module Result
    class Test < Base
      def self.add_result_attribute(attr)
        return if method_defined?(attr)

        define_method(attr) do
          @data[attr.to_s] || @data[attr.to_sym]
        end
      end

      def coordinates = @data["coordinates"] || @data[:coordinates]
      def neighborhood = @data["neighborhood"] || @data[:neighborhood]
      def city = @data["city"] || @data[:city]
      def state = @data["state"] || @data[:state]
      def state_code = @data["state_code"] || @data[:state_code]
      def sub_state = @data["sub_state"] || @data[:sub_state]
      def sub_state_code = @data["sub_state_code"] || @data[:sub_state_code]
      def province = @data["province"] || @data[:province]
      def province_code = @data["province_code"] || @data[:province_code]
      def postal_code = @data["postal_code"] || @data[:postal_code]
      def country = @data["country"] || @data[:country]
      def country_code = @data["country_code"] || @data[:country_code]
      def address = @data["address"] || @data[:address]
      def street_address = @data["street_address"] || @data[:street_address]
      def street_number = @data["street_number"] || @data[:street_number]
      def route = @data["route"] || @data[:route]
      def geometry = @data["geometry"] || @data[:geometry]

      def initialize(data)
        data.each_key do |attr|
          Test.add_result_attribute(attr)
        end

        super
      end
    end
  end
end
