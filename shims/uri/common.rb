# The uri shim is one file (shims/uri.rb); `require "uri/common"` (ActiveSupport's
# FileStore) means it, not the uri gem's file, whose regexps it can't compile.
require "uri"
