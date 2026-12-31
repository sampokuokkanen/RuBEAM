# An autoload of a constant that's there already isn't one: its file is loaded where it's required
require_relative "autoload_defined/words"
require_relative "autoload_defined/app"
p App.told, Words.all, App::VERSION
require_relative "autoload_defined/declared"
p Pair.new(1, 2).respond_to?(:from_the_file)
