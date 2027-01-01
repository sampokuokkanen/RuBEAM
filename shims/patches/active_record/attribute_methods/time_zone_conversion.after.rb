# RuBEAM: a timestamp as a database column holds it ("2026-01-01 03:04:05.123456") becomes its time in the zone at
# once. Rails' way there goes through a delegator twice, and reads what the time is four times: 5 us for each
# timestamp of each record read, where this takes 1. Any other value, type or setting goes Rails' way.
module ActiveRecord
  module AttributeMethods
    module TimeZoneConversion
      class TimeZoneConverter
        alias_method :__rails_deserialize, :deserialize

        def deserialize(value)
          subtype = __getobj__
          if value.instance_of?(::String) && (subtype.instance_of?(ActiveRecord::Type::DateTime) || subtype.instance_of?(ActiveModel::Type::DateTime)) &&
              (time = __native__(:Time, :parse_plain, value, 9)) && subtype.is_utc?
            time = ::Time.__raw(time, nil)
            zone = ::Time.zone
            return zone ? ActiveSupport::TimeWithZone.new(time, zone) : time
          end
          __rails_deserialize(value)
        end
      end
    end
  end
end
