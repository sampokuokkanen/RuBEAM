# gem: rouge 4
# RuBEAM: the files are required, so they're compiled with the program (Rouge `load`s them by
# computed paths). A lexer that needs another says `load_lexer`, which the loader follows.
# Two lexers are left out, so Rouge says they're unknown: Isabelle's and Wollok's `def` a method
# inside a state's block, which can't be compiled.
# -*- coding: utf-8 -*- #
# frozen_string_literal: true

# stdlib
require 'pathname'

# The containing module for Rouge
module Rouge
  # cache value in a constant since `__dir__` allocates a new string
  # on every call.
  LIB_DIR = __dir__.freeze

  class << self
    # Highlight some text with a given lexer and formatter.
    #
    # @example
    #   Rouge.highlight('@foo = 1', 'ruby', 'html')
    #   Rouge.highlight('var foo = 1;', 'js', 'terminal256')
    #
    #   # streaming - chunks become available as they are lexed
    #   Rouge.highlight(large_string, 'ruby', 'html') do |chunk|
    #     $stdout.print chunk
    #   end
    def highlight(text, lexer, formatter, &b)
      lexer = Lexer.find(lexer) unless lexer.respond_to? :lex
      raise "unknown lexer #{lexer}" unless lexer

      formatter = Formatter.find(formatter) unless formatter.respond_to? :format
      raise "unknown formatter #{formatter}" unless formatter

      formatter.format(lexer.lex(text), &b)
    end
  end
end

require 'rouge/version'
require 'rouge/util'
require 'rouge/text_analyzer'
require 'rouge/token'
require 'rouge/lexer'
require 'rouge/regex_lexer'
require 'rouge/template_lexer'
Dir.glob("#{__dir__}/rouge/lexers/{[0-9a-hj-vx-z]*,i[a-rt-z]*,is[b-z]*,w[a-np-z]*}.rb").sort.each { |f| require f }
require 'rouge/guesser'
require 'rouge/guessers/util'
require 'rouge/guessers/glob_mapping'
require 'rouge/guessers/modeline'
require 'rouge/guessers/filename'
require 'rouge/guessers/mimetype'
require 'rouge/guessers/source'
require 'rouge/guessers/disambiguation'
require 'rouge/formatter'
require 'rouge/formatters/html'
require 'rouge/formatters/html_table'
require 'rouge/formatters/html_pygments'
require 'rouge/formatters/html_legacy'
require 'rouge/formatters/html_linewise'
require 'rouge/formatters/html_line_highlighter'
require 'rouge/formatters/html_line_table'
require 'rouge/formatters/html_inline'
require 'rouge/formatters/terminal256'
require 'rouge/formatters/terminal_truecolor'
require 'rouge/formatters/tex'
require 'rouge/formatters/null'
require 'rouge/theme'
require 'rouge/tex_theme_renderer'
require 'rouge/themes/thankful_eyes'
require 'rouge/themes/colorful'
require 'rouge/themes/base16'
require 'rouge/themes/github'
require 'rouge/themes/igor_pro'
require 'rouge/themes/monokai'
require 'rouge/themes/molokai'
require 'rouge/themes/monokai_sublime'
require 'rouge/themes/gruvbox'
require 'rouge/themes/tulip'
require 'rouge/themes/pastie'
require 'rouge/themes/bw'
require 'rouge/themes/magritte'
