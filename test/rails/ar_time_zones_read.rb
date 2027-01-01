# Timestamps read from the database: in a zone, in none, and those that aren't plain UTC times
require "active_record"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:visits) { |t| t.datetime :at; t.datetime :exact, precision: 6; t.time :hour; t.date :day; t.datetime :other }
end
ActiveRecord.time_zone_aware_types = [:datetime, :time] if ActiveRecord.respond_to?(:time_zone_aware_types=)
ActiveRecord::Base.time_zone_aware_attributes = true
class Shifted < ActiveRecord::Type::DateTime
  def deserialize(value) = super&.+(3600)
end
Time.zone = "Tokyo"
class Visit < ActiveRecord::Base
  attribute :other, Shifted.new
end
Visit.create!(at: Time.utc(2026, 1, 2, 23, 4, 5), exact: Time.utc(2026, 7, 2, 3, 4, 5, 123456), hour: "10:20", day: "2026-01-02", other: Time.utc(2026, 1, 1))
def show(v)
  [v.at, v.exact, v.hour, v.day, v.other].each { |x| puts "#{x.class} #{x.inspect}" }
end
show(Visit.first)
Time.zone = "America/New_York"
v = Visit.first
show(v)
p v.at.zone, v.at.utc, v.exact.usec, v.exact.to_f, v.at == Time.utc(2026, 1, 2, 23, 4, 5), v.changed?, v.at.frozen?, v.at_before_type_cast
v.at += 60
p v.changes, v.save!, Visit.first.at, Visit.pluck(:at, :exact)
Time.zone = nil
Time.zone_default = nil
show(Visit.first)
db = Visit.lease_connection
Time.zone = "Tokyo"
["2026-01-02T03:04:05", "2026-01-02 03:04:05.5", "2026-01-02 03:04:05.123456789", "2026-01-02 03:04:05+02:00", "2026-01-02", "0000-00-00 00:00:00", "2026-02-30 01:02:03", "2026-13-01 00:00:00", "nonsense", "", 5].each do |text|
  db.execute("UPDATE visits SET at = #{db.quote(text)}")
  puts "#{text.inspect} #{(Visit.first.at.inspect rescue "error")}"
end
Visit.update_all(at: nil)
p Visit.first.at
ActiveRecord.default_timezone = :local
db.execute("UPDATE visits SET at = '2026-01-02 03:04:05'")
p Visit.first.at == Time.local(2026, 1, 2, 3, 4, 5), Visit.first.at.time_zone.name
