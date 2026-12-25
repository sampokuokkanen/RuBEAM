defmodule Corundum.FullMessage do
  @moduledoc """
  `Exception#detailed_message` and `#full_message`, as CRuby writes them:
  the message with the class, bold on a terminal, then the backtrace and the
  causes. A backtrace is what `set_backtrace` gave: frames aren't kept here
  (docs/limits.md), and the script's name stands where the first would.
  """
  alias Corundum.{Runtime, Values}

  @bold "\e[1m"
  @under "\e[1;4m"
  @off "\e[m"

  def detailed(o, kw, env) do
    bold? = highlight(kw)
    class = Values.shown_class(o.class)

    case text(Runtime.call(env, o, "message", [], nil, nil)) do
      "" -> if(o.class == "RuntimeError", do: "unhandled exception", else: class) |> then(&if(bold?, do: @under <> &1 <> @off, else: &1))
      m -> m |> String.split("\n", parts: 2) |> with_class(class, bold?)
    end
  end

  defp with_class([first | rest], class, false), do: Enum.join(["#{first} (#{class})" | rest], "\n")

  defp with_class([first | rest], class, true) do
    rest = for r <- rest, l <- String.split(r, "\n"), do: if(l == "", do: "", else: @bold <> l <> @off)
    Enum.join(["#{@bold}#{first} (#{@under}#{class}#{@off}#{@bold})#{@off}" | rest], "\n")
  end

  def full(o, kw, env) do
    bold? = highlight(kw)

    bottom? =
      case option(kw, "order") do
        o when o in [nil, {:sym, "top"}] -> false
        {:sym, "bottom"} -> true
        o -> raise_argument("expected :top or :bottom as order: #{shown(o)}")
      end

    # (detailed_message is given what full_message was, and highlight always)
    kw = [{{:sym, "highlight"}, bold?} | Enum.reject(pairs(kw), &(elem(&1, 0) in [{:sym, "highlight"}, {:sym, "order"}]))]

    if bottom? do
      title = if bold?, do: @bold <> "Traceback" <> @off, else: "Traceback"
      title <> " (most recent call last):\n" <> bottom(o, kw, env, [])
    else
      top(o, kw, env, [])
    end
  end

  defp top(o, kw, env, seen) do
    {at, frames} = trace(o)
    line(o, at, kw, env) <> Enum.map_join(frames, &"\tfrom #{&1}\n") <> cause(o, seen, &top(&1, kw, env, [o | seen]))
  end

  defp bottom(o, kw, env, seen) do
    {at, frames} = trace(o)
    width = String.length("#{length(frames) + 1}")
    frames = frames |> Enum.with_index(1) |> Enum.reverse() |> Enum.map_join(fn {f, i} -> "\t#{String.pad_leading("#{i}", width)}: from #{f}\n" end)
    cause(o, seen, &bottom(&1, kw, env, [o | seen])) <> frames <> line(o, at, kw, env)
  end

  defp cause(o, seen, fun) do
    case o.ivars[:__cause] do
      nil -> ""
      c -> if c in seen or c == o, do: "", else: fun.(c)
    end
  end

  defp line(o, at, kw, env) do
    s = at <> ": " <> text(Runtime.call(env, o, "detailed_message", [], kw, nil))
    if String.ends_with?(s, "\n"), do: s, else: s <> "\n"
  end

  defp trace(o) do
    case List.wrap(o.ivars[:__backtrace]) do
      [at | frames] -> {at, frames}
      [] -> {:persistent_term.get(:corundum_program_name, "-"), []}
    end
  end

  defp highlight(kw) do
    case option(kw, "highlight") do
      nil -> false
      b when is_boolean(b) -> b
      o -> raise_argument("expected true or false as highlight: #{shown(o)}")
    end
  end

  defp option(kw, name), do: Enum.find_value(pairs(kw), fn {k, v} -> if k == {:sym, name}, do: v end)

  defp pairs({:hash, ps}), do: ps
  defp pairs(_), do: []

  defp shown({:sym, s}), do: ":" <> s
  defp shown(s) when is_binary(s), do: inspect(s)
  defp shown(x), do: inspect(x)

  defp text(s) when is_binary(s), do: s
  defp text(nil), do: ""
  defp text({:sym, s}), do: s
  defp text(x), do: to_string(x)

  defp raise_argument(m), do: Runtime.raise_error("ArgumentError", m)
end
