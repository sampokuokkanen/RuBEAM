# RuBEAM: each token is a class written here, where Rouge makes them as it's loaded (`token :Text, ''`
# is a Class.new). What a class keeps is set by its own methods: the Hash a reader returns is a copy.
# frozen_string_literal: true

module Rouge
  class Token
    class << self
      attr_reader :name
      attr_reader :parent
      attr_reader :shortname

      def cache = @cache || {}

      def sub_tokens = @sub_tokens || {}

      def [](qualname)
        return qualname unless qualname.is_a? ::String

        Token.cache[qualname]
      end

      def inspect
        "<Token #{qualname}>"
      end

      def matches?(other)
        other.token_chain.include? self
      end

      def token_chain
        @token_chain ||= ancestors.take_while { |x| x != Token }.reverse
      end

      def qualname
        @qualname ||= token_chain.map(&:name).join('.')
      end

      def token!(name, shortname)
        @parent = superclass
        @name = name
        @shortname = shortname
        Token.cached!(self)
        superclass.sub_token!(self)
      end

      def cached!(tok) = @cache = cache.merge(tok.qualname => tok)
      def sub_token!(tok) = @sub_tokens = sub_tokens.merge(tok.name => tok)

      def token(name, _shortname)
        raise NotImplementedError, "Rouge's token(:#{name}) makes a class while the program runs, which RuBEAM can't: write `class #{name} < #{self}; token! :#{name}, \"…\"; end`"
      end

      def each_token(&b)
        Token.cache.each do |(_, t)|
          b.call(t)
        end
      end
    end

    module Tokens
      class Text < Token
        token! :Text, ''
        class Whitespace < Text; token! :Whitespace, 'w'; end
      end

      class Escape < Token; token! :Escape, 'esc'; end
      class Error < Token; token! :Error, 'err'; end
      class Other < Token; token! :Other, 'x'; end

      class Keyword < Token
        token! :Keyword, 'k'
        class Constant < Keyword; token! :Constant, 'kc'; end
        class Declaration < Keyword; token! :Declaration, 'kd'; end
        class Namespace < Keyword; token! :Namespace, 'kn'; end
        class Pseudo < Keyword; token! :Pseudo, 'kp'; end
        class Reserved < Keyword; token! :Reserved, 'kr'; end
        class Type < Keyword; token! :Type, 'kt'; end
        class Variable < Keyword; token! :Variable, 'kv'; end
      end

      class Name < Token
        token! :Name, 'n'
        class Attribute < Name; token! :Attribute, 'na'; end
        class Builtin < Name
          token! :Builtin, 'nb'
          class Pseudo < Builtin; token! :Pseudo, 'bp'; end
        end
        class Class < Name; token! :Class, 'nc'; end
        class Constant < Name; token! :Constant, 'no'; end
        class Decorator < Name; token! :Decorator, 'nd'; end
        class Entity < Name; token! :Entity, 'ni'; end
        class Exception < Name; token! :Exception, 'ne'; end
        class Function < Name
          token! :Function, 'nf'
          class Magic < Function; token! :Magic, 'fm'; end
        end
        class Property < Name; token! :Property, 'py'; end
        class Label < Name; token! :Label, 'nl'; end
        class Namespace < Name; token! :Namespace, 'nn'; end
        class Other < Name; token! :Other, 'nx'; end
        class Tag < Name; token! :Tag, 'nt'; end
        class Variable < Name
          token! :Variable, 'nv'
          class Class < Variable; token! :Class, 'vc'; end
          class Global < Variable; token! :Global, 'vg'; end
          class Instance < Variable; token! :Instance, 'vi'; end
          class Magic < Variable; token! :Magic, 'vm'; end
        end
      end

      class Literal < Token
        token! :Literal, 'l'
        class Date < Literal; token! :Date, 'ld'; end

        class String < Literal
          token! :String, 's'
          class Affix < String; token! :Affix, 'sa'; end
          class Backtick < String; token! :Backtick, 'sb'; end
          class Char < String; token! :Char, 'sc'; end
          class Delimiter < String; token! :Delimiter, 'dl'; end
          class Doc < String; token! :Doc, 'sd'; end
          class Double < String; token! :Double, 's2'; end
          class Escape < String; token! :Escape, 'se'; end
          class Heredoc < String; token! :Heredoc, 'sh'; end
          class Interpol < String; token! :Interpol, 'si'; end
          class Other < String; token! :Other, 'sx'; end
          class Regex < String; token! :Regex, 'sr'; end
          class Single < String; token! :Single, 's1'; end
          class Symbol < String; token! :Symbol, 'ss'; end
        end

        class Number < Literal
          token! :Number, 'm'
          class Bin < Number; token! :Bin, 'mb'; end
          class Float < Number; token! :Float, 'mf'; end
          class Hex < Number; token! :Hex, 'mh'; end
          class Integer < Number
            token! :Integer, 'mi'
            class Long < Integer; token! :Long, 'il'; end
          end
          class Oct < Number; token! :Oct, 'mo'; end
          class Other < Number; token! :Other, 'mx'; end
        end
      end

      class Operator < Token
        token! :Operator, 'o'
        class Word < Operator; token! :Word, 'ow'; end
      end

      class Punctuation < Token
        token! :Punctuation, 'p'
        class Indicator < Punctuation; token! :Indicator, 'pi'; end
      end

      class Comment < Token
        token! :Comment, 'c'
        class Hashbang < Comment; token! :Hashbang, 'ch'; end
        class Doc < Comment; token! :Doc, 'cd'; end
        class Multiline < Comment; token! :Multiline, 'cm'; end
        class Preproc < Comment; token! :Preproc, 'cp'; end
        class PreprocFile < Comment; token! :PreprocFile, 'cpf'; end
        class Single < Comment; token! :Single, 'c1'; end
        class Special < Comment; token! :Special, 'cs'; end
      end

      class Generic < Token
        token! :Generic, 'g'
        class Deleted < Generic; token! :Deleted, 'gd'; end
        class Emph < Generic; token! :Emph, 'ge'; end
        class EmphStrong < Generic; token! :EmphStrong, 'ges'; end
        class Error < Generic; token! :Error, 'gr'; end
        class Heading < Generic; token! :Heading, 'gh'; end
        class Inserted < Generic; token! :Inserted, 'gi'; end
        class Lineno < Generic; token! :Lineno, 'gl'; end
        class Output < Generic; token! :Output, 'go'; end
        class Prompt < Generic; token! :Prompt, 'gp'; end
        class Strong < Generic; token! :Strong, 'gs'; end
        class Subheading < Generic; token! :Subheading, 'gu'; end
        class Traceback < Generic; token! :Traceback, 'gt'; end
      end

      # convenience
      Num = Literal::Number
      Str = Literal::String
    end
  end
end
