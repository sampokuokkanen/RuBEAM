require "zeitwerk"
loader = Zeitwerk::Loader.for_gem(warn_on_extra_files: false)
loader.inflector.inflect("html_page" => "HTMLPage")
loader.ignore("#{__dir__}/shelf_gem/ignored.rb")
loader.setup

module ShelfGem
  DEFAULT = Pools::Small.new(3)
  def self.page = HTMLPage.new.to_s

  # (another loader, and a method nobody calls)
  def self.unused(other) = other.inflector.inflect("html_page" => "OtherPage")
end
