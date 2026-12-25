# Corundum: the values a statement is given are mostly these, which Rails finds
# at the end of a row of class checks (3 µs each, and 8 more to write a time).
module ActiveRecord
  module ConnectionAdapters
    module SQLite3
      module Quoting
        alias_method :__rails_type_cast, :type_cast

        def type_cast(value)
          case value
          when Integer, nil then value
          when ::String
            value.instance_of?(::String) && value.encoding == Encoding::UTF_8 ? value : __rails_type_cast(value)
          else
            value.instance_of?(::Time) ? quoted_date(value) : __rails_type_cast(value)
          end
        end

        def quoted_date(value)
          if value.instance_of?(::Time) && default_timezone == :utc && ActiveSupport::TimeFormats.lookup(:db) == "%Y-%m-%d %H:%M:%S"
            __native__(:Time, :db, value.__ns)
          else
            super
          end
        end
      end
    end
  end
end
