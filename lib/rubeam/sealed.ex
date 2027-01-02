defmodule RuBEAM.Sealed do
  @moduledoc """
  The core methods a program can't redefine: those compiled code does inline
  (`a + b` of Integers is an addition, `xs.each { … }` may be a loop), where a
  new definition would be ignored, or used at one call and not the next.

  ZRuby's rule (https://github.com/tenderlove/zruby, "Builtin methods can't be
  redefined"), for far fewer methods: it locks nearly every one. Rails redefines
  none of these. Adding methods, and redefining any other, is fine. `equal?`
  is sealed in every class (Ruby's own docs say never to override it).

  Nor can the methods every object has be redefined where core classes inherit
  them (ZRuby's rule too): Object, Kernel, BasicObject and Comparable. A
  program's own classes can define any of them.
  """

  @arith ~w(+ - * / % << >> & | ^)
  @compare ~w(== != < > <= >=)
  @always ~w(! is_a? kind_of?)
  # a class is equal only to itself (calls on a class that may be any class)
  @class_ops ~w(== != equal? superclass)

  @sealed %{
            "Integer" => @arith ++ @compare ++ ~w(times upto downto),
            "Float" => ~w(+ - * / %) ++ @compare,
            "String" => ["+", "%", "each_char", "match?", "match", "=~", "to_s", "empty?" | @compare],
            "Symbol" => ~w(== != to_s name to_sym),
            "NilClass" => ~w(== !=),
            "TrueClass" => ~w(== !=),
            "FalseClass" => ~w(== !=),
            "Array" => ~w([] []= << size length empty? first last each each_with_index each_index reverse_each fetch),
            "Hash" => ~w([] []= each each_pair each_key each_value key? has_key? include? member? size length empty? fetch),
            "Range" => ~w(each),
            "Regexp" => ~w(match? match =~ ===),
            "Proc" => [],
            "Module" => @class_ops,
            "Class" => @class_ops,
            "Comparable" => ~w(< <= > >=)
          }
          |> Map.new(fn {c, ms} -> {c, MapSet.new(ms ++ @always)} end)

  @parents ~w(Object Kernel BasicObject)
  @everyones MapSet.new(~w(nil? is_a? kind_of? instance_of? == != ! === =~ !~ eql? <=> class frozen? freeze dup clone itself
                           then yield_self __rubeam_tap tap hash inspect to_s respond_to? send public_send __send__ object_id __id__
                           instance_variables instance_variable_get instance_variable_defined? method methods display
                           enum_for to_enum extend singleton_class))

  @doc "`class`: a full name, or `Name.singleton` for its singleton methods"
  def sealed?(_class, "equal?"), do: true

  def sealed?(class, name) when class in @parents, do: MapSet.member?(@everyones, name)

  def sealed?(class, name) do
    case @sealed do
      %{^class => names} -> MapSet.member?(names, name)
      _ -> name in @class_ops and String.ends_with?(class, ".singleton")
    end
  end

  @doc "Raises when `class` may not define the instance method `name`"
  def check!(class, name) do
    if sealed?(class, name) do
      shown = if String.ends_with?(class, ".singleton"), do: String.replace_suffix(class, ".singleton", "") <> ".", else: class <> "#"


      why =
        if class in ["Comparable" | @parents],
          do: "core classes inherit it, and compiled code does it inline; define it in a class of your own",
          else: "compiled code does it inline"

      RuBEAM.RubyError.raise!("RuntimeError", "can't redefine #{shown}#{name}: #{why}")
    end
  end
end
