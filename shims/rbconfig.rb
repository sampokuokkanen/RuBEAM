# RbConfig: the build configuration of the Ruby that RuBEAM mirrors (4.1).
module RbConfig
  # (the system's name, as gems ask for it to choose a program to open, or a path)
  HOST_OS = __native__(:Thread, :host_os)
  TOPDIR = nil
  CONFIG = {
    "MAJOR" => "4", "MINOR" => "1", "TEENY" => "0", "PATCHLEVEL" => "0",
    "ruby_version" => "4.1.0", "RUBY_PROGRAM_VERSION" => "4.1.0",
    "RUBY_BASE_NAME" => "ruby", "ruby_install_name" => "ruby", "RUBY_INSTALL_NAME" => "ruby",
    "UNICODE_VERSION" => "18.0.0", "UNICODE_EMOJI_VERSION" => "18.0",
    "EXEEXT" => "", "DLEXT" => "bundle", "SOEXT" => "dylib", "LIBEXT" => "a", "OBJEXT" => "o",
    "host_os" => HOST_OS, "target_os" => HOST_OS, "host_cpu" => "beam", "arch" => "beam",
    "prefix" => "/usr/local", "bindir" => "", "libdir" => "", "rubylibdir" => "", "rubyarchdir" => "", "sitelibdir" => "", "datadir" => ""
  }
  MAKEFILE_CONFIG = CONFIG

  def self.ruby = "ruby"
end
