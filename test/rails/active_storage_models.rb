# ActiveStorage's models: attaching, reading back, replacing and purging files
require "active_record"
require "active_job"
require "action_dispatch"
require "global_id"
require "active_storage"
require "active_storage/attached"
require "active_storage/reflection"
require "active_storage/service/registry"
require "tmpdir"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Base.logger = nil
ActiveJob::Base.logger = Logger.new(nil)
ActiveJob::Base.queue_adapter = :inline
ActiveStorage.logger = Logger.new(nil)
ActiveStorage.verifier = ActiveSupport::MessageVerifier.new("secret")
ActiveStorage.analyze = :lazily
GlobalID.app = "corundum"
SignedGlobalID.verifier = ActiveSupport::MessageVerifier.new("gid")
ActiveRecord::Base.include GlobalID::Identification
ActiveRecord::Base.include ActiveStorage::Attached::Model
ActiveRecord::Base.include ActiveStorage::Reflection::ActiveRecordExtensions
ActiveRecord::Reflection.singleton_class.prepend(ActiveStorage::Reflection::ReflectionExtension)
require "active_storage/record"
module ActiveStorage
  # (the engine's isolate_namespace)
  def self.table_name_prefix = "active_storage_"
  autoload :Attachment, "active_storage/attachment"
  autoload :Filename, "active_storage/filename"
  autoload :BaseJob, "active_storage/base_job"
  autoload :SyncMetadataJob, "active_storage/sync_metadata_job"
  autoload :PurgeJob, "active_storage/purge_job"
  class Blob < Record
    autoload :Analyzable, "active_storage/blob/analyzable"
    autoload :Identifiable, "active_storage/blob/identifiable"
    autoload :Representable, "active_storage/blob/representable"
    autoload :Servable, "active_storage/blob/servable"
  end
end
require "active_storage/blob"

ROOT = Dir.mktmpdir
ActiveStorage::Blob.services = ActiveStorage::Service::Registry.new("disk" => { "service" => "Disk", "root" => ROOT })
ActiveStorage::Blob.service = ActiveStorage::Blob.services.fetch(:disk)

ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:active_storage_blobs) do |t|
    t.string :key, null: false
    t.string :filename, null: false
    t.string :content_type
    t.text :metadata
    t.string :service_name, null: false
    t.bigint :byte_size, null: false
    t.string :checksum
    t.datetime :created_at, null: false
  end
  create_table(:active_storage_attachments) do |t|
    t.string :name, null: false
    t.references :record, null: false, polymorphic: true
    t.references :blob, null: false
    t.datetime :created_at, null: false
  end
  create_table(:users) { |t| t.string :name; t.timestamps }
end

class User < ActiveRecord::Base
  has_one_attached :avatar, service: :disk
  has_many_attached :files, service: :disk
end

blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("hello"), filename: "a.txt")
p blob.content_type, blob.byte_size, blob.checksum, blob.key.size, blob.filename.to_s, blob.download
u = User.create!(name: "ann", avatar: { io: StringIO.new("face"), filename: "f.txt" })
p u.avatar.attached?, u.avatar.filename.to_s, u.avatar.download
v = User.find(u.id)
p v.avatar.attached?, v.avatar.download, v.files.attached?
v.files.attach(io: StringIO.new("one"), filename: "1.txt")
v.files.attach(io: StringIO.new("two"), filename: "2.txt")
p User.find(u.id).files.map { |f| [f.filename.to_s, f.download] }
puts "-- replacing, purging, validating"
old = v.avatar.key
v.avatar.attach(io: StringIO.new("new face"), filename: "g.txt")
w = User.find(u.id)
p w.avatar.filename.to_s, w.avatar.download, ActiveStorage::Blob.service.exist?(old)
w.files.first.purge
p User.find(u.id).files.map { |f| f.filename.to_s }, ActiveStorage::Blob.count, ActiveStorage::Attachment.count
w = User.find(u.id)
w.avatar.purge
p w.avatar.attached?, User.find(u.id).avatar.attached?
w.avatar = nil
w.save!
x = User.new(name: "bob")
x.avatar.attach(io: StringIO.new("later"), filename: "h.txt")
p x.persisted?, x.avatar.attached?, x.avatar.persisted?
x.save!
p User.find(x.id).avatar.download
p User.with_attached_avatar.map { |r| [r.name, r.avatar.attached?] }
s = blob.signed_id
p ActiveStorage::Blob.find_signed(s) == blob, ActiveStorage::Blob.find_signed("nope")
User.create!(name: "cy", avatar: s)
p User.last.avatar.download, ActiveStorage::Blob.unattached.count
x.destroy!
p ActiveStorage::Blob.count, User.reflect_on_all_attachments.map(&:name)
blob.open { |f| p f.read, File.extname(f.path) }
png = "\x89PNG\r\n\x1A\n".b + "rest"
p ActiveStorage::Blob.create_and_upload!(io: StringIO.new(png), filename: "a.bin").content_type
FileUtils.remove_entry(ROOT)
