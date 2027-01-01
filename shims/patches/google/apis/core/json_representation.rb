# Copyright 2020 Google LLC
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

require 'json'
require 'base64'
require 'date'

module Google
  module Apis
    module Core
      # RuBEAM: written without the representable gem, which makes a class or module of what it's told
      # while the program runs. A representer holds its properties, reads and writes them for an object,
      # and gives the object back, as it's a value here.
      class JsonRepresentation
        Property = Struct.new(:kind, :name, :as, :type, :decorator, :base64, :numeric)

        class << self
          def properties
            inherited = superclass.respond_to?(:properties) ? superclass.properties : {}
            inherited.merge(@properties || {})
          end

          def property(name, options = {}) = add_property(:property, name, options)
          def collection(name, options = {}) = add_property(:collection, name, options)

          def hash(name = nil, options = nil)
            return super() unless name # Allow Object.hash
            add_property(:hash, name, options)
          end

          private

          def add_property(kind, name, options)
            unknown = options.keys - %i[as class decorator type base64 numeric_string]
            raise NotImplementedError, "RuBEAM's JsonRepresentation has no #{unknown.join(", ")}: add it in shims/patches/google/apis/core/json_representation.rb" if unknown.any?

            property = Property.new(kind, name.to_sym, (options[:as] || name).to_s, options[:type] || options[:class],
                                    options[:decorator], options[:base64], options[:numeric_string])
            @properties = (@properties || {}).merge(name.to_sym => property)
          end
        end

        attr_reader :represented

        def initialize(represented)
          @represented = represented
        end

        def to_json(options = nil) = JSON.generate(to_hash(options))

        def to_hash(options = nil)
          skip = options.is_a?(Hash) && options.dig(:user_options, :skip_undefined)
          object = @represented
          out = {}
          self.class.properties.each_value do |property|
            name = property.name
            if object.is_a?(::Hash)
              next if skip && !object.key?(name)
              value = object[name]
            else
              ivar = :"@#{name}"
              next if skip && !object.instance_variable_defined?(ivar)
              value = object.instance_variable_get(ivar)
            end
            out[property.as] = items(property, value) { |item| render(property, item, options) }
          end
          out
        end

        def from_json(json, options = nil) = from_hash(JSON.parse(json), options)

        def from_hash(hash, options = nil)
          object = @represented
          self.class.properties.each_value do |property|
            next unless hash.key?(property.as)
            value = items(property, hash[property.as]) { |item| parse(property, item) }
            if object.is_a?(::Hash)
              object[property.name] = value
            else
              object.public_send(:"#{property.name}=", value)
            end
          end
          @represented = object
        end

        private

        def items(property, value)
          return value if value.nil?

          case property.kind
          when :collection then value.map { |item| yield item }
          when :hash then value.to_h { |key, item| [key.to_s, yield(item)] }
          else yield value
          end
        end

        def render(property, value, options)
          if value.nil? then nil
          elsif property.decorator then property.decorator.new(value).to_hash(options)
          elsif property.base64 then Base64.urlsafe_encode64(value)
          elsif property.type == DateTime then value.is_a?(DateTime) ? value.rfc3339(3) : value.to_s
          elsif property.numeric || property.type == Date then value.to_s
          else value
          end
        end

        def parse(property, value)
          if value.nil? then nil
          elsif property.decorator then property.decorator.new(property.type.new).from_hash(value)
          elsif property.base64 then Base64.urlsafe_decode64(value)
          elsif property.numeric then value.to_i
          elsif property.type == DateTime then DateTime.parse(value)
          elsif property.type == Date then Date.parse(value)
          else value
          end
        end
      end

      module JsonObjectSupport
        def self.included(base)
          base.extend(ClassMethods)
        end

        module ClassMethods
          def from_json(json)
            representation = self.const_get(:Representation)
            representation.new(self.new).from_json(json, unwrap: self)
          end
        end

        def to_json(*a)
          representation = self.class.const_get(:Representation)
          representation.new(self).to_hash(user_options: { skip_undefined: true }).to_json(*a)
        end
      end
    end
  end
end
