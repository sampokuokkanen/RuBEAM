# RbConfig: the build configuration of the Ruby that Corundum mirrors (4.0).
module RbConfig
  TOPDIR = nil
  CONFIG = {
    "MAJOR" => "4", "MINOR" => "0", "TEENY" => "0", "PATCHLEVEL" => "0",
    "ruby_version" => "4.0.0", "RUBY_PROGRAM_VERSION" => "4.0.0",
    "RUBY_BASE_NAME" => "ruby", "ruby_install_name" => "ruby", "RUBY_INSTALL_NAME" => "ruby",
    "UNICODE_VERSION" => "17.0.0", "UNICODE_EMOJI_VERSION" => "17.0",
    "EXEEXT" => "", "DLEXT" => "bundle", "SOEXT" => "dylib", "LIBEXT" => "a", "OBJEXT" => "o",
    "host_os" => "beam", "target_os" => "beam", "host_cpu" => "beam", "arch" => "beam",
    "bindir" => "", "libdir" => "", "rubylibdir" => "", "sitelibdir" => "", "datadir" => ""
  }
  MAKEFILE_CONFIG = CONFIG

  def self.ruby = "ruby"
end
