defmodule RuBEAM.NativeBindsTest do
  # test/rails/ar_plain_binds.rb and ar_changed_types.rb compare the values with CRuby's, and would pass if Rails' way ran
  # each time: these are the values that are bound and cast natively, and those that aren't (nil)
  use ExUnit.Case, async: true
  alias RuBEAM.Native.Record
  alias RuBEAM.Obj

  defp type(c, ivars \\ %{}), do: %Obj{class: c, ivars: ivars}
  defp attribute(name, type), do: %Obj{class: "ActiveRecord::Relation::QueryAttribute", ivars: %{"@name": name, "@type": type, "@value_before_type_cast": nil}}
  defp substitute(k), do: %Obj{class: "ActiveRecord::StatementCache::Substitute", ivars: %{"@key": k}}
  defp value(%Obj{ivars: %{"@value_before_type_cast": v}}), do: v

  defp types do
    {type("ActiveRecord::ConnectionAdapters::SQLite3Adapter::SQLite3Integer", %{"@min": -128, "@max": 128}), type("ActiveModel::Type::String"), type("ActiveModel::Type::Boolean")}
  end

  test "integers, strings and booleans are bound by position and by a key's name, and cast" do
    {int, string, bool} = types()
    attrs = [attribute("id", int), attribute("name", string), attribute("listed", bool)]

    assert [_, _, _] = bound = Record.bind(Enum.map(0..2, &substitute/1), attrs, [7, "a", true])
    assert Enum.map(bound, &value/1) == [7, "a", true]
    assert Record.casted_binds(bound) == [7, "a", 1]

    assert [by_name] = Record.bind([substitute("id")], [attribute("id", int)], {:hash, [{"id", 9}]})
    assert value(by_name) == 9
  end

  test "what Rails has to look at is left to it" do
    {int, string, bool} = types()

    for {t, v} <- [{int, "7"}, {int, nil}, {int, 1.5}, {string, 1}, {string, {:sym, "a"}}, {bool, 1}, {bool, "t"}, {type("Money"), 1}, {type("Upcased"), "a"}],
        do: assert(Record.bind([substitute(0)], [attribute("x", t)], [v]) == nil)

    assert Record.bind([substitute("id")], [attribute("id", int)], {:hash, [{"other", 1}]}) == nil
    with_value = fn t, v -> [%{attribute("x", t) | ivars: %{"@name": "x", "@type": t, "@value_before_type_cast": v}}] end
    for {t, v} <- [{int, 128}, {int, -129}, {string, <<255>>}, {bool, nil}, {type("Upcased"), "a"}], do: assert(Record.casted_binds(with_value.(t, v)) == nil)
  end
end
