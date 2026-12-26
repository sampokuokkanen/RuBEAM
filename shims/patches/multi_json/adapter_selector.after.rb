# The adapter's file is required by name when it's first used, and every file is
# loaded when the program is compiled here: the one for the json gem, which is the
# adapter without Oj or Yajl (C extensions, that can't be loaded).
require "multi_json/adapters/json_gem"
