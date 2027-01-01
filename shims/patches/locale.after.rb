# rubeam: every file is loaded when the program is compiled, so the driver (`require "locale/driver/#{name}"`
# as the program runs) is one of those that are there: the environment's locale, or a request's.
require "locale/driver/posix"
require "locale/driver/cgi"

module Locale
  module_function

  def require_driver(name) # :nodoc:
    unless Driver::MODULES.key?(name.to_sym)
      raise NotImplementedError, "Locale's driver #{name.inspect}: RuBEAM has :posix and :cgi"
    end
    @@driver_name = name.to_sym
  end

  # A new default clears what each thread has worked out (Thread.list, which isn't there): here
  # each thread does it itself, once it asks again.
  @@cleared = 0

  def set_default(tag)
    clear_all
    @@default_tag = create_language_tag(tag)
    self
  end

  def clear_all
    @@cleared += 1
    self
  end

  def __cleared # :nodoc:
    return if Thread.current[:locale_cleared] == @@cleared
    Thread.current[:locale_cleared] = @@cleared
    Thread.current[:current_languages] = nil
    Thread.current[:candidates_caches] = nil
  end

  def set_current(*tags)
    __cleared
    languages = nil
    if tags[0]
      languages = Locale::TagList.new
      tags.each { |tag| Locale::TagList === tag ? languages.concat(tag) : languages << create_language_tag(tag) }
    end
    Thread.current[:current_languages] = languages
    Thread.current[:candidates_caches] = nil
    self
  end

  def current
    __cleared
    Thread.current[:current_languages] ||= driver_module.locales || Locale::TagList.new([default])
  end

  def candidates(options = {})
    opts = { supported_language_tags: nil, current: current, type: :common }.merge(options)
    caches = Thread.current[:candidates_caches] || {}
    caches[opts] || collect_candidates(opts[:type], opts[:current], opts[:supported_language_tags]).tap do |found|
      Thread.current[:candidates_caches] = caches.merge(opts => found)
    end
  end
end
