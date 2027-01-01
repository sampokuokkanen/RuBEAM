# Hashie's Mash and OmniAuth's AuthHash, and Geocoder's models with its test lookup
# needs the gem omniauth 2.4.2
# needs the gem hashie 5.2.0
# needs the gem rack-protection 4.2.2
# needs the gem geocoder 1.8.7
require "active_record"
require "omniauth"
require "hashie"
require "geocoder"
require "geocoder/railtie" if defined?(Rails)

m = Hashie::Mash.new(name: "Ann", at: { city: "Oslo", tags: [{ id: 1 }] })
p m.name, m.at.city, m[:at]["tags"][0].id, m.missing, m.name?, m.missing?, m.to_h
m.email = "a@example.org"
m.at.postcode = "0150"
p m.email, m["at"].postcode, m.key?(:email), m.dig(:at, :city), m.merge(name: "Bo").name, m.name
auth = OmniAuth::AuthHash.new(provider: "github", uid: "1", info: { nickname: "ann", email: "a@example.org" })
p auth.valid?, auth.info.name, auth.info.valid?, auth.provider, auth.info.class, OmniAuth::AuthHash.new(uid: "1").valid?

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:places) { |t| t.string :address; t.float :latitude; t.float :longitude }
end
Geocoder.configure(lookup: :test, units: :km)
Geocoder::Lookup::Test.add_stub("Oslo", [{ "coordinates" => [59.9, 10.7], "address" => "Oslo, Norway", "country" => "Norway" }])
Geocoder::Lookup::Test.add_stub("Bergen", [{ "coordinates" => [60.4, 5.3], "address" => "Bergen, Norway", "country" => "Norway" }])
Geocoder::Lookup::Test.add_stub("Nowhere", [])

class Place < ActiveRecord::Base
  extend Geocoder::Model::ActiveRecord
  geocoded_by :address
  after_validation :geocode, if: :address_changed?
end
oslo, bergen, lost = %w[Oslo Bergen Nowhere].map { |a| Place.create!(address: a) }
p oslo.to_coordinates, lost.geocoded?, oslo.distance_to(bergen).round(1), Place.geocoded.count, Place.not_geocoded.pluck(:address)
p Geocoder.search("Oslo").first.country, Geocoder.coordinates("Bergen"), Geocoder::Calculations.distance_between([0, 0], [0, 1]).round(2)
bergen.update!(address: "Oslo")
p bergen.to_coordinates, Place.find(bergen.id).latitude
