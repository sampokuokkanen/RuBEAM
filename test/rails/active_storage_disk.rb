# ActiveStorage's disk service, and content types by marcel
require "active_record"
require "active_job"
require "active_storage"
require "active_storage/service/disk_service"
root = "/tmp/corundum_active_storage_#{Process.pid}"
s = ActiveStorage::Service::DiskService.new(root: root)
s.upload("abcdef", StringIO.new("hello"), checksum: OpenSSL::Digest::MD5.base64digest("hello"))
p s.download("abcdef"), s.exist?("abcdef"), s.download_chunk("abcdef", 1..3)
p s.path_for("abcdef").delete_prefix(root)
begin
  s.upload("bad", StringIO.new("hello"), checksum: "nope")
rescue ActiveStorage::IntegrityError => e
  p e.class, s.exist?("bad")
end
s.delete("abcdef")
p s.exist?("abcdef")
begin
  s.download("abcdef")
rescue ActiveStorage::FileNotFoundError => e
  p e.class
end
p Marcel::MimeType.for(name: "a.png"), Marcel::MimeType.for(StringIO.new("GIF89a"), name: "x")
