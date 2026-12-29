
# RuBEAM: shared, changing state behind a handle (see RuBEAM::Holder).
# `create_table { |t| t.string :name }` fills in the builder it's handed.
require "rubeam/holder"

module ActiveRecord
  module ConnectionAdapters
    class TableDefinition
      include RuBEAM::Holder
    end
    class AlterTable
      include RuBEAM::Holder
    end

    # (for a migration written for Rails 7.1 to 8.0: migration.after.rb)
    class Table
      def before_rails_8_1
        @before_rails_8_1 = true
        self
      end

      def remove_foreign_key(*args, **options)
        options[:_skip_column_match] = true if @before_rails_8_1
        raise_on_if_exist_options(options)
        @base.remove_foreign_key(name, *args, **options)
      end
    end
  end
end
