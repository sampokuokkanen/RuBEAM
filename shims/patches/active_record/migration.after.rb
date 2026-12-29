# RuBEAM: a migration, or a db/schema.rb, written for an older Rails gives each table's
# definition (`t`) that version's methods, by prepending modules to that one object. An
# object can't be given methods here. Those of 8.0, also for 7.1 and 7.2, are one option
# of remove_foreign_key, which `t` adds itself (Table in schema_definitions.after.rb).
module ActiveRecord
  class Migration
    class Current
      # (before it has changed anything)
      def exec_migration(conn, direction)
        if self.class <= Compatibility::V7_0
          raise NotImplementedError, "a migration written for Rails 7.0 or older (#{self.class}) isn't supported by RuBEAM: " \
            "run it with CRuby, or write it for ActiveRecord::Migration[7.1] or later"
        end

        super
      end

      def compatible_table_definition(t)
        t = t.before_rails_8_1 if self.class <= Compatibility::V8_0 && t.is_a?(ConnectionAdapters::Table)
        t
      end
    end
  end
end
