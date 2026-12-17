defmodule Corundum.Sealed do
  @moduledoc """
  The core methods a program can't redefine: those compiled code does inline
  (`a + b` of Integers is an addition, `xs.each { … }` may be a loop), where a
  new definition would be ignored, or used at one call and not the next.

  ZRuby's rule (https://github.com/tenderlove/zruby, "Builtin methods can't be
  redefined"), for far fewer methods: it locks nearly every one. Rails redefines
  none of these. Adding methods, and redefining any other, is fine.
  """

  @arith ~w(+ - * / % << >> & | ^)
  @compare ~w(== != < > <= >=)
  @always ~w(! is_a? kind_of?)

  @sealed %{
            "Integer" => @arith ++ @compare ++ ~w(times upto downto),
            "Float" => ~w(+ - * / %) ++ @compare,
            "String" => ["+", "each_char" | @compare],
            "Symbol" => ~w(== !=),
            "NilClass" => ~w(== !=),
            "TrueClass" => ~w(== !=),
            "FalseClass" => ~w(== !=),
            "Array" => ~w([] []= << size length empty? first last each each_with_index each_index reverse_each),
            "Hash" => ~w([] each each_pair each_key each_value),
            "Range" => ~w(each),
            "Proc" => []
          }
          |> Map.new(fn {c, ms} -> {c, MapSet.new(ms ++ @always)} end)

  def sealed?(class, name) do
    case @sealed do
      %{^class => names} -> MapSet.member?(names, name)
      _ -> false
    end
  end

  @doc "Raises when `class` (a full name) may not define the instance method `name`"
  def check!(class, name) do
    if sealed?(class, name),
      do: Corundum.RubyError.raise!("RuntimeError", "can't redefine #{class}##{name}: compiled code does it inline")
  end
end
