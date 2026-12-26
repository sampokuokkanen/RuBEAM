# Rails requires image_processing/vips in an `if` that asks whether the ruby-vips
# gem is there. Files are loaded as the program compiles, before that's known;
# here the answer is always yes (shims/vips.rb), so nothing is asked.
require "active_storage"
require "vips"

begin
  # it calls Vips.block_untrusted(true) as it loads: before the line below, and
  # before an application's initializers choose for themselves
  require "image_processing/vips"
rescue LoadError
  # only variants need it, not measuring an image
end

module ActiveStorage
  VIPS_AVAILABLE = true # :nodoc:
  VIPS_UNSECURABLE = false # :nodoc:
  ::Vips.block_untrusted(true)

  def self.require_securable_vips!; end # :nodoc:
end
