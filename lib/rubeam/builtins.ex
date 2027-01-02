defmodule RuBEAM.Builtins do
  require RuBEAM.PD, as: PD
  @moduledoc """
  Core classes. Every method is a pure function: nothing here mutates.
  "Mutating" methods live in `mutate/5`, which returns `{return_value, new_receiver}`
  so the interpreter can rebind the receiver's variable.
  """
  alias RuBEAM.Equal
  alias RuBEAM.Interpreter, as: I
  alias RuBEAM.{Obj, Proc, RubyError, Values}
  import Bitwise, only: [&&&: 2, |||: 2, >>>: 2, <<<: 2, bxor: 2]

  # the floats that are no BEAM floats
  @floats [:infinity, :neg_infinity, {:nan}]

  defp held_twice(h, d), do: (n = {:dhash, Values.holding(h), d}; {n, n})

  # (the lists one element at a time together, nil past a short one's end)
  defp zipped([x | xs], others), do: [[x | Enum.map(others, &List.first/1)] | zipped(xs, Enum.map(others, &Enum.drop(&1, 1)))]
  defp zipped([], _), do: []

  defp with_default(p, _, nil), do: Values.whole(p)
  defp with_default(p, :"default=", v), do: {:dhash, p, {:value, v}}
  defp with_default(p, _, v), do: {:dhash, p, {:block, v}}

  @doc "`catch(:abort) { … }`, which the compiler calls where no class has a `catch` of its own: each callback of a request is run in one"
  def catching(tag, blk, env) do
    try do
      I.call_block(blk, [tag], env)
    catch
      :throw, {:rubeam_throw, t, v} when t == tag -> v
    end
  end

  # an object merged into a Hash gives its to_hash, as Ruby's implicit conversion
  @doc false
  def as_hash(%Obj{} = o, env) do
    case env != nil and I.user_method(o, "to_hash", env.program, true) != nil and I.call(o, "to_hash", [], nil, nil, env) do
      {:hash, _} = h -> h
      {:mhash, _, _} = h -> Values.hn(h)
      {:dhash, q, _} -> {:hash, Values.held(q)}
      %Obj{ivars: %{__value__: {:hash, _} = h}} -> h
      %Obj{ivars: %{__value__: {:mhash, _, _} = h}} -> Values.hn(h)
      %Obj{ivars: %{__value__: {:dhash, q, _}}} -> {:hash, Values.held(q)}
      _ -> no_hash(o)
    end
  end

  def as_hash(other, _env), do: no_hash(other)
  defp no_hash(o), do: err("TypeError", "no implicit conversion of #{Values.class_of(o)} into Hash")

  # (a Hash subclass instance, HashWithIndifferentAccess; a default isn't merged, only the entries)
  defp merged(h, others, env) do
    Enum.reduce(others, h, fn
      {:mhash, _, _} = other, h -> Values.merge_pairs(h, other)
      {:dhash, {:mhash, _, _} = other, _}, h -> Values.merge_pairs(h, other)
      other, h -> Values.merge_pairs(h, merged_pairs(other, env))
    end)
  end


  # `h.merge(others) { |key, old, new| … }`, on pairs while they're few
  defp merged_by(h, others, blk, env) do
    Enum.reduce(others, h, fn other, h ->
      q = merged_pairs(Values.hn(other), env)
      h = if match?({:hash, _}, h) and Values.large?(elem(h, 1) ++ q), do: Values.large(h), else: h
      Values.sized(Enum.reduce(q, h, fn {k, v}, h -> merged_one(h, k, v, blk, env) end))
    end)
  end

  defp merged_one({:hash, p}, k, v, blk, env) do
    case Values.h_get(p, k) do
      {:ok, old} -> {:hash, Values.h_put(p, k, I.call_block(blk, [k, old, v], env))}
      _ -> {:hash, p ++ [{k, v}]}
    end
  end

  defp merged_one(h, k, v, blk, env) do
    v = with({:ok, old} <- Values.mh_get(h, k), do: I.call_block(blk, [k, old, v], env), else: (_ -> v))
    Values.mh_put(h, k, v)
  end

  defp merged_pairs({:hash, q}, _), do: q
  defp merged_pairs({:dhash, q, _}, _), do: Values.held(q)
  defp merged_pairs({:mhash, _, _} = h, _), do: elem(Values.hn(h), 1)
  defp merged_pairs(%Obj{ivars: %{__value__: h}}, env) when is_tuple(h), do: merged_pairs(h, env)
  defp merged_pairs(other, env), do: elem(as_hash(other, env), 1)

  defp err(c, m), do: RubyError.raise!(c, m)

  # (RUBEAM_DEBUG_GO_ON: said, and passed over, to see every one of a large program's in one run)
  defp late_mixin(c, message) do
    if System.get_env("RUBEAM_DEBUG_GO_ON"),
      do: (IO.puts(:stderr, "[went on] #{message}"); {:class, c}),
      else: err("NotImplementedError", message)
  end
  defp t?(v), do: Values.truthy(v)
  # (:binary.copy goes one copy at a time: a short string many times is made of
  # copies of a longer one)
  defp times(s, n) when n > 256 and byte_size(s) < 256, do: <<:binary.copy(:binary.copy(s, 256), div(n, 256))::binary, :binary.copy(s, rem(n, 256))::binary>>
  defp times(s, n), do: :binary.copy(s, n)
  # Array methods that build a list do it in reverse and turn it round at the
  # end, as Enum and :lists build theirs on the stack: a block over 2,000,000
  # elements left that many frames, and each minor collection on the way
  # scanned them all (`xs.map { |x| x * 3 }` 482 ms -> ~60, as Enum did with
  # the list already big). Never slower: 21 against 27 ns an element at 5.
  @doc false
  def lmap(l, f), do: lmap(l, f, [])
  defp lmap([h | t], f, acc), do: lmap(t, f, [f.(h) | acc])
  defp lmap([], _, acc), do: :lists.reverse(acc)

  @doc false
  def lfilter(l, f), do: lfilter(l, f, [])
  defp lfilter([h | t], f, acc), do: lfilter(t, f, if(f.(h), do: [h | acc], else: acc))
  defp lfilter([], _, acc), do: :lists.reverse(acc)

  # (each part reversed onto the result: :lists.reverse(part, acc))
  @doc false
  def lflat_map(l, f), do: lflat_map(l, f, [])
  defp lflat_map([h | t], f, acc), do: lflat_map(t, f, :lists.reverse(f.(h), acc))
  defp lflat_map([], _, acc), do: :lists.reverse(acc)

  # a line of standard input, nil at its end; `chomp: true` is the only thing it can be asked with
  defp stdin_line(args) do
    chomp? =
      case Enum.map(args, &Values.hn/1) do
        [] -> false
        [{:hash, [{{:sym, "chomp"}, v}]}] -> t?(v)
        _ -> err("NotImplementedError", "standard input is read by line with chomp: true, or without arguments")
      end

    case stdin_text(IO.gets(:stdio, "")) do
      s when is_binary(s) -> if chomp?, do: s |> String.trim_trailing("\n") |> String.trim_trailing("\r"), else: s
      _ -> nil
    end
  end

  # (the VM reads it as UTF-8)
  defp stdin_text({:error, _}), do: err("NotImplementedError", "standard input that isn't UTF-8 can't be read: read it from a file")
  defp stdin_text(s), do: s

  defp yield1(f, x, _env) when is_function(f, 1), do: f.([x])
  defp yield1(blk, x, env), do: I.call_block(blk, [x], env)

  # runs `fun` with a block that calls `blk` with each element and its number
  defp numbered(start, blk, env, fun) do
    key = {:rubeam_number, make_ref()}
    Process.put(key, start)

    try do
      fun.(fn args ->
        i = Process.get(key)
        Process.put(key, i + 1)
        I.call_block(blk, [(case args do [x] -> x; xs -> xs end), i], env)
      end)
    after
      Process.delete(key)
    end
  end

  # what flat_map adds for a block's answer: only an array is taken apart
  # (Array() also takes nil, a hash and a range apart)
  defp flat_part(%RuBEAM.Obj{ivars: %{__value__: l}}, _env) when is_list(l), do: l
  defp flat_part(v, env), do: ary(v, env) || [v]
  defp yield2(f, x, y, _env) when is_function(f, 1), do: f.([x, y])
  defp yield2(blk, x, y, env), do: I.call_block(blk, [x, y], env)
  defp sorter(env), do: fn a, b -> I.compare(a, b, env) <= 0 end
  defp insp(v, env), do: I.inspect_value(v, env)
  defp str(v, env), do: I.to_s(v, env)

  # ===================================================================
  # Kernel (implicit-self calls)
  # ===================================================================

  def kernel(name, args, kw, blk, env), do: k(name, I.with_kw(args, kw), blk, env)

  @doc "An exception raised while another is being rescued gets it as its cause (Ruby's Exception#cause)"
  def with_cause(%Obj{ivars: iv} = exc) do
    if is_map_key(iv, :__cause), do: exc, else: put_cause(exc, PD.get(:rubeam_rescuing))
  end

  def with_cause(exc), do: exc

  # (not in a circle: `raise e.cause`)
  defp put_cause(%Obj{ivars: iv} = exc, %Obj{} = cause), do: if(in_causes?(exc, cause), do: exc, else: %{exc | ivars: Map.put(iv, :__cause, cause)})
  defp put_cause(exc, _), do: exc

  defp in_causes?(exc, %Obj{ivars: iv} = cause), do: cause === exc or in_causes?(exc, Map.get(iv, :__cause))
  defp in_causes?(_, _), do: false

  @doc "A compiled rescue clause starts to handle `exc`: what to give `handled` when it's done"
  def handle(exc), do: PD.put(:rubeam_rescuing, exc)

  def handled(nil), do: PD.delete(:rubeam_rescuing)
  def handled(was), do: PD.put(:rubeam_rescuing, was)

  @doc "An error on its way out of a rescue clause, one the runtime raised too, with the exception it handled as its cause"
  def caused(%RubyError{value: %Obj{ivars: iv} = v} = e, exc) when not is_map_key(iv, :__cause), do: %{e | value: put_cause(v, exc)}
  def caused(%RubyError{} = e, _exc), do: e

  def caused(e, exc) do
    caused(%RubyError{value: I.to_exception(e)}, exc)
  end

  @doc "Runs a rescue clause's body with `exc` as the exception being handled"
  def rescuing(exc, fun) do
    prev = handle(exc)

    try do
      fun.()
    after
      handled(prev)
    end
  end

  defp k("__native__", args, _, _), do: {:ok, RuBEAM.Native.call(args)}
  # (a class_attribute's reader: Lower)
  defp k("__rubeam_ca", [k, {:sym, box}, owner], _, env), do: {:ok, RuBEAM.Runtime.class_attr(env.program.main, k, String.to_atom(box), owner, env)}
  # gem activation: requires are resolved when the program is compiled
  defp k("gem", [_ | _], _, _), do: {:ok, true}
  # see Desugar: parameter defaults that assign locals
  defp k("__rubeam_undef", [], _, _), do: {:ok, :__rubeam_undef__}
  defp k("__rubeam_env", [], _, env), do: {:ok, env}
  defp k("__rubeam_undef?", [x], _, _), do: {:ok, x === :__rubeam_undef__}
  defp k("puts", [], _, _), do: (IO.puts(""); {:ok, nil})
  defp k("system", args, _, _) do
    {args, kw} = case Values.hn(List.last(args)) do {:hash, kw} when length(args) > 1 -> {Enum.drop(args, -1), kw}; _ -> {args, []} end
    {:ok, RuBEAM.Command.system(args, kw)}
  end

  defp k("`", [cmd], _, _), do: {:ok, RuBEAM.Runtime.backtick(cmd)}

  defp k("puts", args, _, env), do: (Enum.each(args, &puts_one(&1, env)); {:ok, nil})
  # (`uplevel:` and `category:` are options, not something to print)
  defp k("warn", args, _, env) do
    {msgs, opts} =
      with {:hash, [_ | _] = o} <- Values.hn(List.last(args)),
           true <- Enum.all?(o, fn {k, _} -> k in [{:sym, "uplevel"}, {:sym, "category"}] end),
           do: {Enum.drop(args, -1), o},
           else: (_ -> {args, []})

    prefix = if List.keyfind(opts, {:sym, "uplevel"}, 0, {nil, nil}) |> elem(1), do: "warning: ", else: ""
    category = List.keyfind(opts, {:sym, "category"}, 0, {nil, nil}) |> elem(1) |> warn_category()

    if List.flatten(msgs) != [] and Values.special_global("$VERBOSE") != nil and warns?(category, env),
      do: warning(IO.iodata_to_binary([prefix | Enum.map(msgs, &warn_lines(&1, env))]), category, env)

    {:ok, nil}
  end

  defp k("print", args, _, env), do: (Enum.each(args, &IO.write(str(&1, env))); {:ok, nil})

  defp k(p, args, _, env) when p in ["p", "pp"] do
    Enum.each(args, &IO.puts(insp(&1, env)))

    {:ok,
     case args do
       [] -> nil
       [x] -> x
       xs -> xs
     end}
  end

  # `raise` in a compiled rescue body: the handled exception is the cause
  # (a bare `raise` re-raises it)
  defp k("__raise_caused", [cause], _, _), do: raise(RubyError, value: cause)

  defp k("__raise_caused", [cause | args], blk, env) do
    k("raise", args, blk, env)
  rescue
    e in RubyError ->
      %Obj{ivars: iv} = v = e.value
      v = if is_map_key(iv, :__cause), do: v, else: put_cause(v, cause)
      reraise %{e | value: v}, __STACKTRACE__
  end

  defp k(r, args, _, env) when r in ["raise", "fail"] do
    {args, opts} = raise_opts(args)

    exc =
      case args do
        [] -> %Obj{class: "RuntimeError", ivars: %{__message: "unhandled exception"}}
        [s] when is_binary(s) -> %Obj{class: "RuntimeError", ivars: %{__message: s}}
        [{:class, c}] -> I.construct(c, [], nil, nil, env)
        [{:class, c}, msg] -> I.construct(c, [msg], nil, nil, env)
        [{:class, c}, msg, bt] -> I.construct(c, [msg], nil, nil, env) |> exc_put(:__backtrace, bt)
        [%Obj{} = e] -> e
        [%Obj{} = e, msg] -> exc_put(e, :__message, msg)
        [%Obj{} = e, msg, bt] -> e |> exc_put(:__message, msg) |> exc_put(:__backtrace, bt)
        _ -> err("TypeError", "exception class/object expected")
      end

    exc = if is_map_key(opts, :cause), do: exc_put(exc, :__cause, opts.cause), else: exc
    raise RubyError, value: with_cause(exc)
  end

  # (Ruby 4 has no `open("| command")` any more)
  defp k("open", [_ | _] = args, blk, env), do: {:ok, klass("File", :open, "open", args, blk, env)}

  defp k("spawn", [], blk, env) when blk != nil,
    do: {:ok, spawn_future(fn -> I.call_block(blk, [], env) end)}

  defp k("loop", [], blk, env) when blk != nil, do: forever(blk, env)
  defp k("lambda", [], %Proc{} = blk, _), do: {:ok, %{blk | lambda: true}}
  defp k("proc", [], blk, _) when blk != nil, do: {:ok, blk}
  defp k("block_given?", [], _, env), do: {:ok, env.block != nil}
  # (until it's killed)
  defp k("sleep", a, _, _) when a in [[], [nil]], do: RuBEAM.Native.Deadline.sleep(:infinity)
  # (ActiveSupport's 5.seconds)
  defp k("sleep", [%Obj{} = o], blk, env) do
    n = I.user_method(o, "to_f", env.program, false) && I.call(o, "to_f", [], nil, nil, env)
    if is_number(n), do: k("sleep", [n], blk, env), else: err("TypeError", "can't convert #{o.class} into time interval")
  end

  defp k("sleep", [s], _, _) when is_binary(s), do: err("TypeError", "can't convert String into time interval")
  defp k("sleep", [n], _, _), do: (RuBEAM.Native.Deadline.sleep(round(n * 1000)); {:ok, round(n)})
  defp k("rand", [], _, _), do: {:ok, :rand.uniform()}
  defp k("rand", [n], _, _) when is_integer(n), do: {:ok, :rand.uniform(n) - 1}
  defp k("rand", [{:range, a, b, ex}], _, _), do: {:ok, Enum.random(Values.to_list({:range, a, b, ex}))}
  defp k(f, [fmt | rest], _, env) when f in ["format", "sprintf"], do: {:ok, format(fmt, rest, env)}
  defp k("gets", args, _, _) when args == [] or tl(args) == [], do: {:ok, stdin_line(args)}
  defp k("at_exit", [], blk, _) when blk != nil, do: {:ok, RuBEAM.AtExit.add(blk)}
  defp k("exit", args, _, _), do: throw({:rubeam_exit, List.first(args) || 0})

  defp k(f, [%Obj{ivars: %{__value__: s}} | rest], blk, env) when f in ["Integer", "Float", "Rational"] and is_binary(s), do: k(f, [s | rest], blk, env)

  defp k("Integer", [s], _, _) when is_binary(s) do
    with :error <- Values.parse_integer(s), do: err("ArgumentError", "invalid value for Integer(): #{inspect(s)}")
  end

  defp k("Integer", [n], _, _) when is_number(n), do: {:ok, trunc(n)}

  defp k("Float", [s], _, _) when is_binary(s) do
    case Float.parse(String.trim(s)) do
      {f, ""} -> {:ok, f}
      _ -> err("ArgumentError", "invalid value for Float(): #{inspect(s)}")
    end
  end

  defp k("Float", [n], _, _) when is_number(n), do: {:ok, n * 1.0}

  # Integer("x", exception: false) / Float(v, exception: false): nil instead of raising
  defp k("Integer", [v, base, {:hash, [{{:sym, "exception"}, _}]} = opts], blk, env), do: k("Integer", [{:based, v, base}, opts], blk, env)
  defp k("Integer", [{:based, v, base}], blk, env), do: k("Integer", [v, base], blk, env)

  defp k(f, [v, {:hash, [{{:sym, "exception"}, ex}]}], blk, env) when f in ["Integer", "Float"] do
    if Values.truthy(ex) do
      k(f, [v], blk, env)
    else
      try do
        k(f, [v], blk, env)
      rescue
        RubyError -> {:ok, nil}
      end
    end
  end

  defp k("Integer", [s, base], _, _) when is_binary(s) and is_integer(base) do
    with :error <- Values.parse_integer(s, base), do: err("ArgumentError", "invalid value for Integer(): #{inspect(s)}")
  end

  defp k(f, [nil], _, _) when f in ["Integer", "Float"], do: err("TypeError", "can't convert nil into #{f}")

  defp k("Integer", [v], _, env) when v in @floats, do: {:ok, I.call(v, "to_i", [], nil, nil, env)}

  defp k(f, [v], _, env) when f in ["Integer", "Float"] and not is_binary(v) do
    names = if f == "Float", do: ["to_f"], else: ["to_int", "to_i"]

    case Enum.find(names, &(I.call(v, "respond_to?", [{:sym, &1}], nil, nil, env) == true)) do
      nil -> err("TypeError", "can't convert #{if is_boolean(v), do: v, else: Values.shown_class(Values.class_of(v))} into #{f}")
      m -> {:ok, converted(v, m, f, I.call(v, m, [], nil, nil, env))}
    end
  end

  defp k("String", [v], _, env), do: {:ok, str(v, env)}
  # (an object's to_ary, or its to_a: a relation's records)
  defp k("Array", [%Obj{ivars: iv} = v], _, env) when not is_map_key(iv, :__value__) do
    found =
      Enum.find_value(["to_ary", "to_a"], fn m ->
        with true <- I.call(v, "respond_to?", [{:sym, m}], nil, nil, env) == true, l when l != nil <- I.call(v, m, [], nil, nil, env) do
          if is_list(l), do: {:ok, l}, else: err("TypeError", "can't convert #{Values.shown_class(v.class)} into Array (#{Values.shown_class(v.class)}##{m} gives #{Values.shown_class(Values.class_of(l))})")
        else
          _ -> nil
        end
      end)

    found || {:ok, Values.to_list(v)}
  end

  defp k("Array", [v], _, _), do: {:ok, Values.to_list(v)}

  # (Rails' `load` of an initializer, the routes, an environment: compiled in,
  # under their paths, by RuBEAM.Loader.startup_files)
  defp k(r, [path | _] = args, blk, env) when r in ["load", "require"] and is_binary(path) do
    case RuBEAM.Native.Startup.file(path) do
      nil when r == "require" -> k_require(args, blk, env)
      nil -> err("NotImplementedError", "load #{inspect(path)} at run time isn't supported: every file is loaded when the program is compiled; require it at the top of a file")
      file -> {:ok, RuBEAM.Native.Startup.run(r, file, env)}
    end
  end

  # (the second argument is the requiring file's directory: Desugar)
  defp k("require_relative", [name, dir], _, _) when is_binary(name) do
    path = Path.expand(name, dir)

    cond do
      RuBEAM.Loader.loaded_path?(path) -> {:ok, false}
      File.regular?(path) or File.regular?(path <> ".rb") -> k("require_relative", [name], nil, nil)
      true -> err("LoadError", "cannot load such file -- #{path}")
    end
  end

  defp k(r, args, _, _) when r in ["require", "require_relative", "load"],
    do: err("NotImplementedError", "#{r} #{inspect(List.first(args))} at run time isn't supported: every file is loaded when the program is compiled; require it at the top of a file")

  defp k(r, _, _, _)
       when r in ["instance_eval", "class_eval", "define_method", "instance_variable_set"],
       do: err("NotImplementedError", "#{r}: runtime metaprogramming isn't supported (classes are closed)")

  defp k(_, _, _, _), do: :none

  defp converted(_, _, _, n) when is_number(n) or n in @floats, do: n

  defp converted(v, m, f, got) do
    c = Values.shown_class(Values.class_of(v))
    err("TypeError", "can't convert #{c} to #{f} (#{c}##{m} gives #{Values.shown_class(Values.class_of(got))})")
  end

  # (a require the loader followed is gone from the program; one left is under
  # a condition decided at run time, of a name computed then, or of a file it
  # couldn't find. Of a file the program has, it does what Ruby's does for a
  # file already loaded: nothing, and returns false)
  defp k_require([name], _, _) do
    if RuBEAM.Loader.loaded?(name),
      do: {:ok, false},
      else: err("NotImplementedError", "require #{inspect(name)} at run time isn't supported: every file is loaded when the program is compiled; require it at the top of a file")
  end

  @warnings ~w(deprecated experimental performance strict_unused_block)
  defp warn_category(nil), do: nil
  defp warn_category({:sym, c}) when c in @warnings, do: {:sym, c}
  defp warn_category({:sym, c}), do: err("ArgumentError", "unknown category: #{c}")
  defp warn_category(c) when is_binary(c), do: warn_category({:sym, c})
  defp warn_category(c), do: err("TypeError", "no implicit conversion of #{Values.class_of(c)} into Symbol")

  # (shims/rubeam/warning.rb is there when the program names Warning: else the
  # categories are as Ruby starts, and nothing has replaced Warning.warn)
  defp warns?(nil, _), do: true
  defp warns?(c, env), do: if(warning_module?(env), do: I.call({:class, "Warning"}, "[]", [c], nil, nil, env), else: c == {:sym, "experimental"})

  defp warning_module?(env), do: is_map_key(env.program.classes, "Warning")

  defp warning(text, category, env) do
    w = {:class, "Warning"}

    cond do
      not warning_module?(env) -> IO.write(:stderr, text)
      # (`def Warning.warn(message)`, written before there were categories)
      meth({:method, w, "warn"}, :arity, "arity", [], nil, env) == 1 -> I.call(w, "warn", [text], nil, nil, env)
      true -> I.call(w, "warn", [text], [{{:sym, "category"}, category}], nil, env)
    end
  end

  # as puts writes them
  defp warn_lines(l, env) when is_list(l), do: Enum.map(l, &warn_lines(&1, env))
  defp warn_lines(nil, _), do: "\n"

  defp warn_lines(v, env) do
    s = str(v, env)
    if String.ends_with?(s, "\n"), do: s, else: [s, "\n"]
  end

  defp puts_one(v, env), do: puts_one(:stdio, v, env)

  defp puts_one(dev, [], _env), do: out(dev, "\n")
  defp puts_one(dev, l, env) when is_list(l), do: Enum.each(List.flatten(l), &puts_one(dev, &1, env))
  defp puts_one(dev, nil, _env), do: out(dev, "\n")

  defp puts_one(dev, v, env) do
    s = str(v, env)
    out(dev, if(String.ends_with?(s, "\n"), do: s, else: [s, "\n"]))
  end

  defp out(dev, s) when is_pid(dev), do: RuBEAM.Native.Files.device_write(dev, s)
  defp out(dev, s), do: IO.write(dev, s)

  defp lines_chomp(s, kw) do
    ls = Regex.split(~r/(?<=\n)/, s, trim: true)
    {:hash, pairs} = kw
    if kwget(pairs, "chomp") in [nil, false], do: ls, else: Enum.map(ls, &String.trim_trailing(&1, "\n"))
  end

  # Ruby character sets ("a-z", "^0-9", several: in all of them), parsed once
  # a call: {negated, ranges} each, for in_sets?/2 on a codepoint
  defp csets(sets), do: Enum.map(sets, &cset/1)
  defp cset("^" <> set) when set != "", do: {true, set |> cps() |> set_ranges([])}
  defp cset(set), do: {false, set |> cps() |> set_ranges([])}

  # ASCII's part of the sets as a mask, in three words of 43 bits (small
  # integers, so no bignum): `count("aeiou")` on 46 characters 0.9 -> 0.4 us
  @w43 (1 <<< 43) - 1
  defp cmask(cs), do: {cmask(cs, {@w43, @w43, @w43}), cs}
  defp cmask([{neg, rs} | t], {a, b, c}) do
    {x, y, z} = rmask3(rs, 0, 0, 0)
    {x, y, z} = if neg, do: {bxor(x, @w43), bxor(y, @w43), bxor(z, @w43)}, else: {x, y, z}
    cmask(t, {a &&& x, b &&& y, c &&& z})
  end
  defp cmask([], m), do: m
  defp rmask3([{lo, hi} | t], x, y, z), do: rmask3(t, x ||| wbits(lo, hi, 0), y ||| wbits(lo, hi, 43), z ||| wbits(lo, hi, 86))
  defp rmask3([], x, y, z), do: {x, y, z}

  defp wbits(lo, hi, base) do
    l = max(lo, base)
    h = min(hi, base + 42)
    if l > h, do: 0, else: ((1 <<< (h - l + 1)) - 1) <<< (l - base)
  end

  defp in_cmask?(c, {{m, _, _}, _}) when c < 43, do: ((m >>> c) &&& 1) == 1
  defp in_cmask?(c, {{_, m, _}, _}) when c < 86, do: ((m >>> (c - 43)) &&& 1) == 1
  defp in_cmask?(c, {{_, _, m}, _}) when c < 128, do: ((m >>> (c - 86)) &&& 1) == 1
  defp in_cmask?(c, {_, cs}), do: in_sets?(c, cs)

  defp in_sets?(_cp, []), do: true
  defp in_sets?(cp, [{neg, rs} | t]), do: in_ranges?(cp, rs) != neg and in_sets?(cp, t)
  defp in_ranges?(cp, [{lo, hi} | t]), do: (cp >= lo and cp <= hi) or in_ranges?(cp, t)
  defp in_ranges?(_, []), do: false

  # a string's codepoints, as Ruby counts characters (bytes when it isn't UTF-8),
  # and back
  defp cps(s), do: (case :unicode.characters_to_list(s) do l when is_list(l) -> l; _ -> :binary.bin_to_list(s) end)
  defp from_cps(l, s), do: if(RuBEAM.Str.valid?(s), do: :unicode.characters_to_binary(l), else: :erlang.list_to_binary(l))

  defp set_ranges([], acc), do: acc
  defp set_ranges([?\\, x | rest], acc), do: set_ranges(rest, [{x, x} | acc])
  defp set_ranges([a, ?-, b | rest], acc) when b >= a, do: set_ranges(rest, [{a, b} | acc])
  defp set_ranges([a | rest], acc), do: set_ranges(rest, [{a, a} | acc])

  defp ascii_downcase(s), do: for(<<c <- s>>, into: "", do: <<if(c in ?A..?Z, do: c + 32, else: c)>>)

  # STDOUT / STDERR / STDIN
  defp io(_io, dev, "puts", [], _, _), do: (out(dev, "\n"); nil)
  defp io(_io, dev, "puts", args, _, env), do: (Enum.each(args, &puts_one(dev, &1, env)); nil)
  defp io(_io, dev, "print", args, _, env), do: (Enum.each(args, &out(dev, str(&1, env))); nil)

  defp io(_io, dev, "write", args, _, env) do
    ss = Enum.map(args, &str(&1, env))
    Enum.each(ss, &out(dev, &1))
    Enum.sum(Enum.map(ss, &byte_size/1))
  end

  defp io(io, dev, "<<", [x], _, env), do: (out(dev, str(x, env)); io)
  defp io(_io, dev, "printf", [f | args], blk, env), do: (out(dev, string(f, :"%", "%", [args], blk, env)); nil)
  defp io(_io, dev, "p", args, _, env), do: (Enum.each(args, &out(dev, [insp(&1, env), "\n"])); nil)
  defp io(io, _dev, n, _, _, _) when n in ["flush", "fsync"], do: io
  defp io(_io, _dev, n, _, _, _) when n in ["sync", "binmode?"], do: true
  defp io(io, _dev, n, _, _, _) when n in ["sync=", "binmode", "set_encoding"], do: io
  defp io(_io, _dev, n, _, _, _) when n in ["tty?", "isatty"], do: false
  defp io(_io, dev, "closed?", _, _, _) when is_atom(dev), do: false
  defp io(_io, dev, "fileno", _, _, _), do: %{stdin: 0, stdio: 1, standard_error: 2}[dev]
  defp io(_io, dev, n, [], _, _) when n in ["inspect", "to_s"], do: "#<IO:<#{%{stdin: "STDIN", stdio: "STDOUT", standard_error: "STDERR"}[dev]}>>"
  defp io(_io, dev, n, [], _, _) when is_atom(dev) and n in ["path", "to_path"], do: "<#{%{stdin: "STDIN", stdio: "STDOUT", standard_error: "STDERR"}[dev]}>"
  # (what's read is Erlang's :stdio; there's no device :stdin)
  defp io(_io, :stdin, "gets", args, _, _) when args == [] or (is_list(args) and tl(args) == []), do: stdin_line(args)
  defp io(_io, :stdin, "read", [], _, _), do: (case stdin_text(IO.read(:stdio, :eof)) do s when is_binary(s) -> s; _ -> "" end)
  defp io(_io, :stdin, "readlines", args, _, _), do: Enum.to_list(Stream.repeatedly(fn -> stdin_line(args) end) |> Stream.take_while(& &1))

  defp io(io, :stdin, "each_line", args, blk, env) when blk != nil do
    case stdin_line(args) do
      nil -> io
      line -> yield1(blk, line, env); io(io, :stdin, "each_line", args, blk, env)
    end
  end

  # file devices (File.open)
  defp io(_io, _dev, "read", [_, buf], _, _) when buf != nil,
    do: err("NotImplementedError", "File#read can't fill a buffer here: use what it returns (`while chunk = file.read(n)`)")

  defp io(_io, dev, "read", [n | _], _, _) when is_pid(dev) and is_integer(n) do
    case IO.binread(dev, n) do
      data when is_binary(data) -> data
      _ -> nil
    end
  end

  defp io(_io, dev, "read", [nil | _], _, _) when is_pid(dev), do: io_rest(dev)
  defp io(_io, dev, "read", [], _, _) when is_pid(dev), do: io_rest(dev)

  defp io(_io, dev, n, _, _, _) when is_pid(dev) and n in ["readline", "gets"] do
    case IO.binread(dev, :line) do
      data when is_binary(data) -> data
      _ when n == "gets" -> nil
      _ -> err("EOFError", "end of file reached")
    end
  end

  defp io(_io, dev, "seek", [off | rest], _, _) when is_pid(dev) do
    whence = case rest do [1 | _] -> :cur; [2 | _] -> :eof; [{:sym, "CUR"} | _] -> :cur; [{:sym, "END"} | _] -> :eof; _ -> :bof end
    {:ok, _} = :file.position(dev, {whence, off})
    0
  end

  defp io(_io, dev, n, [], _, _) when is_pid(dev) and n in ["pos", "tell"], do: elem(:file.position(dev, :cur), 1)
  defp io(_io, dev, "pos=", [at], _, _) when is_pid(dev) and is_integer(at) do
    if at < 0, do: err("Errno::EINVAL", "Invalid argument")
    {:ok, _} = :file.position(dev, at)
    at
  end

  defp io(io, dev, "rewind", [], _, _) when is_pid(dev), do: (:file.position(dev, :bof); _ = io; 0)

  defp io(_io, dev, n, [], _, _) when is_pid(dev) and n in ["eof?", "eof"] do
    {:ok, at} = :file.position(dev, :cur)

    case IO.binread(dev, 1) do
      data when is_binary(data) -> (:file.position(dev, {:bof, at}); false)
      _ -> true
    end
  end

  defp io(_io, dev, n, [], _, _) when is_pid(dev) and n in ["path", "to_path"], do: RuBEAM.Native.Files.device_path(dev)
  defp io(_io, dev, "size", [], _, _) when is_pid(dev), do: File.stat!(RuBEAM.Native.Files.device_path(dev)).size
  defp io(_io, dev, "close", [], _, _) when is_pid(dev), do: (File.close(dev); nil)
  defp io(_io, dev, "flock", [how], _, _) when is_pid(dev), do: RuBEAM.Native.Files.flock(dev, how)
  defp io(_io, dev, "closed?", [], _, _) when is_pid(dev), do: not Process.alive?(dev)
  defp io(_io, dev, n, [], _, _) when is_pid(dev) and n in ["inspect", "to_s"], do: "#<File:#{inspect(dev)}>"

  defp io(_io, dev, "read", [], _, _) do
    case IO.read(dev, :eof) do
      s when is_binary(s) -> s
      _ -> ""
    end
  end

  defp io(_io, dev, "each_line", [], blk, env) when blk != nil do
    Stream.repeatedly(fn -> IO.gets(dev, "") end)
    |> Enum.take_while(&is_binary/1)
    |> Enum.each(&I.call_block(blk, [&1], env))

    {:io, dev}
  end

  defp io(io, _dev, name, args, blk, env), do: generic(io, name, args, blk, env)

  defp io_rest(dev) do
    case IO.binread(dev, :eof) do
      data when is_binary(data) -> data
      _ -> ""
    end
  end

  defp forever(blk, env) do
    I.call_block(blk, [], env)
    forever(blk, env)
  end

  # Futures: a process computes once, then serves the (immutable) result to anyone.
  def spawn_future(fun) do
    pid =
      spawn(fn ->
        result =
          try do
            {:ok, fun.()}
          rescue
            e -> {:error, e, __STACKTRACE__}
          catch
            :throw, _ ->
              {:error, %RubyError{value: %Obj{class: "LocalJumpError", ivars: %{__message: "break/return from spawn"}}}, []}
          end

        serve(result)
      end)

    {:future, pid}
  end

  defp serve(result) do
    receive do
      {:get, from, ref} ->
        send(from, {ref, result})
        serve(result)
    end
  end

  def await({:future, pid}) do
    ref = make_ref()
    send(pid, {:get, self(), ref})

    receive do
      {^ref, {:ok, v}} -> v
      {^ref, {:error, e, st}} -> reraise e, st
    end
  end

  defp safely(f) do
    try do
      {:ok, f.()}
    rescue
      e -> {:error, e, __STACKTRACE__}
    end
  end

  defp unwrap({:ok, {:ok, v}}), do: v
  defp unwrap({:ok, {:error, e, st}}), do: reraise(e, st)

  # ===================================================================
  # Construction of builtin classes
  # ===================================================================

  def new_builtin("Array", [], nil, _), do: []
  def new_builtin("Array", [n | _], _, _) when is_integer(n) and n < 0, do: err("ArgumentError", "negative array size")
  def new_builtin("Array", [n | _], _, _) when is_integer(n) and n >= 0x1000000000000000, do: err("ArgumentError", "array size too big")
  def new_builtin("Array", [n], nil, _) when is_integer(n), do: List.duplicate(nil, n)
  def new_builtin("Array", [n, v], nil, _) when is_integer(n), do: List.duplicate(v, n)

  def new_builtin("Array", [a], _, _) when is_list(a), do: a
  # (an instance of a class that extends Array: UserAgent::Browsers::Chrome.new(agents))
  def new_builtin("Array", [%Obj{ivars: %{__value__: a}}], _, _) when is_list(a), do: a
  def new_builtin("Array", [n], blk, env) when is_integer(n),
    do: Enum.map(Values.to_list({:range, 0, n, true}), &yield1(blk, &1, env))

  def new_builtin("Hash", [], nil, _), do: {:hash, []}

  # A hash with a default: {:dhash, pairs, {:value, v} | {:block, blk}}. Reads of
  # missing keys return the default without storing it (a read never mutates);
  # `h[k] << x` is `h[k] = h[k] << x`, which does store.
  def new_builtin("Hash", [d], nil, _), do: {:dhash, [], {:value, d}}
  def new_builtin("Hash", [], blk, _) when blk != nil, do: {:dhash, [], {:block, blk}}

  def new_builtin("Hash", _, _, _), do: err("ArgumentError", "Hash.new takes a default value or a block")

  def new_builtin("String", [], _, _), do: ""
  def new_builtin("String", [s], _, _) when is_binary(s), do: s
  # a String subclass's value (SafeBuffer.new(other_buffer))
  def new_builtin("String", [%Obj{ivars: %{__value__: s}}], _, _) when is_binary(s), do: s
  # (encoding: / capacity: options)
  def new_builtin("String", [{:hash, _}], _, _), do: ""
  def new_builtin("String", [s, {:hash, _}], blk, env), do: new_builtin("String", [s], blk, env)
  # A bare Object.new has no state to be a value of: it's the sentinel idiom
  # (`STOP = Object.new`), which relies on identity, so each one is distinct.
  def new_builtin("Object", [], _, _), do: %Obj{class: "Object", ivars: %{__identity__: make_ref()}}
  def new_builtin(c, args, _, _), do: err("ArgumentError", "bad arguments for #{c}.new: #{length(args)}")

  # ===================================================================
  # Copy-on-write "mutators": return {return_value, new_receiver} or :none
  # ===================================================================

  # x.replace(other): the value becomes other (same type)
  # `obj.public_send(:name=, v)`: the method may update obj (a setter)
  def mutate(r, n, args, blk, env), do: mutate(r, ma(n), n, args, blk, env)

  # a large hash (Values.mh): writes and deletes by key on the map, the rest
  # on its pairs, which become a large hash again
  # `list.send(:push, 1)`: what list.push(1) does to it
  def mutate(r, n__m, _n, [m | rest], blk, env)
      when n__m in [:send, :public_send, :__send__] and not is_struct(r, Obj) and not (is_tuple(r) and elem(r, 0) == :class) and
             (is_binary(m) or (is_tuple(m) and elem(m, 0) == :sym)),
      do: mutate(r, if(is_binary(m), do: m, else: elem(m, 1)), rest, blk, env)

  def mutate({:mhash, _, _} = h, op__m, _op, [k, v], _, _) when op__m in [:"[]=", :store], do: {v, Values.mh_put(h, k, v)}

  def mutate({:mhash, _, _} = h, :delete, _, [k], nil, _) do
    case Values.mh_delete(h, k) do
      {{:ok, v}, h2} -> {v, Values.sized(h2)}
      {:error, h} -> {nil, h}
    end
  end

  def mutate({:mhash, _, _} = h, op__m, _op, [v], _, _) when op__m in [:"default=", :"default_proc="], do: {v, with_default(h, op__m, v)}
  def mutate({:mhash, m, _} = h, :shift, _, [], _, _) when map_size(m) > 0, do: (case Values.mh_shift(h) do {pair, h} -> {pair, Values.sized(h)} end)

  def mutate({:mhash, _, rev} = h, op__m, _op, others, nil, env) when op__m in [:merge!, :update] and is_list(rev),
    do: (n = merged(h, others, env); {n, n})

  def mutate({:mhash, _, rev} = h, op__m, _op, others, blk, env) when op__m in [:merge!, :update] and is_list(rev),
    do: (n = merged_by(h, others, blk, env); {n, n})

  def mutate({t, _} = h, op__m, _op, [_ | _] = others, nil, env) when t == :hash and op__m in [:merge!, :update], do: (n = merged(h, others, env); {n, n})

  def mutate({t, _}, :replace, _, [{:mhash, _, _} = o], _, _) when t == :hash, do: {o, o}
  def mutate({:mhash, _, rev}, :replace, _, [{:mhash, _, _} = o], _, _) when is_list(rev), do: {o, o}
  # (`h.merge!(big) { }`: the argument as pairs)
  def mutate({t, _} = h, op__m, op, [{:mhash, _, _} = o], blk, env) when t == :hash and op__m in [:merge!, :update, :replace], do: mutate(h, op__m, op, [Values.hn(o)], blk, env)

  def mutate({t, _} = h, :compare_by_identity, _, [], _, _) when t == :hash, do: (n = Values.identity(h); {n, n})
  def mutate({:mhash, _, _} = h, :compare_by_identity, _, [], _, _), do: (n = Values.identity(h); {n, n})
  def mutate({:mhash, _, {:id, _}} = h, :replace, op, args, blk, env), do: h |> Values.hn() |> mutate(:replace, op, args, blk, env)

  def mutate({:mhash, _, _} = h, op__m, op, args, blk, env) do
    h0 = Values.hn(h)

    case mutate(h0, op__m, op, args, blk, env) do
      {r, {:hash, _} = n} ->
        n2 = if is_list(elem(h, 2)), do: Values.mh(n), else: Values.identity(n)
        {if(r === n, do: n2, else: r), n2}

      # (made by the method without the bang: compared by identity still)
      {r, {:mhash, _, rev} = n} when is_list(rev) and not is_list(elem(h, 2)) ->
        n2 = Values.identity(n)
        {if(r === n, do: n2, else: r), n2}

      other ->
        other
    end
  end

  def mutate(%Obj{} = o, n__m, _n, [m | rest], blk, env) when n__m in [:send, :public_send, :__send__] and (is_binary(m) or is_tuple(m)) do
    name = if is_binary(m), do: m, else: elem(m, 1)

    {args, kw} =
      case Values.hn(List.last(rest)) do
        {:hash, [_ | _] = pairs} -> if Enum.all?(pairs, &match?({{:sym, _}, _}, &1)), do: {Enum.drop(rest, -1), pairs}, else: {rest, nil}
        _ -> {rest, nil}
      end

    {v, new, _} = RuBEAM.Runtime.top_mutating(env, o, name, args, kw, blk) || RuBEAM.Runtime.mutating(env, o, name, args, kw, blk)
    {v, new}
  end

  # obj.extend(M) (see Compiler.Extends)
  def mutate(%Obj{} = o, :__extend, _, mods, _, env) do
    new = Enum.reduce(Enum.reverse(mods), o, &RuBEAM.Runtime.extended(env, &2, &1))
    {new, new}
  end

  def mutate(r, :__extend, _, mods, _, env), do: (v = call(r, :extend, "extend", mods, nil, env); {v, r})

  def mutate(%Obj{} = o, :instance_variable_set, _, [n, v], _, _), do: {v, RuBEAM.Holder.put(o, String.to_atom(const_str(n)), v)}

  def mutate(%Obj{} = o, :remove_instance_variable, _, [n], _, _) do
    k = Values.existing_atom(const_str(n))
    if k == nil or not RuBEAM.Holder.key?(o.ivars, k), do: err("NameError", "instance variable #{const_str(n)} not defined for #{o.class}")
    {RuBEAM.Holder.get(o.ivars, k), RuBEAM.Holder.drop(o, k)}
  end

  def mutate(%Obj{} = e, :set_backtrace, _, [bt], _, _), do: {bt, %{e | ivars: Map.put(e.ivars, :__backtrace, bt)}}
  def mutate(a, :replace, _, [o], _, _) when is_list(a) and is_list(o), do: {o, o}
  def mutate({:hash, _}, :replace, _, [{:hash, _} = o], _, _), do: {o, o}
  def mutate(a, op__m, _op, [x], _, _) when is_list(a) and op__m in [:"<<", :push, :append],
    do: (n = a ++ [x]; {n, n})

  def mutate(a, op__m, _op, xs, _, _) when is_list(a) and op__m in [:push, :append], do: (n = a ++ xs; {n, n})
  def mutate(a, op__m, _op, xs, _, _) when is_list(a) and op__m in [:unshift, :prepend], do: (n = xs ++ a; {n, n})
  def mutate(a, :concat, _, ls, _, _) when is_list(a) and (ls == [] or is_list(hd(ls))), do: (n = a ++ Enum.concat(ls); {n, n})
  # a[1, 2] = [9] / a[0..1] = x: the span is replaced by v's elements
  def mutate(a, :"[]=", _, [i, n, v], _, _) when is_list(a) and is_integer(i) and is_integer(n), do: {v, put_span(a, assigned_span(a, i, n), v)}
  def mutate(a, :"[]=", _, [{:range, _, _, _} = r, v], _, _) when is_list(a), do: {v, put_span(a, assigned_span(a, r), v)}

  def mutate(a, :slice!, _, args, _, env) when is_list(a) do
    got = arr(a, :"[]", "[]", args, nil, env)

    sp =
      case args do
        [{:range, _, _, _} = r] -> span(length(a), r)
        [i, n] -> span(length(a), i, n)
        [i] -> span(length(a), i, 1)
      end

    if got == nil or sp == nil, do: {got, a}, else: {got, put_span(a, sp, [])}
  end

  # s[0] = x, s[1, 2] = x, s[1..] = x, s["sub"] = x, s[/re/] = x
  def mutate(s, :"[]=", _, args, _, env) when is_binary(s) and length(args) in [2, 3] do
    {at, [v]} = Enum.split(args, -1)

    case str_span(s, at, env) do
      nil -> err("IndexError", "#{if(match?([i] when is_binary(i), at), do: "string not matched", else: "index out of string")}")
      {i, n} -> (b = RuBEAM.Str.offset(s, i); e = RuBEAM.Str.offset(s, i + n); {v, binary_part(s, 0, b) <> v <> binary_part(s, e, byte_size(s) - e)})
    end
  end

  def mutate(s, :slice!, _, args, _, env) when is_binary(s) do
    case str_span(s, args, env) do
      nil -> {nil, s}
      {i, n} ->
        b = RuBEAM.Str.offset(s, i)
        e = RuBEAM.Str.offset(s, i + n)
        {binary_part(s, b, e - b), binary_part(s, 0, b) <> binary_part(s, e, byte_size(s) - e)}
    end
  end

  def mutate(s, :prepend, _, xs, _, _) when is_binary(s), do: (n = Enum.join(RuBEAM.CoreArgs.plain(xs)) <> s; {n, n})

  def mutate(a, :"[]=", _, [i, v], _, _) when is_list(a) and is_integer(i), do: {v, set_at(a, i, v)}
  def mutate(a, :pop, _, [], _, _) when is_list(a), do: {List.last(a), Enum.drop(a, -1)}
  def mutate([], :shift, _, [], _, _), do: {nil, []}
  def mutate([h | t], :shift, _, [], _, _), do: {h, t}
  def mutate(a, :shift, _, [n], _, _) when is_list(a) and is_integer(n) and n >= 0, do: Enum.split(a, n)
  def mutate(a, :pop, _, [n], _, _) when is_list(a) and is_integer(n) and n >= 0,
    do: (k = max(length(a) - n, 0); {Enum.drop(a, k), Enum.take(a, k)})
  def mutate(a, op__m, _op, [n], _, _) when is_list(a) and op__m in [:shift, :pop] and is_integer(n), do: err("ArgumentError", "negative array size")

  # with a block: its value when there's nothing to delete
  def mutate(v, :delete, _, [x], blk, env) when blk != nil and (is_list(v) or (is_tuple(v) and elem(v, 0) == :hash)) do
    found? = if is_list(v), do: Enum.any?(v, &same?(&1, x, env)), else: I.call(v, "key?", [x], nil, nil, env)
    if found?, do: mutate(v, :delete, "delete", [x], nil, env), else: {I.call_block(blk, [x], env), v}
  end

  def mutate(a, :delete, _, [x], _, env) when is_list(a) do
    case Enum.split_with(a, &same?(&1, x, env)) do
      {[], _} -> {nil, a}
      {gone, left} -> {List.last(gone), left}
    end
  end

  def mutate(a, :delete_at, _, [i], _, _) when is_list(a), do: {Enum.at(a, i), List.delete_at(a, i)}
  def mutate(a, :clear, _, [], _, _) when is_list(a), do: {[], []}
  def mutate(a, :replace, _, [b], _, _) when is_list(a) and is_list(b), do: {b, b}

  def mutate(s, op__m, _op, [x], _, env)
      when is_binary(s) and op__m in [:"<<", :concat] and
             (is_binary(x) or is_integer(x) or (is_struct(x, Obj) and is_map_key(x.ivars, :__value__))),
    do: (n = s <> appended(x, env); {n, n})

  def mutate(s, :concat, _, xs, _, env) when is_binary(s) and length(xs) != 1,
    do: (n = Enum.reduce(xs, s, &elem(mutate(&2, :concat, "concat", [&1], nil, env), 1)); {n, n})

  def mutate(a, :fill, _, args, blk, env) when is_list(a), do: (n = fill(a, args, blk, env); {n, n})

  def mutate(s, :replace, _, [x], _, _) when is_binary(s) and is_binary(x), do: {x, x}
  def mutate(s, :clear, _, [], _, _) when is_binary(s), do: {"", ""}

  # Array#insert(index, *objs): a negative index inserts after that element
  def mutate(a, :insert, _, [i | xs], _, _) when is_list(a) and is_integer(i) do
    len = length(a)
    at = if i < 0, do: len + i + 1, else: i
    if at < 0, do: err("IndexError", "index #{i} too small for array; minimum: -#{len + 1}")
    a = if at > len, do: a ++ List.duplicate(nil, at - len), else: a
    {l, r} = Enum.split(a, at)
    n = l ++ xs ++ r
    {n, n}
  end

  # String#insert(index, other): a negative index counts from the end, inserting after it
  def mutate(s, :setbyte, _, [i, b], _, _) when is_binary(s) and is_integer(i) and is_integer(b) do
    size = byte_size(s)
    at = if i < 0, do: i + size, else: i
    if at < 0 or at >= size, do: err("IndexError", "index #{i} out of string")
    <<before::binary-size(^at), _, rest::binary>> = s
    {b, <<before::binary, b, rest::binary>>}
  end

  def mutate(s, :insert, _, [i, x], _, _) when is_binary(s) and is_integer(i) and is_binary(x) do
    len = RuBEAM.Str.length(s)
    at = if i < 0, do: len + i + 1, else: i
    if at < 0 or at > len, do: err("IndexError", "index #{i} out of string")
    b = RuBEAM.Str.offset(s, at)
    n = binary_part(s, 0, b) <> x <> binary_part(s, b, byte_size(s) - b)
    {n, n}
  end

  # Hash#default= / default_proc=: switch between a plain and a defaulted hash
  def mutate({:hash, p}, op__m, _op, [v], _, _) when op__m in [:"default=", :"default_proc="], do: {v, with_default(p, op__m, v)}

  def mutate({:dhash, p, _}, op__m, _op, [v], _, _) when op__m in [:"default=", :"default_proc="], do: {v, with_default(p, op__m, v)}
  def mutate({:dhash, p, d}, op__m, _op, [k, v], _, _) when op__m in [:"[]=", :store], do: {v, {:dhash, Values.held_put(p, k, v), d}}

  # (the other's default, which it hasn't)
  def mutate({:dhash, _, _}, :replace, _, [o], _, _) when elem(o, 0) in [:hash, :mhash], do: {o, o}

  def mutate({:dhash, p, d}, op__m, op, args, blk, env) do
    case mutate(Values.whole(p), op__m, op, args, blk, env) do
      # (a method returning its receiver, `Hash.new(0).merge!(h)`: with its default too)
      {{t, _} = n, n} when t == :hash and op__m not in [:delete, :shift] -> held_twice(n, d)
      {{t, _, _} = n, n} when t == :mhash and op__m not in [:delete, :shift] -> held_twice(n, d)
      {r, n} when elem(n, 0) in [:hash, :mhash] -> {r, {:dhash, Values.holding(n), d}}
      other -> other
    end
  end

  def mutate({:hash, p}, op__m, _op, [k, v], _, _) when op__m in [:"[]=", :store], do: {v, Values.mh({:hash, Values.h_put(p, k, v)})}



  def mutate({:hash, p}, :delete, _, [k], _, _) do
    case Values.h_get(p, k) do
      {:ok, v} -> {v, {:hash, Values.h_delete(p, k)}}
      :error -> {nil, {:hash, p}}
    end
  end

  def mutate({:hash, _} = h, op__m, _op, others, nil, env) when op__m in [:merge!, :update], do: (n = merged(h, others, env); {n, n})

  def mutate({:hash, _} = h, op__m, _op, others, blk, env) when op__m in [:merge!, :update],
    do: (n = Values.mh(call(h, :merge, "merge", others, blk, env)); {n, n})

  def mutate({:hash, _}, :clear, _, [], _, _), do: {{:hash, []}, {:hash, []}}

  # obj.instance_eval { ... } / instance_exec(args) { ... }: run the block with
  # self = obj; a self-block (see the compiler) returns the updated obj
  def mutate(recv, op__m, op, args, blk, env) when op__m in [:instance_eval, :instance_exec] and blk != nil do
    bargs = if op == "instance_eval", do: [recv], else: args

    RuBEAM.Runtime.on_self(env, recv, blk, bargs)
  end

  # obj.instance_eval("source", file, line): a file that's a DSL (importmap.rb)
  def mutate(%Obj{} = o, :instance_eval, _, [src | at], nil, %{program: %{main: _}} = env) when is_binary(src),
    do: RuBEAM.Eval.instance_eval(env, o, src, to_string(Enum.at(at, 0) || "(eval)"), Enum.at(at, 1) || 1)

  # an instance of `class X < Hash` (or Array/String): builtin methods act on the value
  def mutate(%Obj{ivars: %{__value__: v}} = o, op__m, op, args, blk, env) do
    case mutate(v, op__m, op, args, blk, env) do
      :none -> :none
      {ret, new} -> {if(ret === new, do: put_value(o, new), else: ret), put_value(o, new)}
    end
  end

  def mutate(%Obj{} = o, _op__m, op, [v], _, env) do
    if String.ends_with?(op, "=") do
      attr = String.trim_trailing(op, "=")

      case I.find_in_chain(o.class, env.program, fn k -> List.keyfind(k.attrs, attr, 0) end) do
        {_, :accessor} ->
          {v, RuBEAM.Holder.put(o, String.to_atom("@" <> attr), v)}

        {_, :reader} ->
          err("ImmutableError", "#{attr} is an attr_reader; use attr_accessor for copy-on-write `obj.#{attr} = ...`, or with(#{attr}: ...)")

        nil ->
          :none
      end
    else
      bang(o, op, [v], nil, env)
    end
  end

  # delete_if/keep_if: reject!/select! that always return the receiver
  def mutate(r, op__m, op, [], blk, env) when op__m in [:delete_if, :keep_if] and blk != nil and (is_list(r) or is_tuple(r)) do
    n = I.call(r, if(op == "delete_if", do: "reject", else: "select"), [], nil, blk, env)
    {n, n}
  end

  def mutate({:hash, p} = h, :shift, _, [], _, _) do
    case Values.to_list(h) do
      [] -> {nil, h}
      [[k, v] | _] -> {[k, v], {:hash, Values.h_delete(p, k)}}
    end
  end

  def mutate({:hash, _}, :replace, _, [{:dhash, _, _} = o], _, _), do: {o, o}

  # (without a block: the elements, an array standing in for the enumerator)
  def mutate(r, _, op, [], nil, _)
      when op in ~w(select! filter! reject! keep_if delete_if map! collect! sort_by!) and (is_list(r) or (is_tuple(r) and elem(r, 0) == :hash)),
      do: {{:enum, Values.to_list(r), "each"}, r}

  # (`a.concat(obj)`, of an obj with to_ary: again with the array)
  def mutate(recv, op__m, op, [_ | _] = args, blk, env)
      when op__m in [:"<<", :concat, :replace, :insert, :"[]=", :pop, :shift, :delete_at, :prepend, :setbyte, :merge!, :update] and not is_struct(recv) do
    case RuBEAM.CoreArgs.converted(recv, op, args, env) do
      nil -> bang(recv, op, args, blk, env)
      new -> mutate(recv, op__m, op, new, blk, env)
    end
  end

  def mutate(recv, _op__m, op, args, blk, env), do: bang(recv, op, args, blk, env)

  # what `<<` adds: an Integer is a codepoint
  defp appended(x, _env) when is_integer(x) and x in 0..0x10FFFF and x not in 0xD800..0xDFFF, do: <<x::utf8>>
  defp appended(x, _env) when is_integer(x), do: err("RangeError", if(x < 0, do: "#{x} out of char range", else: "invalid codepoint 0x#{Integer.to_string(x, 16)} in UTF-8"))
  defp appended(x, env), do: str(x, env)

  # Array#fill: (value), or a block given each index, then (start, length) or a range
  defp fill(a, args, blk, env) do
    {least, most} = if blk, do: {0, 2}, else: {1, 3}
    n = length(args)
    if n < least or n > most, do: err("ArgumentError", "wrong number of arguments (given #{n}, expected #{least}..#{most})")
    {value, at} = if blk, do: {nil, args}, else: {hd(args), tl(args)}
    len = length(a)
    from = fn i -> (i = RuBEAM.CoreArgs.int(i || 0, env); if(i < 0, do: max(0, i + len), else: i)) end

    {start, count} =
      case at do
        [{:range, lo, _, _} = r] ->
          if (lo || 0) < -len, do: err("RangeError", "#{insp(r, env)} out of range")
          span(len, r)

        [i, c] when c != nil ->
          {from.(i), RuBEAM.CoreArgs.int(c, env)}

        _ ->
          s = from.(List.first(at))
          {s, len - s}
      end

    if start + count >= 0x1000000000000000, do: err("ArgumentError", "argument too big")

    if count <= 0 do
      a
    else
      new = if blk, do: Enum.map(start..(start + count - 1), &yield1(blk, &1, env)), else: List.duplicate(value, count)
      Enum.take(a, start) ++ List.duplicate(nil, max(0, start - len)) ++ new ++ Enum.drop(a, start + count)
    end
  end

  # {start, count} of an index, start+length or range in n elements; nil outside
  defp span(n, {:range, a, b, ex}) do
    s = if (a || 0) < 0, do: a + n, else: a || 0
    e = cond do
      b == nil -> n - 1
      b < 0 -> b + n
      true -> b
    end
    # (a start still before the first element: nil, not counted from the end twice)
    if s >= 0, do: span(n, s, max(0, e - s + if(ex and b != nil, do: 0, else: 1)))
  end

  defp span(n, i, c) do
    i = if i < 0, do: i + n, else: i
    if i < 0 or c < 0, do: nil, else: {i, c}
  end

  defp slice_span(a, len, {i, n}) when i <= len, do: Enum.slice(a, i, n)
  defp slice_span(_, _, _), do: nil

  # the span `a[i, n] = v` and `a[range] = v` write to: before the first element is an error
  defp assigned_span(_, _i, n) when n < 0, do: err("IndexError", "negative length (#{n})")
  defp assigned_span(a, i, n), do: span(length(a), i, n) || err("IndexError", "index #{i} too small for array; minimum: -#{length(a)}")

  defp assigned_span(a, {:range, from, to, ex} = r),
    do: span(length(a), r) || err("RangeError", "#{from}#{if ex, do: "...", else: ".."}#{to} out of range")

  defp put_span(a, {i, c}, v) do
    v = if is_list(v), do: v, else: [v]
    pad = List.duplicate(nil, max(0, i - length(a)))
    Enum.take(a, i) ++ pad ++ v ++ Enum.drop(a, i + c)
  end

  defp str_span(s, [x | _] = at, env) when is_binary(x) or (is_tuple(x) and elem(x, 0) == :regex) do
    with got when is_binary(got) <- call(s, :"[]", "[]", at, nil, env),
         i when is_integer(i) <- call(s, :index, "index", [x], nil, env),
         do: {i, RuBEAM.Str.length(got)}
  end

  defp str_span(s, at, _env) do
    len = RuBEAM.Str.length(s)

    sp =
      case at do
        [{:range, _, _, _} = r] -> span(len, r)
        [i, n] -> span(len, i, n)
        [i] -> if i < len and i >= -len, do: span(len, i, 1)
      end

    with {i, n} <- sp, do: if(i <= len, do: {i, n})
  end

  defp split3(s, i, m) do
    b = RuBEAM.Str.offset(s, i)
    e = b + byte_size(m)
    [binary_part(s, 0, b), m, binary_part(s, e, byte_size(s) - e)]
  end

  defp bang(recv, op, args, blk, env) do
    if String.ends_with?(op, "!") do
      n = I.call(recv, String.trim_trailing(op, "!"), args, nil, blk, env)
      # like Ruby, String bangs (and uniq!/compact!/…) return nil when nothing changed
      # (these return self whether they changed it or not)
      # (a Hash of more than a few keys comes back in its other form)
      unchanged? = (n == recv or (is_tuple(n) and elem(n, 0) == :mhash and Values.hn(n) == recv)) and ((is_binary(recv) and op not in ~w(reverse! scrub! succ! next! unicode_normalize! encode!)) or op in ~w(uniq! compact! flatten! reject! select! filter!))
      {if(unchanged?, do: nil, else: n), n}
    else
      :none
    end
  end

  defp ary(l, _env) when is_list(l), do: l
  # an instance of a class that extends Array
  defp ary(%Obj{ivars: %{__value__: l}}, _env) when is_list(l), do: l

  defp ary(%Obj{} = o, env) do
    if I.user_method(o, "to_ary", env.program, false), do: I.call(o, "to_ary", [], nil, nil, env)
  end

  defp ary(_, _), do: nil

  # the elements that are instances of a class that extends Array, as arrays
  defp plain_rows(a), do: Enum.map(a, &plain_row/1)
  defp plain_row(%Obj{ivars: %{__value__: l}}) when is_list(l), do: plain_rows(l)
  defp plain_row(x), do: x

  # Hash's methods that read keys as its own `[]` does (not a subclass's)
  defp read_keys(h, :values_at, ks, env), do: Enum.map(ks, &call(h, :"[]", "[]", [&1], nil, env))
  defp read_keys(h, :to_proc, [], env), do: fn [k | _] -> call(h, :"[]", "[]", [k], nil, env) end

  defp read_keys(h, :dig, [k | rest], env) do
    v = call(h, :"[]", "[]", [k], nil, env)
    if rest == [] or v == nil, do: v, else: I.call(v, "dig", rest, nil, nil, env)
  end

  defp dhash_default(_h, {:value, v}, _k, _env), do: v
  defp dhash_default(h, {:block, blk}, k, env), do: I.call_block(blk, [h, k], env)

  # (seven bytes at a time, a small integer: String#blank? asks it of every
  # string it's given)
  defp ascii_only?(<<w::56, rest::binary>>) when Bitwise.band(w, 0x80808080808080) == 0, do: ascii_only?(rest)
  defp ascii_only?(<<c, rest::binary>>) when c < 128, do: ascii_only?(rest)
  defp ascii_only?(<<>>), do: true
  defp ascii_only?(_), do: false

  defp list_at([h | _], 0), do: h
  defp list_at([_ | t], i), do: list_at(t, i - 1)
  defp list_at([], _), do: nil

  defp set_at(a, i, v) do
    len = length(a)
    i = if i < 0, do: i + len, else: i

    cond do
      i < 0 -> err("IndexError", "index #{i - len} too small for array")
      i < len -> List.replace_at(a, i, v)
      true -> a ++ List.duplicate(nil, i - len) ++ [v]
    end
  end

  # ===================================================================
  # Method dispatch on builtin values
  # ===================================================================

  @mutators ~w(<< push append unshift prepend concat replace pop shift delete delete_at delete_if keep_if clear insert
               store update fill instance_eval instance_exec instance_variable_set remove_instance_variable set_backtrace
               send public_send __send__ __extend compare_by_identity)

  @doc "Can a method of this name change a builtin value (see mutate/5)?"
  def mutator?(name),
    do: name in @mutators or RuBEAM.MethodTables.core_bang?(name) or RuBEAM.Mutation.undefined_bang?(name) or String.ends_with?(name, "=")

  # Entry points for compiled code that already knows the receiver's type.
  # what a comparison's error shows of the other side: a number, a symbol, nil, true
  # or false itself, else its class
  def compared(b, env) when is_number(b) or is_atom(b), do: insp(b, env)
  def compared({:sym, _} = b, env), do: insp(b, env)
  def compared(b, _), do: Values.shown_class(Values.class_of(b))

  # Many clauses take an argument of any class and fail inside, in Elixir's
  # words: what Ruby does is found out then (CoreArgs), so a call that works
  # pays for the `try` alone, and one without arguments not even that.
  defmacrop checked({f, _, [r, ma, name, args, blk, env]}) do
    quote do
      case unquote(args) do
        [] ->
          unquote(f)(unquote(r), unquote(ma), unquote(name), [], unquote(blk), unquote(env))

        _ ->
          try do
            unquote(f)(unquote(r), unquote(ma), unquote(name), unquote(args), unquote(blk), unquote(env))
          catch
            :error, e when not is_struct(e, RubyError) ->
              RuBEAM.CoreArgs.crashed(unquote(r), unquote(name), unquote(args), unquote(env), e, __STACKTRACE__, &call(unquote(r), unquote(ma), unquote(name), &1, unquote(blk), unquote(env)))
          end
      end
    end
  end

  # (a Hash with many keys is a large one, whoever makes it: its reads cost the same as a small one's)
  @compile {:inline, made: 1}
  defp made({:hash, _} = h), do: Values.mh(h)
  defp made(v), do: v

  def str_call(s, name, args, blk, env), do: str_call(s, ma(name), name, args, blk, env)
  def arr_call(a, name, args, blk, env), do: arr_call(a, ma(name), name, args, blk, env)
  # (the name's atom given by the compiler, which knows it: no lookup per call)
  def str_call(s, ma, name, args, blk, env), do: checked(string(s, ma, name, args, blk, env))
  def arr_call(a, ma, name, args, blk, env), do: made(checked(arr(a, ma, name, args, blk, env)))
  def hsh_call({:hash, _} = h, :merge, _, others, nil, env), do: merged(h, others, env)
  def hsh_call(h, ma, name, args, blk, env), do: made(checked(hsh(h, ma, name, mh_args(ma, args), blk, env)))

  # Object methods that act on the object itself, not on a value subclass's value
  # (method_missing, respond_to_missing?: what `super` in the class's own reaches)
  @value_obj_methods ~w(method_missing respond_to_missing? class is_a? kind_of? instance_of? object_id instance_variables instance_variable_get
                        instance_variable_set instance_variable_defined? send public_send __send__ method public_method methods
                        respond_to? tap then yield_self __rubeam_tap itself freeze frozen? nil? with singleton_class extend
                        instance_exec instance_eval define_singleton_method equal? display)

  # --- Method objects {:method, receiver, name} -------------------------------
  defp meth({:method, r, n}, c__m, _c, args, blk, env) when c__m in [:call, :"()", :"[]", :"===", :yield], do: RuBEAM.Runtime.send_call(env, r, n, args, nil, blk)
  defp meth(m, :to_proc, _, [], _, _), do: m
  defp meth({:method, _, n}, :name, _, [], _, _), do: {:sym, n}
  # (nil, as for a method that isn't written in Ruby, and as a Proc's here)
  defp meth({:method, _, _}, :source_location, _, [], _, _), do: nil
  defp meth({:method, r, _}, :receiver, _, [], _, _), do: r
  # (what super_method gave: only read, as a call goes by the name)
  defp meth({:unbound_method, _, n, {:above, c}}, bind, _, _, _, _) when bind in [:bind, :bind_call],
    do: err("NotImplementedError", "#{c}##{n} from super_method can be asked for its owner, parameters and arity, not called: call `super` in the method above it")

  defp meth({:unbound_method, "Kernel", n, :builtin}, :bind_call, _, [r | args], blk, env), do: RuBEAM.Runtime.obj_builtin(env, r, n, args, nil, blk)
  defp meth({:unbound_method, c, n, :builtin}, bind, _, [r | args], blk, env) when bind in [:bind, :bind_call] do
    cond do
      not Values.is_a?(r, c, env.program) -> err("TypeError", "bind argument must be an instance of #{c}")
      RuBEAM.Mutation.mutator?(n) -> err("NotImplementedError", "#{c}##{n} called through a method object: what it changes would be lost. Call it on the object")
      bind == :bind_call -> RuBEAM.Runtime.obj_builtin(env, r, n, args, nil, blk)
      match?(%Obj{}, r) and I.user_method(r, n, env.program, true) != nil -> err("NotImplementedError", "#{c}##{n} bound to an object whose class has its own: use bind_call")
      true -> {:method, r, n}
    end
  end

  # (the method it was taken from, also where the receiver's class has another by that name)
  defp meth({:unbound_method, c, n, m} = um, bind, _, [r | args], blk, env) when bind in [:bind, :bind_call] do
    own? = with(own when own != nil <- I.user_method(r, n, env.program, true), do: RuBEAM.MethodCache.plain(own)) in [nil, RuBEAM.MethodCache.plain(m)]
    # (a module's methods go on any object)
    fits? = fn c -> match?(%{module?: true}, env.program.classes[c]) or Values.is_a?(r, c, env.program) end

    cond do
      not fits?.(c) and not fits?.(elem(meth(um, :owner, "owner", [], nil, env), 1)) ->
        err("TypeError", "bind argument must be an instance of #{elem(meth(um, :owner, "owner", [], nil, env), 1)}")

      own? and bind == :bind -> {:method, r, n}
      own? -> I.call(r, n, args, nil, blk, env)
      bind == :bind -> err("NotImplementedError", "#{c}##{n} bound to an object whose class has its own: use bind_call")
      true -> I.invoke_value(RuBEAM.MethodCache.plain(m), r, args, nil, blk, env)
    end
  end

  defp meth({:unbound_method, _, _, {:above, c}}, :owner, _, [], _, _), do: {:class, c}
  defp meth({:unbound_method, c, _, _}, :owner, _, [], _, _) when c in ["Kernel", "BasicObject"], do: {:class, c}
  defp meth({:unbound_method, "BasicObject", _, _}, :parameters, _, [], _, _), do: []
  defp meth({:unbound_method, "BasicObject", "initialize", :builtin}, :arity, _, [], _, _), do: 0
  defp meth({:unbound_method, _, n, _}, :name, _, [], _, _), do: {:sym, n}

  defp meth({:unbound_method, c, n, k}, m, name, [], blk, env) when m in [:owner, :parameters, :arity],
    do: meth({:method, %Obj{class: (case k do {:above, at} -> at; _ -> c end)}, n}, m, name, [], blk, env)

  # The next class or module up that has one: nil when there's none. (A built-in
  # `initialize` takes anything.)
  defp meth({:unbound_method, _, _, :builtin}, :super_method, _, [], _, _), do: nil

  defp meth({:unbound_method, c, n, _} = m, :super_method, _, [], _, env) do
    {:class, owner} = meth(m, :owner, "owner", [], nil, env)

    case Values.ancestors(c, env.program) |> Enum.drop_while(&(&1 != owner)) |> Enum.drop(1) |> Enum.find(&defines?(&1, n, env)) do
      nil when n == "initialize" -> {:unbound_method, "BasicObject", n, :builtin}
      nil -> if RuBEAM.MethodTables.responds?("Object", n) == true, do: err("NotImplementedError", "super_method: the next #{n} is Object's own, which has no method object here")
      k -> {:unbound_method, c, n, {:above, k}}
    end
  end

  defp meth({:method, r, n}, :super_method, _, [], _, _),
    do: err("NotImplementedError", "super_method of #{Values.describe(r)}'s #{n}: a method object is called by its name. Call `super` in the method, or ask #{Values.class_of(r)}.instance_method(:#{n})")

  # the class or module whose body defines it; a class's own method is its singleton
  # class's (an extended module's too)
  defp meth({:method, {:class, c}, n}, :owner, _, [], _, env) do
    case defining(c, env, &(is_map_key(&1.smethods, n) or is_map_key(RuBEAM.Runtime.dyn_table(env.program.main, RuBEAM.Runtime.singleton_key(&1.name)), n))) do
      nil -> {:class, "Class"}
      k -> {:class, "#<Class:#{k}>"}
    end
  end

  defp meth({:method, r, n}, :owner, _, [], _, env) do
    dyn? = &is_map_key(RuBEAM.Runtime.dyn_table(env.program.main, &1), n)
    c = defining(Values.class_of(r), env, &(is_map_key(&1.methods, n) or dyn?.(&1.name) or attr?(&1, n))) || Values.class_of(r)
    k = env.program.classes[c]

    # (a module's methods are copied into the class that includes it, which has only the
    # names of its own)
    static? = k != nil and is_map_key(k.methods, n) and not k.module? and not dyn?.(c)
    own? = static? and n in (k.own || [])
    {:class, (static? && Enum.find(Values.ancestors(c, env.program), &((own? and &1 == c) or module_method?(env.program.classes[&1], n)))) || c}
  end

  defp meth({:method, r, n}, :parameters, _, [], _, env) do
    for {k, name} <- method_params(r, n, env), do: if(name, do: [{:sym, Atom.to_string(k)}, {:sym, name}], else: [{:sym, Atom.to_string(k)}])
  end

  defp meth({:method, r, n}, :arity, _, [], _, env) do
    kinds = Enum.map(method_params(r, n, env), &elem(&1, 0))
    req = Enum.count(kinds, &(&1 == :req)) + if(:keyreq in kinds, do: 1, else: 0)
    optional? = :opt in kinds or :rest in kinds or (:keyreq not in kinds and (:key in kinds or :keyrest in kinds))
    if optional?, do: -req - 1, else: req
  end

  defp meth({:method, r, n}, c__m, _c, [], _, _) when c__m in [:inspect, :to_s], do: "#<Method: #{Values.class_of(r)}##{n}>"
  defp meth(m, :"==", _, [o], _, _), do: m == o
  defp meth(m, c__m, c, args, blk, env), do: generic(m, c__m, c, args, blk, env)

  # in its own body, or at run time: not what a class got from a module
  defp defines?(c, n, env) do
    k = env.program.classes[c]
    is_map_key(RuBEAM.Runtime.dyn_table(env.program.main, c), n) or (k != nil and (module_method?(k, n) or (not k.module? and (n in (k.own || []) or attr?(k, n)))))
  end

  defp module_method?(%{module?: true} = k, n), do: n in (k.own || []) or is_map_key(k.privates || %{}, n)
  defp module_method?(_, _), do: false

  # (builtin methods: `*`, as for C functions with optional arguments)
  defp method_params(r, n, env) do
    {c, key} = if match?({:class, _}, r), do: {elem(r, 1), :sparams}, else: {Values.class_of(r), :params}

    Enum.find_value(Values.ancestors(c, env.program), [rest: nil], fn a ->
      dyn_params(env.program.main, if(key == :sparams, do: RuBEAM.Runtime.singleton_key(a), else: a), n) ||
        (is_map_key(env.program.classes, a) && Values.unz(Map.get(env.program.classes[a], key))[n])
    end)
  end

  # (compiled from text at run time: its module has them)
  defp dyn_params(main, c, n) do
    with %{^n => {:fn, mod, fun, _}} <- RuBEAM.Runtime.dyn_table(main, c), {:module, _} <- Code.ensure_loaded(mod), true <- function_exported?(mod, :__rb_params, 0) do
      mod.__rb_params()[fun]
    else
      _ -> nil
    end
  end


  # --- Float::NAN ({:nan}) ----------------------------------------------------
  defp nan(n__m, _n, [], _, _) when n__m in [:to_s, :inspect], do: "NaN"
  defp nan(n__m, _n, [], _, _) when n__m in [:"-@", :"+@", :to_f, :abs], do: {:nan}
  defp nan(n__m, _n, [], _, _) when n__m in [:nan?, :real?], do: true
  defp nan(:infinite?, _, [], _, _), do: nil
  defp nan(n__m, _n, [], _, _) when n__m in [:finite?, :zero?, :integer?, :positive?, :negative?], do: false
  defp nan(n__m, _n, [], _, _) when n__m in [:to_i, :floor, :ceil, :round, :truncate, :to_r], do: err("FloatDomainError", "NaN")
  defp nan(n__m, _n, [], _, _) when n__m in [:hash, :object_id], do: :erlang.phash2({:nan})
  defp nan(n__m, _n, [_], _, _) when n__m in [:==, :===, :eql?], do: false
  defp nan(:equal?, _, [b], _, _), do: b == {:nan}
  defp nan(:!=, _, [_], _, _), do: true
  defp nan(:"<=>", _, [_], _, _), do: nil
  defp nan(n__m, _n, [b], _, _) when n__m in [:+, :-, :*, :/, :%, :**, :fdiv, :modulo] and (is_number(b) or b in @floats), do: {:nan}
  defp nan(n__m, _n, [b], _, _) when n__m in [:<, :>, :<=, :>=] and (is_number(b) or b in @floats), do: false
  defp nan(n__m, n, args, blk, env), do: generic({:nan}, n__m, n, args, blk, env)

  defp with_nan(n) when n in ["+", "-", "*", "/", "%", "**", "fdiv", "modulo"], do: {:nan}
  defp with_nan("<=>"), do: nil
  defp with_nan("!="), do: true
  defp with_nan(_), do: false

  # --- Float::INFINITY (:infinity / :neg_infinity) ---------------------------
  defp neg_inf(:infinity), do: :neg_infinity
  defp neg_inf(:neg_infinity), do: :infinity
  defp sign_of(x) when x in [:infinity], do: 1
  defp sign_of(x) when x in [:neg_infinity], do: -1
  defp sign_of(x) when is_number(x), do: if(x < 0, do: -1, else: if(x > 0, do: 1, else: 0))

  defp inf(i, n__m, _n, [], _, _) when n__m in [:to_s, :inspect], do: if(i == :infinity, do: "Infinity", else: "-Infinity")
  defp inf(i, :"-@", _, [], _, _), do: neg_inf(i)
  defp inf(i, n__m, n, [], _, _) when n__m in [:"+@", :to_f, :abs], do: if(n == "abs", do: :infinity, else: i)
  defp inf(i, :infinite?, _, [], _, _), do: sign_of(i)
  defp inf(_, :real?, _, [], _, _), do: true
  defp inf(_, n__m, _n, [], _, _) when n__m in [:finite?, :nan?, :zero?, :integer?], do: false
  defp inf(i, :positive?, _, [], _, _), do: i == :infinity
  defp inf(i, :negative?, _, [], _, _), do: i == :neg_infinity
  defp inf(i, n__m, _n, [], _, _) when n__m in [:to_i, :floor, :ceil, :round, :truncate, :to_r],
    do: err("FloatDomainError", if(i == :infinity, do: "Infinity", else: "-Infinity"))

  defp inf(i, :class, _, [], _, _), do: (_ = i; {:class, "Float"})
  defp inf(i, n__m, _n, [], _, _) when n__m in [:hash, :object_id], do: :erlang.phash2(i)
  defp inf(i, :"<=>", _, [b], _, env) when is_number(b) or b in [:infinity, :neg_infinity], do: I.compare(i, b, env)
  defp inf(_, :"<=>", _, [_], _, _), do: nil
  defp inf(i, op__m, op, [b], _, env) when op__m in ~w(< > <= >=)a and (is_number(b) or b in [:infinity, :neg_infinity]), do: cmp_op(op, I.compare(i, b, env))
  defp inf(i, op__m, _op, [b], _, _) when op__m in [:"==", :"===", :eql?, :equal?], do: i == b
  defp inf(i, :"!=", _, [b], _, _), do: i != b
  defp inf(i, :+, _, [b], _, _) when b in [:infinity, :neg_infinity] and b != i, do: {:nan}
  defp inf(i, :-, _, [i], _, _), do: {:nan}
  defp inf(_, :/, _, [b], _, _) when b in [:infinity, :neg_infinity], do: {:nan}
  defp inf(_, :*, _, [b], _, _) when is_number(b) and b == 0, do: {:nan}
  defp inf(i, :*, _, [b], _, _) when b in [:infinity, :neg_infinity], do: if(i == b, do: :infinity, else: :neg_infinity)
  defp inf(_, :%, _, [b], _, _) when is_number(b) or b in [:infinity, :neg_infinity], do: {:nan}
  defp inf(i, :"+", _, [b], _, _) when is_number(b) or b == i, do: i
  defp inf(i, :"-", _, [b], _, _) when is_number(b) or b != i, do: i
  defp inf(i, :"*", _, [b], _, _) when is_number(b) and b != 0, do: if(sign_of(b) < 0, do: neg_inf(i), else: i)
  defp inf(i, :"/", _, [b], _, _) when is_number(b), do: if(sign_of(b) < 0, do: neg_inf(i), else: i)
  defp inf(i, n__m, n, args, blk, env) when n__m in [:clamp, :between?, :coerce, :fdiv, :divmod], do: generic(i, n__m, n, args, blk, env)
  defp inf(i, n__m, n, args, blk, env), do: generic(i, n__m, n, args, blk, env)

  defp num_inf(a, op, i, env) when op in ~w(< > <= >=), do: cmp_op(op, I.compare(a, i, env))
  defp num_inf(a, "<=>", i, env), do: I.compare(a, i, env)
  defp num_inf(_, op, _, _) when op in ["==", "===", "eql?", "equal?"], do: false
  defp num_inf(_, "!=", _, _), do: true
  defp num_inf(_, "+", i, _), do: i
  defp num_inf(_, "-", i, _), do: neg_inf(i)
  defp num_inf(a, "*", _, _) when a == 0, do: {:nan}
  defp num_inf(a, "*", i, _), do: if(a < 0, do: neg_inf(i), else: i)
  defp num_inf(_, "/", _, _), do: 0.0
  defp num_inf(a, n, i, env), do: num(a, n, [i], nil, env)

  defp cmp_op("<", c), do: c < 0
  defp cmp_op(">", c), do: c > 0
  defp cmp_op("<=", c), do: c <= 0
  defp cmp_op(">=", c), do: c >= 0

  # what a large hash answers without its pairs (the clauses for {:mhash, …}, and dup's: the same value)
  defp on_map?({:mhash, _, _}, n, _, _) when n in [:key?, :has_key?, :include?, :member?, :fetch, :compare_by_identity, :compare_by_identity?], do: true
  defp on_map?({:mhash, _, _}, n, [], nil) when n in [:count, :dup, :clone, :keys, :values, :first, :any?, :default, :default_proc], do: true
  defp on_map?({:mhash, _, _}, n, [], nil) when n in [:to_h, :to_hash], do: true
  defp on_map?({:mhash, _, _}, n, _, blk) when n in [:each, :each_pair, :each_with_index, :each_slice, :each_cons, :each_entry, :reverse_each, :each_key, :each_value] and blk != nil, do: true
  defp on_map?({:mhash, _, rev}, :merge, _, nil) when is_list(rev), do: true
  defp on_map?(_, _, _, _), do: false

  # (a Hash's form goes by its size: two objects with the same pairs in the same order are the same term)
  def put_value(%Obj{ivars: iv} = o, v), do: %{o | ivars: Map.put(iv, :__value__, Values.sized(v))}

  # a method returning its receiver (each, merge!, ...) returns the object. The
  # others return a plain Array, Hash or String, also when it's equal to what
  # the object holds (`MyArray[1, 2].sort`)
  @returns_self ~w(to_hash each each_entry each_with_index each_with_object each_index each_pair each_key each_value each_slice each_cons
                   each_char each_byte each_line each_codepoint each_grapheme_cluster reverse_each permutation combination
                   repeated_combination repeated_permutation freeze itself +@ -@ dedup compare_by_identity force_encoding
                   << push append unshift prepend concat replace clear insert fill store update delete_if keep_if setbyte bytesplice
                   append_as_bytes rehash)
  defp value_result(o, v, name, ret) when ret === v,
    do: if(name in @returns_self or String.ends_with?(name, "!"), do: o, else: if(name in ~w(dup clone merge) or (name == "compact" and is_tuple(v)), do: put_value(o, ret), else: ret))

  defp value_result(o, _v, name, ret) when name in ~w(dup clone), do: put_value(o, ret)
  # (a Hash subclass's merge and compact give its own class, with its default)
  defp value_result(o, {:dhash, _, d}, name, ret) when name in ~w(merge compact) and elem(ret, 0) in [:hash, :mhash], do: put_value(o, {:dhash, Values.holding(ret), d})
  defp value_result(o, v, name, ret) when name in ~w(merge compact) and is_tuple(v), do: put_value(o, ret)
  defp value_result(_o, _v, _name, ret), do: ret

  defp value_copied(%Obj{} = copy, o, "dup", env), do: RuBEAM.Runtime.copied(env, copy, o, "initialize_dup")
  defp value_copied(%Obj{} = copy, o, "clone", env), do: RuBEAM.Runtime.copied(env, copy, o, "initialize_clone")
  defp value_copied(ret, _o, _name, _env), do: ret

  # the method's name as an atom, to select a clause on (a jump, where a string
  # is compared with one clause after another): nil when no atom has that name,
  # as then no clause names it either (and none is made from outside input)
  @doc false
  # (the names a Rails request turns into atoms most, counted on /posts and the
  # index's render, matched as binaries: ~9 ns, where the atom table's lookup
  # is ~30. A name not listed costs what it did)
  @common_names ~w([] []= to_s == === != frozen? freeze object_id name dup + - * << superclass
                   instance_variable_set instance_variable_get instance_variables respond_to? owner method
                   to_a const_get is_a? empty? instance_of? then concat uniq! uniq key? default default=
                   default_proc send match? update select any? to_hash each_key)
  for n <- @common_names, do: def(ma(unquote(n)), do: unquote(String.to_atom(n)))

  def ma(n) when is_binary(n) do
    :erlang.binary_to_existing_atom(n, :utf8)
  rescue
    ArgumentError -> nil
  end

  def ma(n), do: n

  # (the walk of the ancestors is most of an `allocate`)
  defp holder?(c, %{main: _} = program), do: RuBEAM.MethodCache.static(program, {:holder?, c}, fn -> "RuBEAM::Holder" in Values.ancestors(c, program) end)
  defp holder?(c, program), do: "RuBEAM::Holder" in Values.ancestors(c, program)

  # a Hash method's hash arguments (`h == other`, `h.merge(other)`) as pairs. (Not a key, `h.fetch(other)`, which is
  # looked for as it is)
  @hash_args [:"==", :"!=", :eql?, :"<=", :"<", :">=", :">", :merge, :transform_keys, :replace, :update, :merge!]
  defp mh_args(n, [_ | _] = args) when n in @hash_args, do: Enum.map(args, &Values.hn/1)
  defp mh_args(_, args), do: args

  def call(r, n, args, blk, env), do: call(r, ma(n), n, args, blk, env)

  # a large hash (Values.mh): reads by key on the map, the rest on its pairs
  def call({:mhash, _, _} = h, :"[]", _, [k], _, _), do: (case Values.mh_get(h, k) do {:ok, v} -> v; _ -> nil end)
  def call({:mhash, _, rev} = h, n__m, _n, [k], _, _) when n__m in [:key?, :has_key?, :include?, :member?],
    do: Values.mh_get(h, k) != :error or (is_list(rev) and match?(%Obj{ivars: %{__value__: s}} when is_binary(s), k) and Values.mh_get(h, k.ivars.__value__) != :error)
  def call({:mhash, _, _} = h, :compare_by_identity, _, [], _, _), do: Values.identity(h)
  def call({:mhash, _, rev}, :compare_by_identity?, _, [], _, _), do: not is_list(rev)
  def call({:mhash, m, _}, n__m, _n, [], nil, _) when n__m in [:size, :length, :count], do: map_size(m)
  def call({:mhash, m, _}, :empty?, _, [], _, _), do: map_size(m) == 0

  def call({:mhash, _, _} = h, :fetch, _, [k] = args, blk, env) do
    case Values.mh_get(h, k) do
      {:ok, v} -> v
      _ when blk != nil -> yield1(blk, k, env)
      _ -> call(Values.hn(h), :fetch, "fetch", args, blk, env)
    end
  end

  def call({:mhash, _, _} = h, :fetch, _, [k, default], nil, _), do: (case Values.mh_get(h, k) do {:ok, v} -> v; _ -> default end)
  def call({:mhash, _, _} = h, n__m, _, [], nil, _) when n__m in [:dup, :clone], do: h
  def call({:mhash, _, _}, n__m, _, [], nil, _) when n__m in [:default, :default_proc], do: nil
  def call({:mhash, m, _}, :any?, _, [], nil, _), do: map_size(m) > 0
  def call({:mhash, _, _} = h, :keys, _, [], nil, _), do: Values.mh_keys(h)
  def call({:mhash, m, _} = h, :values, _, [], nil, _), do: Enum.map(Values.mh_keys(h), &:erlang.map_get(&1, m))

  def call({:mhash, m, _} = h, :first, _, [], nil, _) when map_size(m) > 0 do
    k = hd(Values.mh_keys(h))
    [k, :erlang.map_get(k, m)]
  end

  def call({:mhash, m, _} = h, n__m, _, [], blk, env) when n__m in [:each, :each_pair] and blk != nil,
    do: (Enum.each(Values.mh_keys(h), &I.call_block(blk, [[&1, :erlang.map_get(&1, m)]], env)); h)

  def call({:mhash, _, rev} = h, :merge, _, others, nil, env) when is_list(rev), do: merged(h, others, env)

  def call({:mhash, _, _} = h, n__m, _, [], nil, _) when n__m in [:to_h, :to_hash, :freeze, :itself], do: h
  # (what any Hash answers, whatever is in it)
  def call({:mhash, _, _}, n__m, n, args, nil, env) when n__m in [:is_a?, :kind_of?, :instance_of?, :class, :nil?, :respond_to?, :frozen?], do: call({:hash, []}, n__m, n, args, nil, env)
  def call({:mhash, _, _} = h, :values_at, _, ks, _, _), do: Enum.map(ks, &(case Values.mh_get(h, &1) do {:ok, v} -> v; _ -> nil end))
  def call({:mhash, _, _} = h, n__m, _, args, nil, env) when (n__m == :dig and args != []) or (n__m == :to_proc and args == []), do: read_keys(h, n__m, args, env)
  def call({:mhash, _, _} = h, :fetch_values, _, ks, blk, env), do: Enum.map(ks, &call(h, :fetch, "fetch", [&1], blk, env))
  def call({:mhash, _, _} = h, :slice, _, ks, _, _), do: made({:hash, for(k <- Enum.uniq(ks), pair <- [Values.held_find(h, k)], pair != nil, do: pair)})
  # (these give their receiver, as it is: an object that holds it is told by that)
  def call({:mhash, _, _} = h, n__m, n, args, blk, env) when blk != nil and n__m in [:each_with_index, :each_slice, :each_cons, :each_entry, :reverse_each, :each_key, :each_value],
    do: (call(Values.hn(h), n__m, n, args, blk, env); h)

  def call({:mhash, _, _} = h, name__m, name, args, blk, env), do: call(Values.hn(h), name__m, name, args, blk, env)

  # The calls a Rails request makes most, answered before the per-type clause
  # lists: those are matched one clause at a time on the method's name, so
  # reaching a method costs 100-300 ns. Each does what its clause below does.
  def call(s, n__m, _n, [], _, _) when is_binary(s) and n__m in [:to_s, :to_str, :freeze, :"+@", :"-@", :dup], do: s
  def call(s, :empty?, _, [], _, _) when is_binary(s), do: s == ""
  # (an object of a Hash subclass: a request's parameters, a response's headers)
  def call(%Obj{ivars: %{__value__: {:hash, p}}}, :empty?, _, [], _, _), do: p == []
  def call(%Obj{ivars: %{__value__: {:dhash, p, _}}}, :empty?, _, [], _, _), do: Values.held_size(p) == 0
  def call(%Obj{ivars: %{__value__: {:hash, p}}}, n__m, _n, [], _, _) when n__m in [:size, :length], do: length(p)
  def call(%Obj{ivars: %{__value__: {:mhash, m, _}}}, :empty?, _, [], _, _), do: map_size(m) == 0
  def call(%Obj{ivars: %{__value__: {:mhash, m, _}}}, n__m, _n, [], _, _) when n__m in [:size, :length], do: map_size(m)
  def call(r, :nil?, _, [], _, _) when not is_struct(r, Obj), do: r == nil
  def call(%Obj{ivars: iv} = r, :nil?, _, [], _, _) when not is_map_key(iv, :__value__), do: (_ = r; false)
  def call(%Obj{ivars: iv} = r, :class, _, [], _, _) when not is_map_key(iv, :__value__), do: {:class, Values.shown_class(Values.class_of(r))}
  def call(%Obj{ivars: iv} = r, n__m, _n, [o], _, _) when n__m in [:equal?, :eql?] and not is_map_key(iv, :__value__), do: r === o
  def call(i, :to_i, _, [], _, _) when is_integer(i), do: i
  def call({:sym, s}, :to_s, _, [], _, _), do: s
  def call(nil, :to_s, _, [], _, _), do: ""
  def call({:hash, p}, :"[]", _, [k], _, _), do: (case Values.h_get(p, k) do {:ok, v} -> v; :error -> nil end)
  def call({:hash, p}, n__m, _n, [k], _, _) when n__m in [:key?, :has_key?, :include?, :member?], do: Values.h_key?(p, k)

  def call({:hash, p} = h, :fetch, _, [k] = args, blk, env) do
    case Values.h_get(p, k) do
      {:ok, v} -> v
      :error -> hsh(h, :fetch, "fetch", args, blk, env)
    end
  end

  def call(a, :fetch, _, [i] = args, blk, env) when is_list(a) and is_integer(i) do
    case Enum.fetch(a, i) do
      {:ok, v} -> v
      :error -> arr(a, :fetch, "fetch", args, blk, env)
    end
  end

  def call(a, :any?, _, [], nil, _) when is_list(a), do: Enum.any?(a, &t?/1)
  def call(a, :first, _, [], _, _) when is_list(a), do: List.first(a)

  def call({:class, c}, :superclass, _, [], blk, env) do
    case env.program.classes[c] do
      %{superclass: s} -> s && {:class, s}
      _ -> klass(c, :superclass, "superclass", [], blk, env)
    end
  end

  # Kernel#catch / #throw, from any self: an Erlang throw carrying the tag
  # Comparable#clamp: two bounds (nil: none) or a range
  def call({:range, _, _, _} = r, :clamp, _, [{:range, lo, hi, _}], _, env), do: clamp_range(r, lo, hi, env)
  def call({:range, _, _, _} = r, :clamp, _, [lo, hi], _, env), do: clamp_range(r, lo, hi, env)
  def call(r, :clamp, _, [{:range, lo, hi, _}], _, env), do: clamp(r, lo, hi, env)
  def call(r, :clamp, _, [lo, hi], _, env), do: clamp(r, lo, hi, env)
  def call(_self, :catch, _, args, blk, env) when blk != nil, do: catching(List.first(args) || {:catch_tag, make_ref()}, blk, env)

  def call(_self, :throw, _, [tag | rest], _blk, _env), do: throw({:rubeam_throw, tag, List.first(rest)})

  def call({:class, "Regexp"}, name__m, name, [_ | _] = args, blk, env) do
    args = with [l] when is_list(l) <- args, do: [RuBEAM.CoreArgs.plain(l)]
    klass("Regexp", name__m, name, RuBEAM.CoreArgs.plain(args), blk, env)
  end

  def call({:class, c}, name__m, name, args, blk, env), do: klass(c, name__m, name, args, blk, env)
  def call({:io, dev} = io, _name__m, name, args, blk, env), do: io(io, dev, name, args, blk, env)
  def call({:nan}, name__m, name, args, blk, env), do: nan(name__m, name, args, blk, env)
  def call(r, _name__m, name, [{:nan}], _blk, _env)
      when (is_number(r) or r in [:infinity, :neg_infinity]) and name in ~w(+ - * / % ** fdiv modulo <=> == != === eql? equal? < > <= >=),
      do: with_nan(name)

  def call(r, name__m, name, args, blk, env) when r in [:infinity, :neg_infinity], do: inf(r, name__m, name, args, blk, env)
  def call({:method, _, _} = m, name__m, name, args, blk, env), do: meth(m, name__m, name, args, blk, env)
  def call({:unbound_method, _, _, _} = m, name__m, name, args, blk, env) when name__m in [:bind, :bind_call, :owner, :name, :parameters, :arity, :super_method], do: meth(m, name__m, name, args, blk, env)
  def call(r, _name__m, name, args, _blk, env) when is_number(r) and is_list(args) and args != [] and hd(args) in [:infinity, :neg_infinity],
    do: num_inf(r, name, hd(args), env)

  def call(r, name__m, name, args, blk, env) when is_number(r), do: checked(num(r, name__m, name, args, blk, env))
  def call(r, name__m, name, args, blk, env) when is_binary(r), do: checked(string(r, name__m, name, args, blk, env))
  def call({:sym, _} = r, name__m, name, args, blk, env), do: checked(sym(r, name__m, name, args, blk, env))
  def call({:encoding, _} = e, name__m, name, args, blk, env), do: encoding(e, name__m, name, args, blk, env)
  def call(r, name__m, name, args, blk, env) when is_list(r), do: made(checked(arr(r, name__m, name, args, blk, env)))
  def call({:hash, _} = h, :merge, _, others, nil, env), do: merged(h, others, env)
  def call({:hash, _} = r, name__m, name, args, blk, env), do: made(checked(hsh(r, name__m, name, mh_args(name__m, args), blk, env)))

  def call({:enum, a, kind}, n__m, _n, off, nil, _env) when n__m in [:with_index, :each_with_index] and (kind in ["each", "reverse_each", "map"] or elem(kind, 0) == :over),
    do: {:enum, a |> Enum.with_index(List.first(off) || 0) |> Enum.map(fn {x, i} -> [x, i] end), kind}

  # `xs.sort_by.with_index { |x, i| … }`: the method itself, with a block that
  # numbers what it's given (a hash's own `select` makes a hash)
  def call({:enum, a, kind}, n__m, n, off, blk, env) when n__m in [:with_index, :each_with_index] and blk != nil do
    start = if n == "with_index", do: List.first(off) || 0, else: 0

    case kind do
      "each" -> (numbered(start, blk, env, &Enum.each(a, fn x -> &1.([x]) end)); a)
      "reverse_each" -> (numbered(start, blk, env, &Enum.each(a, fn x -> &1.([x]) end)); Enum.reverse(a))
      {:of, h, op} -> numbered(start, blk, env, &call(h, op, [], &1, env))
      {:over, r} -> (numbered(start, blk, env, &Enum.each(a, fn x -> &1.([x]) end)); r)
      op -> numbered(start, blk, env, &call(a, op, [], &1, env))
    end
  end

  def call({:enum, a, _kind}, n__m, _n, [], blk, _env) when n__m in [:to_a, :entries, :force] and blk == nil, do: a
  # (`each` of a hash or a range, which it gives back)
  def call({:enum, a, {:over, r}}, :each, _, [], blk, env) when blk != nil, do: (arr(a, :each, "each", [], blk, env); r)
  def call({:enum, a, _}, name__m, name, args, blk, env), do: arr(a, name__m, name, args, blk, env)

  # (an instance of a Hash subclass: a key it hasn't is its `default`'s to answer)
  def call(%Obj{ivars: %{__value__: h}} = r, :"[]", _, [k], _, env) when is_tuple(h) and elem(h, 0) in [:hash, :dhash] do
    case Values.held_find(elem(h, 1), k) do
      {_, v} -> v
      nil -> RuBEAM.Runtime.hash_default(env, r, k)
    end
  end

  def call(%Obj{ivars: %{__value__: {:mhash, _, _} = h}} = r, :"[]", _, [k], _, env) do
    case Values.mh_get(h, k) do
      {:ok, v} -> v
      _ -> RuBEAM.Runtime.hash_default(env, r, k)
    end
  end

  def call(%Obj{ivars: %{__value__: h}} = r, name__m, _, args, nil, env)
      when is_tuple(h) and elem(h, 0) in [:hash, :dhash, :mhash] and (name__m == :values_at or (name__m == :dig and args != []) or (name__m == :to_proc and args == [])),
      do: read_keys(r, name__m, args, env)

  def call({:dhash, _, _} = r, name__m, _, args, nil, env) when name__m == :values_at or (name__m == :dig and args != []) or (name__m == :to_proc and args == []),
    do: read_keys(r, name__m, args, env)

  def call({:dhash, p, d} = h, :"[]", _, [k], _, env) do
    case Values.held_find(p, k) do
      {_, v} -> v
      nil -> dhash_default(h, d, k, env)
    end
  end

  def call({:dhash, _, {:value, v}}, :default, _, [], _, _), do: v
  def call({:dhash, _, {:value, v}}, :default, _, [_], _, _), do: v
  def call({:dhash, _, {:block, _}}, :default, _, [], _, _), do: nil
  def call({:dhash, _, {:block, b}} = h, :default, _, [k], _, env), do: I.call_block(b, [h, k], env)
  def call({:dhash, _, {:block, b}}, :default_proc, _, [], _, _), do: b
  def call({:dhash, _, _}, :default_proc, _, [], _, _), do: nil

  # these return the hash itself or a copy, with its default
  def call({:dhash, p, d} = h, name__m, name, args, blk, env)
      when name__m in ~w(dup clone freeze itself to_h to_hash compare_by_identity merge compact update each each_pair each_key each_value each_entry)a do
    whole = Values.whole(p)

    case call(whole, name__m, name, args, blk, env) do
      ^whole -> h
      ret when elem(ret, 0) in [:hash, :mhash] and (name != "to_h" or blk == nil) -> {:dhash, Values.holding(ret), d}
      other -> other
    end
  end

  @each_methods [:each, :each_pair, :each_key, :each_value, :each_with_index, :each_slice, :each_cons, :each_entry, :reverse_each]

  def call({:dhash, p, _} = r, name__m, name, args, blk, env) do
    whole = Values.whole(p)

    case call(whole, name__m, name, args, blk, env) do
      # (`each { }` gives its receiver, with the default)
      ^whole when blk != nil and name__m in @each_methods -> r
      ret -> ret
    end
  end
  def call({:range, _, _, _} = r, name__m, name, args, blk, env), do: made(checked(rng(r, name__m, name, args, blk, env)))
  def call({:future, _} = r, name__m, name, args, blk, env), do: future(r, name__m, name, args, blk, env)
  # (the class may have its own ==)
  def call(%Obj{ivars: %{__value__: _}} = r, :"!=", _, [o], _, env), do: not t?(I.call(r, "==", [o], nil, nil, env))

  # (`enum_for(:render)` in a Hash's subclass: its own method, unlike `each`, is the object's)
  def call(%Obj{ivars: %{__value__: v}} = r, name__m, name, args, blk, env) when name__m in [:enum_for, :to_enum] do
    m = if args == [], do: "each", else: const_str(hd(args))
    if I.user_method(r, m, env.program, true) != nil, do: generic(r, name__m, name, args, blk, env), else: call(v, name__m, name, args, blk, env)
  end

  def call(%Obj{ivars: %{__value__: v}} = r, name__m, name, args, blk, env) when name not in @value_obj_methods do
    # (a large hash's other methods work on its pairs, and `each` returns those: the object)
    v = if on_map?(v, name__m, args, blk), do: v, else: Values.hn(v)

    # a method the value doesn't have goes to the class's method_missing
    # (StringInquirer#ab?), when it defines one
    # (what the lookup found is called: I.call would look it up again)
    mm = RuBEAM.MethodTables.responds?(Values.class_of(v), name) == false && I.user_method(r, "method_missing", env.program, false)

    if mm,
      do: I.invoke_value(mm, r, [{:sym, name} | args], nil, blk, env),
      else: value_result(r, v, name, call(v, name__m, name, args, blk, env)) |> value_copied(r, name, env)
  end

  def call(%Obj{} = r, name__m, name, args, blk, env), do: obj(r, name__m, name, args, blk, env)

  def call({:regex, _, _} = r, name__m, name, args, blk, env) when name__m in ~w(is_a? kind_of? instance_of? class nil? hash frozen? respond_to? then yield_self __rubeam_tap tap dup itself eql? equal? !=)a,
    do: generic(r, name__m, name, args, blk, env)

  def call({:regex, _, _} = r, _name__m, name, args, blk, env), do: RuBEAM.Regexp.re(r, name, args, blk, env)
  def call({:match, _, _, _} = r, name__m, name, args, blk, env) do
    case RuBEAM.Regexp.md(r, name, args, blk, env) do
      :__not_md__ -> generic(r, name__m, name, args, blk, env)
      v -> v
    end
  end
  def call(r, name__m, name, args, blk, env) when is_function(r), do: prc(r, name__m, name, args, blk, env)

  def call(r, name__m, name, args, blk, env) when is_struct(r, Proc) or elem(r, 0) in [:symproc, :compose],
    do: prc(r, name__m, name, args, blk, env)

  def call(r, name__m, name, args, blk, env), do: generic(r, name__m, name, args, blk, env)

  @doc "`methods`, [[name, instance_method(x)]], defined in `owner` together (CodeGenerator's)"
  def define_methods({:class, c}, methods, env) do
    methods = for m <- RuBEAM.Values.to_list(methods), [name, {:unbound_method, _, _, m}] = RuBEAM.Values.to_list(m), do: {RuBEAM.Runtime.method_name(name, env), dyn_entry(m)}
    RuBEAM.Runtime.put_dyns(env.program.main, c, methods)
  end

  # a method found by lookup, as an entry of a dynamic method table
  defp dyn_entry({:dynamic, e}), do: e

  defp dyn_entry({:compiled, mod, fun, _}) do
    base = fun |> Atom.to_string() |> String.trim_trailing("__plain")
    {:fn, mod, String.to_atom(base), base != Atom.to_string(fun)}
  end

  defp dyn_entry(other), do: err("NotImplementedError", "method object #{inspect(other)}")

  defp attr_entry(c, name, env) do
    attr = String.trim_trailing(name, "=")
    mod = I.find_in_chain(c, env.program, fn k -> if(List.keymember?(k.attrs, attr, 0), do: k.mod) end)
    {:fn, mod, String.to_atom("rb_" <> name), is_map_key(mod.__mut__(), name)}
  end

  # --- Class -------------------------------------------------------------
  # an anonymous module (`Module.new`): no name, and only methods defined at
  # run time (module_eval of source, define_method)
  defp klass("#<" <> _, :name, _, [], _, _), do: nil
  defp klass(c, n__m, _n, [], _, _) when n__m in [:name, :to_s, :inspect], do: c

  defp klass("Module", :new, _, [], nil, _), do: {:class, "#<Module:0x#{String.pad_leading(Integer.to_string(System.unique_integer([:positive]), 16), 16, "0")}>"}

  # a class's own instance variables
  defp klass(c, :instance_variable_set, _, [n, v], nil, env), do: RuBEAM.Runtime.set_civar(env.program.main, {:class, c}, String.to_atom(const_str(n)), v)
  defp klass(c, :instance_variable_get, _, [n], nil, env) do
    if k = Values.existing_atom(const_str(n)), do: RuBEAM.Runtime.civar(env.program.main, {:class, c}, k)
  end

  defp klass(c, :instance_variable_defined?, _, [n], nil, env) do
    k = Values.existing_atom(const_str(n))
    k != nil and :persistent_term.get({:rubeam_civar, env.program.main, c, k}, :__undef) != :__undef
  end

  # an object without initialize
  defp klass(c, :allocate, _, [], nil, env) when is_map_key(env.program.classes, c) do
    ivars = if holder?(c, env.program), do: RuBEAM.Holder.new(), else: %{}
    %Obj{class: c, mod: :erlang.map_get(c, env.program.classes).mod, ivars: ivars}
  end

  # only methods made at run time (a model's generated attribute methods):
  # compiled classes are fixed
  defp klass(c, n__m, n, names, nil, env) when n__m in [:undef_method, :remove_method] do
    for name <- names, m = const_str(name), not RuBEAM.Runtime.drop_dyn(env.program.main, c, m) do
      if I.user_method(%Obj{class: c}, m, env.program, true) != nil,
        do: err("NotImplementedError", "#{n}: '#{m}' is compiled into #{c} and can't be removed at run time"),
        else: err("NameError", "method '#{m}' not defined in #{c}")
    end

    {:class, c}
  end

  # `subclass.class_eval { @active_key = … }`: the block with self = the class
  defp klass(c, n__m, n, args, blk, env) when blk != nil and n__m in ~w(class_eval module_eval class_exec module_exec instance_eval instance_exec)a do
    me = {:class, c}
    bargs = if n in ~w(class_exec module_exec instance_exec), do: args, else: [me]

    elem(RuBEAM.Runtime.on_self(env, me, blk, bargs), 0)
  end

  defp klass(c, n__m, _n, [src | rest], nil, env) when n__m in [:module_eval, :class_eval] and is_binary(src) do
    {file, line} =
      case rest do
        [f, l | _] when is_binary(f) and is_integer(l) -> {f, l}
        [f | _] when is_binary(f) -> {f, 1}
        _ -> {"(eval)", 1}
      end

    RuBEAM.Eval.module_eval(env, c, src, file, line)
  end

  # `X.instance_eval("def y …")`: X's own methods. And `eval(<<-RUBY, nil, file, line)` in
  # a class's body, of definitions only: other code could use the locals around it
  defp klass(c, n__m, _n, [src | at], nil, env) when n__m in [:instance_eval, :eval] and is_binary(src) and c != "Kernel" do
    {file, line} =
      case if(n__m == :eval, do: Enum.drop(at, 1), else: at) do
        [f, l | _] when is_binary(f) and is_integer(l) -> {f, l}
        [f | _] when is_binary(f) -> {f, 1}
        _ -> {"(eval)", 1}
      end

    cond do
      n__m == :eval and Enum.at(at, 0) != nil -> :none
      not RuBEAM.Eval.definitions?(src, file) -> :none
      n__m == :eval -> RuBEAM.Eval.module_eval(env, c, src, file, line)
      true -> RuBEAM.Eval.module_eval(env, c, "class << self;" <> src <> "\nend", file, line)
    end
  end

  # `delegate(*computed_names, to: :scope)` (CollectionProxy): the forwarding
  # methods as source, compiled in one module_eval (literal lists are lowered)
  defp klass(c, :delegate, _, args, nil, env) do
    {names, opts} =
      case Values.hn(List.last(args)) do
        {:hash, pairs} -> {Enum.drop(args, -1), Map.new(pairs, fn {{:sym, k}, v} -> {k, v} end)}
        _ -> err("ArgumentError", "Delegation needs a target. Supply a keyword argument 'to' (e.g. delegate :hello, to: :greeter).")
      end

    to = case opts["to"] do
      {:sym, t} -> t
      t when is_binary(t) -> t
      _ -> err("ArgumentError", "Delegation needs a target. Supply a keyword argument 'to' (e.g. delegate :hello, to: :greeter).")
    end

    prefix = case opts["prefix"] do
      true -> String.trim_leading(to, "@") <> "_"
      {:sym, p} -> p <> "_"
      p when is_binary(p) -> p <> "_"
      _ -> ""
    end

    target = if opts["allow_nil"] in [nil, false], do: to, else: "(_t = #{to}; return nil if _t.nil?; _t)"

    src =
      names
      |> Enum.map(&RuBEAM.Runtime.method_name(&1, env))
      |> Enum.map_join("\n", fn m ->
        if String.ends_with?(m, "=") and m not in ["==", "!=", "<=", ">=", "==="],
          do: "def #{prefix}#{m}(v)\n  #{target}.#{String.trim_trailing(m, "=")} = v\nend",
          else: "def #{prefix}#{m}(...)\n  #{target}.#{m}(...)\nend"
      end)

    RuBEAM.Eval.module_eval(env, c, src, "(delegate)", 1)
    Enum.map(names, &{:sym, prefix <> RuBEAM.Runtime.method_name(&1, env)})
  end

  # `Kernel.instance_method(:method).bind_call(obj, …)`: the builtin, whatever
  # obj's class defines under that name
  defp klass("Kernel", :instance_method, _, [name], _, env), do: {:unbound_method, "Kernel", RuBEAM.Runtime.method_name(name, env), :builtin}

  defp klass(c, :instance_method, _, [name], _, env) do
    n = RuBEAM.Runtime.method_name(name, env)

    case I.user_method(%Obj{class: c}, n, env.program, true) || RuBEAM.MethodCache.plain(RuBEAM.Runtime.dyn_method(env.program, c, n)) do
      # (`Hash.instance_method(:default)`: Hash's own, whatever a subclass has by that name)
      nil -> if(RuBEAM.MethodTables.responds?(c, n) == true, do: {:unbound_method, c, n, :builtin}, else: err("NameError", "undefined method '#{n}' for class '#{c}'"))
      m -> {:unbound_method, c, n, m}
    end
  end

  defp klass(_, :define_method, _, [_, {:unbound_method, _, n, {:above, c}}], nil, _),
    do: err("NotImplementedError", "define_method with #{c}##{n} from super_method: use #{c}.instance_method(:#{n})")

  # `owner.define_method(:name, other.instance_method(:x))`
  defp klass(c, :define_method, _, [name, {:unbound_method, _, _, m}], nil, env),
    do: RuBEAM.Runtime.put_dyn(env.program.main, c, RuBEAM.Runtime.method_name(name, env), dyn_entry(m))

  # `define_method(name, &block)`: a block made elsewhere, as a method
  defp klass(c, n__m, n, args, blk, env) when n__m in [:define_method, :define_singleton_method] and args != [] do
    case blk || Enum.at(args, 1) do
      b when is_struct(b, RuBEAM.Proc) or is_function(b) ->
        c = if n == "define_method", do: c, else: RuBEAM.Runtime.singleton_key(c)
        RuBEAM.Runtime.put_dyn(env.program.main, c, RuBEAM.Runtime.method_name(hd(args), env), {:block, b})

      _ ->
        err("ArgumentError", "tried to create Proc object without a block")
    end
  end

  # at run time (boot): the new name points at the method `old` is now
  defp klass(c, :alias_method, _, [new, old], nil, env) do
    o = RuBEAM.Runtime.method_name(old, env)

    case I.user_method(%Obj{class: c}, o, env.program, true) do
      nil -> err("NameError", "undefined method '#{o}' for class '#{c}'")
      # (of an attr_accessor: the class's module has a function for it)
      {kind, _} when kind in [:reader, :writer] -> RuBEAM.Runtime.put_dyn(env.program.main, c, RuBEAM.Runtime.method_name(new, env), attr_entry(c, o, env))
      m -> RuBEAM.Runtime.put_dyn(env.program.main, c, RuBEAM.Runtime.method_name(new, env), dyn_entry(m))
    end
  end

  # `private(name)` as the program runs: in a class method that defines methods.
  # (Alone, it's for the defs after it: a class method has none)
  defp klass(_c, v__m, _v, [], nil, _env) when v__m in [:private, :protected, :public], do: nil

  defp klass(c, v__m, _v, args, nil, env) when v__m in [:private, :protected, :public] do
    for n <- List.flatten(args) do
      name = RuBEAM.Runtime.method_name(n, env)
      if I.user_method(%Obj{class: c}, name, env.program, true) == nil, do: err("NameError", "undefined method '#{name}' for class '#{c}'")
      RuBEAM.Runtime.put_dyn_visibility(env.program.main, c, name, v__m)
    end

    case args do [one] -> one; _ -> args end
  end

  # `include Module.new` at run time (generated method modules)
  defp klass(c, :include, _, [_ | _] = mods, nil, env) do
    for {:class, "#<" <> _ = m} <- mods, do: RuBEAM.Runtime.dyn_include(env.program.main, c, m)

    # (a named module the class has already is no change, as in Ruby: the
    # patches include at compile time what Rails' load hooks include at boot,
    # `include app.routes.mounted_helpers` in ActionController::Base)
    has? = fn m -> Values.is_a?(%Obj{class: c}, m, env.program) end

    if Enum.all?(mods, &(match?({:class, "#<" <> _}, &1) or (match?({:class, m} when is_binary(m), &1) and has?.(elem(&1, 1))))),
      do: {:class, c},
      else: late_mixin(c, "include of a named module at run time (#{c}: #{inspect(mods)}): include it in the class's body (a patch, for a library)")
  end

  # `attr_accessor :x` at run time (`app.reloader.singleton_class.attr_accessor
  # :routes_reloader` in Rails' Finisher): done already if the class has the
  # methods, declared in its body (a patch, for a library); else defined now. (Of no
  # names too: `klass.attr_reader(*missing)`, ConfirmationValidator's when none is)
  defp klass(c, n__m, n, names, nil, env) when n__m in [:attr_accessor, :attr_reader, :attr_writer] do
    wanted =
      for x <- names, x = RuBEAM.Runtime.method_name(x, env), m <- (if n != "attr_writer", do: [x], else: []) ++ (if n != "attr_reader", do: [x <> "="], else: []), do: m

    has? = fn m -> I.user_method({:class, c}, m, env.program, true) != nil or I.user_method(%Obj{class: c}, m, env.program, true) != nil end

    case Enum.reject(wanted, has?) do
      [] ->
        Enum.map(wanted, &{:sym, &1})

      new ->
        src = Enum.map_join(new, "\n", fn m -> if String.ends_with?(m, "="), do: "def #{m}(v)\n@#{String.trim_trailing(m, "=")} = v\nend", else: "def #{m}\n@#{m}\nend" end)
        RuBEAM.Eval.module_eval(env, c, src, "(#{n})", 1)
        Enum.map(wanted, &{:sym, &1})
    end
  end

  # `prepend M` at run time: nothing to do for a module without methods (a patch
  # can empty one and put its methods in the class)
  defp klass(c, :prepend, _, [_ | _] = mods, nil, env) do
    # (or for one the class has already)
    empty? = fn
      {:class, m} when is_binary(m) ->
        match?(%{methods: ms, own: own} when map_size(ms) == 0 and own in [nil, []], env.program.classes[m]) or Values.is_a?(%Obj{class: c}, m, env.program)

      _ ->
        false
    end

    if Enum.all?(mods, empty?),
      do: {:class, c},
      else: late_mixin(c, "prepend at run time (#{c}: #{inspect(mods)}): prepend it in the class's body (a patch, for a library)")
  end

  # `extend M` at run time: done already if the class has M's methods as its
  # own class methods (extended at compile time, by the class or a patch: the
  # railties' load hooks extend ActionController::Base at boot)
  defp klass(c, :extend, _, [_ | _] = mods, nil, env) do
    done? = fn
      {:class, m} when is_binary(m) ->
        case env.program.classes[m] do
          %{methods: ms} -> Enum.all?(Map.keys(ms), &(I.user_method({:class, c}, &1, env.program, true) != nil))
          _ -> false
        end

      _ ->
        false
    end

    if Enum.all?(mods, done?),
      do: {:class, c},
      else: late_mixin(c, "extend at run time (#{c}: #{inspect(mods)}): extend it in the class's body (a patch, for a library)")
  end

  # `define_method(name) { … }` with a computed name, at load time (boot): the
  # block was compiled as the hidden method `target` taking the block's
  # captured locals first (see Lower); the class's dynamic table points to it
  defp klass(c, :__define_method, _, [name, target, caps], _, env),
    do: RuBEAM.Runtime.define_method(env, c, name, target, caps)

  # `klass.define_singleton_method(name) { … }` (see Lower)
  defp klass(c, :__define_singleton_method, _, [name, target, caps], _, env),
    do: RuBEAM.Runtime.define_method(env, RuBEAM.Runtime.singleton_key(c), name, target, caps)
  # `superclass <= Base`: true when c is o or descends from (or includes) it,
  # false the other way around, nil when unrelated
  defp klass(c, op__m, op, [{:class, o}], _, env) when op__m in [:"<", :"<=", :">", :">="] do
    {a, b} = if op in ["<", "<="], do: {c, o}, else: {o, c}
    # (no module is below Object, though the core ones are kept with it as their superclass)
    below? = fn a, b -> b in Values.ancestors(a, env.program) and not (b in ["Object", "Kernel", "BasicObject"] and Values.module?(a, env.program)) end

    cond do
      a == b -> op in ["<=", ">="]
      below?.(a, b) -> true
      below?.(b, a) -> false
      true -> nil
    end
  end

  defp klass(_c, op__m, _op, [other], _, _env) when op__m in [:"<", :"<=", :">", :">="],
    do: err("TypeError", "compared with non class/module (#{inspect(other)})")

  # Class#inherited and friends: Ruby's defaults do nothing (hooks `super` into them)
  defp klass(_c, hook__m, _hook, [_], _, _env) when hook__m in ~w(inherited method_added singleton_method_added)a, do: nil

  # RuBEAM has no singleton class objects: a class stands for its own
  # (`deprecate_methods(singleton_class, …)`, `singleton_class.include?(M)`);
  # class-level definitions on it are compiled from `class << self`
  defp klass(c, :singleton_class, _, [], _, _env), do: {:class, c}

  defp klass(c, :superclass, _, [], _, env), do: (s = env.program.classes[c].superclass) && {:class, s}

  # constant reflection (compiled programs record constant names per module)
  defp klass(c, :constants, _, _, _, env),
    do: env.program |> Map.get(:const_names, %{}) |> Map.get(c, [])
         # (not one under a condition that was false)
         |> Enum.map(&{:sym, &1})
         # (nor one whose own statement is still to come: asking for its value would make it now)
         |> Enum.filter(fn {:sym, n} = s ->
           not RuBEAM.Runtime.const_pending?(env.program.main, if(c == "Object", do: n, else: c <> "::" <> n)) and
             klass(c, :const_defined?, "const_defined?", [s, false], nil, env) == true
         end)

  # Ruby's const_get looks in the class, its ancestors (included modules:
  # `Person.const_get("PresenceValidator")` finds Validations::PresenceValidator),
  # then Object
  defp klass(c, :const_get, _, [name | rest], _, env) do
    case find_const(c, const_str(name), rest != [false], env) do
      {:ok, v} -> v
      nil -> err("NameError", "uninitialized constant #{if c == "Object", do: const_str(name), else: c <> "::" <> const_str(name)}")
    end
  end

  defp klass(c, :const_defined?, _, [name | rest], _, env),
    do: find_const(c, const_str(name), rest != [false], env) != nil

  # load-time constant updates (e.g. a gem filling a table); later reads see the new value
  # constant visibility isn't enforced
  defp klass(_c, v__m, _v, _names, _, _env) when v__m in [:private_constant, :public_constant, :deprecate_constant], do: nil
  defp klass(c, :autoload, _, [name, _], _, _env),
    do: RubyError.raise!("NotImplementedError", "autoload :#{const_str(name)} in #{c}, with a path that isn't known when the program is compiled: write the path out (`File.expand_path(\"x\", __dir__)`), " <>
      "or `require` the file where it's chosen")

  # (autoloads are loaded with the program: none is ever pending)
  defp klass(_c, :autoload?, _, [_ | _], _, _env), do: nil
  # (a class's singleton class is the class itself here: never one)
  defp klass(_c, :singleton_class?, _, [], _, _env), do: false

  defp klass(c, :const_set, _, [name, v], _, env) do
    full = if(c == "Object", do: const_str(name), else: c <> "::" <> const_str(name))
    RuBEAM.Runtime.put_const(env.program.main, full, v)
    v
  end
  defp klass(c, :"===", _, [x], _, env), do: Values.is_a?(x, c, env.program)
  defp klass(c, :include?, _, [{:class, m}], _, env), do: m != c and m in Values.ancestors(c, env.program)

  # the ancestors that aren't superclasses
  defp klass(c, :included_modules, _, [], _, env) do
    supers = Stream.unfold(c, fn nil -> nil; k -> {k, env.program.classes[k] && env.program.classes[k].superclass} end) |> Enum.to_list()
    for a <- Values.ancestors(c, env.program), a not in supers, a != "BasicObject", do: {:class, a}
  end

  defp klass(c, :ancestors, _, [], _, env), do: Enum.map(Values.ancestors(c, env.program), &{:class, &1})

  # `String.method_defined?(:encode)`: is there one, and how does the first class or module
  # that has it have it (`x, false`: that must be the class itself; `x, true, true`: private ones too)
  defp klass(c, n__m, _n, [m | rest], _, env)
       when n__m in [:method_defined?, :public_method_defined?, :instance_method_defined?, :protected_method_defined?, :private_method_defined?] do
    wanted =
      case {n__m, rest} do
        {:public_method_defined?, _} -> [:public]
        {:protected_method_defined?, _} -> [:protected]
        {:private_method_defined?, _} -> [:private]
        {_, [_, private]} when private not in [nil, false] -> [:public, :protected, :private]
        _ -> [:public, :protected]
      end

    name = const_str(m)
    visibility(c, name, env) in wanted and (hd(rest ++ [true]) not in [nil, false] or own_method?(c, name, env))
  end

  defp klass(c, :public_instance_methods, _, args, blk, env), do: klass(c, :instance_methods, "instance_methods", args, blk, env)

  # `Klass.methods(false)`: its class methods (its own, or with its
  # superclasses'), those compiled and those defined at run time. Private
  # class methods aren't recorded apart, so `private_methods(false)` has none
  # (CurrentAttributes uses both only to refuse attribute names that would
  # shadow its own methods).
  defp klass(c, n__m, _n, args, _, env) when n__m in [:methods, :public_methods, :singleton_methods] do
    own = fn k ->
      static = case env.program.classes[k] do
        %{smethods: sm} -> Map.keys(sm)
        _ -> []
      end

      static ++ Map.keys(:persistent_term.get({:rubeam_dm, env.program[:main], RuBEAM.Runtime.singleton_key(k)}, %{}))
    end

    classes = if args == [false], do: [c], else: Enum.take_while(Values.ancestors(c, env.program), &(&1 not in ["Object", "Kernel", "BasicObject"]))
    classes |> Enum.flat_map(own) |> Enum.reject(&String.starts_with?(&1, "__")) |> Enum.uniq() |> Enum.map(&{:sym, &1})
  end

  defp klass(_c, :private_methods, _, _args, _, _env), do: []

  # (protected methods count as private ones: the two aren't told apart)
  defp klass(c, n__m, n, args, _, env) when n__m in [:instance_methods, :private_instance_methods] do
    # (initialize and its kin are always private, as in Ruby)
    private? = fn k, m ->
      m in ~w(initialize initialize_copy initialize_clone initialize_dup respond_to_missing?) or
        RuBEAM.Runtime.dyn_private?(env.program[:main], k, m) or
        (match?(%{privates: %{^m => v}} when v != :public, env.program.classes[k]))
    end

    own = fn k ->
      klass = env.program.classes[k]
      dyn = :persistent_term.get({:rubeam_dm, env.program[:main], k}, %{})
      static = (klass && (if args == [false] and klass.own, do: klass.own, else: Enum.uniq(Map.keys(klass.methods) ++ (klass.own || [])))) || []
      # (a module's `own` are its public ones)
      static = if klass && klass.module?, do: static ++ Map.keys(klass.privates || %{}), else: static
      attrs = (klass && Enum.flat_map(klass.attrs, fn {a, kind} -> if kind == :accessor, do: [a, a <> "="], else: [a] end)) || []
      Enum.filter(static ++ Map.keys(dyn) ++ attrs, &(private?.(k, &1) == (n == "private_instance_methods")))
    end

    classes = if args == [false], do: [c], else: Enum.take_while(Values.ancestors(c, env.program), &(&1 not in ["Object", "Kernel", "BasicObject"]))
    classes |> Enum.flat_map(own) |> Enum.reject(&String.starts_with?(&1, "__")) |> Enum.uniq() |> Enum.map(&{:sym, &1})
  end

  defp klass("Future", :all, _, [fs], _, _), do: Enum.map(fs, &await/1)
  defp klass("Regexp", n__m, n, args, _, _) when n__m in ~w(new compile escape quote union timeout)a, do: RuBEAM.Regexp.klass(n, args)
  defp klass("Process", :clock_gettime, _, [clock], _, _), do: klass("Process", :clock_gettime, "clock_gettime", [clock, {:sym, "float_second"}], nil, nil)

  defp klass("Process", :clock_gettime, _, [clock, {:sym, unit}], _, _) do
    ns = if clock == 0, do: :os.system_time(:nanosecond), else: :erlang.monotonic_time(:nanosecond) + since_boot()

    case unit do
      "float_second" -> ns / 1.0e9
      "float_millisecond" -> ns / 1.0e6
      "float_microsecond" -> ns / 1.0e3
      "second" -> div(ns, 1_000_000_000)
      "millisecond" -> div(ns, 1_000_000)
      "microsecond" -> div(ns, 1000)
      "nanosecond" -> ns
    end
  end

  # Whether a Hash was passed as keywords isn't known: a value carries no flag (docs/limits.md)
  defp klass("Hash", :ruby2_keywords_hash, _, [h], _, _), do: h
  # (no Hash has the mark: see patches/active_job/base.after.rb)
  defp klass("Hash", :ruby2_keywords_hash?, _, [_], _, _), do: false

  defp klass("Process", :pid, _, [], _, _), do: List.to_integer(:os.getpid())
  defp klass("Process", :uid, _, [], _, _), do: RuBEAM.Command.id(["-r", "-u"])
  defp klass("Process", :euid, _, [], _, _), do: RuBEAM.Command.id(["-u"])
  defp klass("Process", :gid, _, [], _, _), do: RuBEAM.Command.id(["-r", "-g"])
  defp klass("Process", :egid, _, [], _, _), do: RuBEAM.Command.id(["-g"])
  defp klass("Process", :last_status, _, [], _, _), do: RuBEAM.Command.last_status()
  # the hierarchy is closed: known from the program. While the program runs
  # its definitions (boot), a class counts once its definition has run, as in
  # Ruby (`reload_schema_from_cache` walks the subclasses defined so far);
  # processes that didn't run them see them all
  defp klass(c, :subclasses, _, [], _, env) do
    booting? = PD.get(:rubeam_booting) == true

    for({n, %RuBEAM.Klass{superclass: ^c}} <- env.program.classes, not match?("+" <> _, n), not booting? or PD.get({:rubeam_class_defined, env.program[:main], n}) == true, do: {:class, n})
    |> Enum.sort()
  end

  defp klass(c, :descendants, _, [], blk, env) do
    klass(c, :subclasses, "subclasses", [], blk, env)
    |> Enum.flat_map(fn {:class, n} = k -> [k | klass(n, :descendants, "descendants", [], blk, env)] end)
  end

  defp klass(c, :respond_to?, _, [m | rest], _, env) do
    name = const_str(m)
    # (a top-level method is a private one of every object)
    (I.user_method({:class, c}, name, env.program, t?(List.first(rest))) != nil and (t?(List.first(rest)) or not I.private?({:class, c}, name, env.program))) or
      if(Values.module?(c, env.program), do: RuBEAM.MethodTables.module?(name), else: RuBEAM.MethodTables.class?(name)) or
      class_enumerable?(c, name, env) or
      RuBEAM.MethodTables.own?(name, &(&1 == c or Values.subclass?(c, &1, env.program))) or
      (I.user_method({:class, c}, "respond_to_missing?", env.program, false) != nil and
         t?(I.call({:class, c}, "respond_to_missing?", [{:sym, name}, List.first(rest) || false], nil, nil, env)))
  end

  # (before what these classes take every other name for)
  defp klass(c, n__m, n, [_ | _] = args, blk, env) when c in ["File", "Dir", "Math"] and n__m in [:send, :public_send, :__send__],
    do: generic({:class, c}, n__m, n, args, blk, env)

  defp klass("Dir", n__m, n, [p | _], blk, env) when n__m in [:foreach, :each_child] do
    names = RuBEAM.Native.Files.call("Dir", if(n == "foreach", do: "entries", else: "children"), [p])
    if blk == nil, do: {:enum, names, "each"}, else: (Enum.each(names, &yield1(blk, &1, env)); nil)
  end

  # (the file is read at once, its lines given one by one)
  defp klass(c, :foreach, _, [_ | _] = args, blk, env) when c in ["File", "IO"] do
    lines = RuBEAM.Native.Files.call("File", "readlines", args)
    if blk == nil, do: {:enum, lines, "each"}, else: (Enum.each(lines, &yield1(blk, &1, env)); nil)
  end

  defp klass("Dir", :glob, _, args, blk, env) when blk != nil,
    do: ("Dir" |> RuBEAM.Native.Files.call("glob", args) |> Enum.each(&yield1(blk, &1, env)); nil)

  # File.open/new: an Erlang file device (a process holding the position), so
  # reads and seeks don't change the Ruby value. With a block it's closed after.
  defp klass("File", n__m, n, [path | rest], blk, env) when n__m in [:open, :new] do
    {mode, perm} = RuBEAM.Native.Files.open_args(rest)
    dev = RuBEAM.Native.Files.open_device(path, mode, perm)

    if blk != nil and n == "open" do
      try do
        yield1(blk, {:io, dev}, env)
      after
        File.close(dev)
      end
    else
      {:io, dev}
    end
  end

  defp klass(c, name__m, name, args, blk, env) when c in ["File", "Dir"] do
    with :none <- RuBEAM.Native.Files.find(c, name, args), do: generic({:class, c}, name__m, name, args, blk, env)
  end

  # IO.read(path) / IO.readlines / IO.binread: the File class methods
  defp klass("IO", name__m, name, args, _, _) when name__m in [:read, :binread, :readlines, :write, :binwrite],
    do: RuBEAM.Native.Files.call("File", name, args)

  # Hash[[[k, v], ...]], Hash[k, v, ...], Hash[hash]
  defp klass("Exception", :to_tty?, _, [], _, _), do: false
  defp klass("Hash", :"[]", _, [{:hash, _} = h], _, _), do: h
  defp klass("Hash", :"[]", _, [{:mhash, _, _} = h], _, _), do: h |> Values.hn() |> Values.mh()
  defp klass("Hash", :"[]", _, [{:dhash, p, _}], _, _), do: Values.whole(p)
  defp klass("Hash", :"[]", _, [%Obj{ivars: %{__value__: {:hash, _} = h}}], _, _), do: h
  defp klass("Hash", :"[]", _, [%Obj{ivars: %{__value__: {:mhash, _, _} = h}}], _, _), do: h |> Values.hn() |> Values.mh()
  defp klass("Hash", :"[]", _, [%Obj{ivars: %{__value__: {:dhash, p, _}}}], _, _), do: Values.whole(p)
  defp klass("Hash", :"[]", _, [l], _, _) when is_list(l), do: l |> plain_rows() |> Enum.map(fn [k, v] -> {k, v}; [k] -> {k, nil} end) |> Values.from_pairs()
  defp klass("Hash", :"[]", _, kvs, _, _) when rem(length(kvs), 2) == 0,
    do: kvs |> Enum.chunk_every(2) |> Enum.map(fn [k, v] -> {k, v} end) |> Values.from_pairs()

  defp klass("Hash", :"[]", _, _, _, _), do: err("ArgumentError", "odd number of arguments for Hash")
  defp klass("Array", :"[]", _, xs, _, _), do: xs

  # `MyArray[1, 2]`: made without initialize, as in Ruby
  defp klass(c, :"[]", n, args, blk, env) when is_map_key(env.program.classes, c) do
    case Values.value_base(c, env.program) do
      base when base in ["Array", "Hash"] ->
        %Obj{class: c, mod: env.program.classes[c].mod, ivars: %{__value__: Values.sized(klass(base, :"[]", n, args, blk, env))}}

      _ ->
        generic({:class, c}, :"[]", n, args, blk, env)
    end
  end

  defp klass(c, :try_convert, _, [x], _, env) when c in ["Array", "Hash", "String", "Integer"],
    do: RuBEAM.CoreArgs.try_convert(x, c, env)

  defp klass("Range", :new, _, [a, b], _, _), do: {:range, a, b, false}
  defp klass("Range", :new, _, [a, b, excl], _, _), do: {:range, a, b, excl not in [nil, false]}

  defp klass("Encoding", :name_list, _, [], _, _), do: RuBEAM.Encoding.name_list()
  defp klass("Encoding", :find, _, [name], _, _), do: RuBEAM.Encoding.find(name)
  defp klass("Encoding", :default_external, _, [], _, _), do: {:encoding, "UTF-8"}
  defp klass("Encoding", :default_internal, _, [], _, _), do: :persistent_term.get(:rubeam_default_internal, nil)

  # (railties sets both to UTF-8 at boot, what they are here already)
  defp klass("Encoding", w__m, w, [e], _, _) when w__m in [:"default_external=", :"default_internal="] do
    case e do
      {:encoding, "UTF-8"} -> if w == "default_internal=", do: :persistent_term.put(:rubeam_default_internal, e)
      nil when w == "default_internal=" -> :persistent_term.erase(:rubeam_default_internal)
      other -> err("NotImplementedError", "Encoding.#{w} #{inspect(other)}: strings are UTF-8 under RuBEAM, and only UTF-8 can be the default")
    end

    e
  end
  # Math converts its arguments with to_f (BigDecimal, Rational, …)
  defp klass("Math", f__m, f, args, blk, env) do
    if RuBEAM.MathFunctions.own?(f),
      do: math(f, Enum.map(args, &math_float(&1, env)), blk, env),
      else: generic({:class, "Math"}, f__m, f, args, blk, env)
  end

  defp klass("Integer", :sqrt, _, [n], _, _), do: Integer.floor_div(trunc(:math.sqrt(n)), 1)

  # `extend Enumerable`: as in an object, on what the class's own `each` yields
  defp klass(c, n__m, n, a, b, env) do
    if n__m != :each and class_enumerable?(c, n, env),
      do: arr(enum_items({:class, c}, env), n__m, n, a, b, env),
      else: generic({:class, c}, n__m, n, a, b, env)
  end

  defp class_enumerable?(c, n, env) do
    RuBEAM.MethodTables.responds?("Enumerable", n) and Values.is_a?({:class, c}, "Enumerable", env.program) and
      I.user_method({:class, c}, "each", env.program, false) != nil
  end

  defp math_float(x, _env) when is_number(x) or x in [:infinity, :neg_infinity, {:nan}], do: x
  defp math_float(nil, _env), do: err("TypeError", "can't convert nil into Float")
  defp math_float(x, _env) when is_binary(x), do: err("TypeError", "can't convert String into Float")
  defp math_float(x, env), do: I.call(x, "to_f", [], nil, nil, env)

  defp math(f, args, blk, env), do: RuBEAM.MathFunctions.call(f, floats(f, args)) || generic({:class, "Math"}, f, args, blk, env)

  # an integer past what a float holds is an infinity. (Not for a logarithm, which has an answer, or an exponent)
  defp floats(f, [x | rest]) when f not in ["log", "log2", "log10"], do: [float_range(x) | if(f == "ldexp", do: rest, else: Enum.map(rest, &float_range/1))]
  defp floats(_, args), do: args

  @doc false
  # (from half a step below 2 ** 1024 on, a float rounds to it)
  @past_floats (1 <<< 1024) - (1 <<< 970)
  def float_range(x) when is_integer(x) and x >= @past_floats, do: :infinity
  def float_range(x) when is_integer(x) and x <= -@past_floats, do: :neg_infinity
  def float_range(x), do: x

  # --- Numbers -----------------------------------------------------------
  defp num(r, n, args, blk, env), do: num(r, ma(n), n, args, blk, env)

  defp num(a, :"+", _, [b], _, _) when is_number(b), do: a + b
  defp num(a, :to_int, _, [], _, _), do: trunc(a)
  defp num(a, :">>", _, [b], _, _) when is_integer(a) and is_integer(b), do: Bitwise.bsr(a, b)
  defp num(a, :"<<", _, [b], _, _) when is_integer(a) and is_integer(b), do: Bitwise.bsl(a, b)
  defp num(a, :"&", _, [b], _, _) when is_integer(a) and is_integer(b), do: Bitwise.band(a, b)
  defp num(a, :"|", _, [b], _, _) when is_integer(a) and is_integer(b), do: Bitwise.bor(a, b)
  defp num(a, :"^", _, [b], _, _) when is_integer(a) and is_integer(b), do: Bitwise.bxor(a, b)
  defp num(a, :"~", _, [], _, _) when is_integer(a), do: Bitwise.bnot(a)
  defp num(a, :"-", _, [b], _, _) when is_number(b), do: a - b
  defp num(a, :"*", _, [b], _, _) when is_number(b), do: a * b

  defp num(a, :"/", _, [b], _, _) when is_integer(a) and is_integer(b),
    do: if(b == 0, do: err("ZeroDivisionError", "divided by 0"), else: Integer.floor_div(a, b))

  defp num(a, :"/", _, [b], _, _) when is_number(b) do
    cond do
      b != 0 -> a / b
      a == 0 -> {:nan}
      a < 0 == (b === -0.0) -> :infinity
      true -> :neg_infinity
    end
  end

  defp num(a, :"%", _, [b], _, _) when is_integer(a) and is_integer(b),
    do: if(b == 0, do: err("ZeroDivisionError", "divided by 0"), else: Integer.mod(a, b))

  defp num(a, :"%", _, [b], _, _) when is_number(b), do: a - b * Float.floor(a / b)
  defp num(a, :"**", _, [b], _, _) when is_integer(a) and is_integer(b) and b >= 0, do: Integer.pow(a, b)
  defp num(0, :"**", _, [%Obj{class: "Rational"} = b], _, env) do
    if I.call(b, "negative?", [], nil, nil, env), do: err("ZeroDivisionError", "divided by 0"), else: if(I.call(b, "zero?", [], nil, nil, env), do: 1, else: 0)
  end

  defp num(0, :"**", _, [b], _, _) when is_integer(b), do: err("ZeroDivisionError", "divided by 0")

  # an exact fraction. (The class is Ruby code, compiled into programs that
  # have a `**` with an exponent that may be negative: Loader)
  defp num(a, :"**", _, [b], _, env) when is_integer(a) and is_integer(b) do
    if is_map_key(env.program.classes, "Rational"),
      do: I.call({:class, "Rational"}, "__new", [1, Integer.pow(a, -b)], nil, nil, env),
      else: err("NotImplementedError", "#{a} ** #{b} is a Rational, which this program doesn't mention: write Rational(#{a}) ** #{b}, or #{a}.0 ** #{b} for a Float")
  end

  defp num(a, :"**", _, [b], _, _) when a == 0 and is_number(b) and b < 0, do: :infinity

  defp num(a, :"**", _, [b], _, _) when is_number(b) do
    :math.pow(a, b)
  rescue
    ArithmeticError ->
      # (Erlang's floats have no infinity: too large, or the root of a negative)
      if a < 0 and trunc(b) != b,
        do: err("NotImplementedError", "a negative number to a fractional power is a Complex, which RuBEAM doesn't have"),
        else: if(a < 0 and rem(trunc(b), 2) != 0, do: :neg_infinity, else: :infinity)
  end

  defp num(a, :"<", _, [b], _, _) when is_number(b), do: a < b
  defp num(a, :">", _, [b], _, _) when is_number(b), do: a > b
  defp num(a, :"<=", _, [b], _, _) when is_number(b), do: a <= b
  defp num(a, :">=", _, [b], _, _) when is_number(b), do: a >= b
  defp num(a, :"<=>", _, [b], _, env) when is_number(b), do: I.compare(a, b, env)
  # `3 == BigDecimal("3")`: Numeric#== asks the other side
  defp num(a, :"==", _, [%RuBEAM.Obj{} = b], _, env), do: Values.truthy(I.call(b, "==", [a], nil, nil, env))

  # `1 + BigDecimal("1.5")`: the other operand's #coerce gives the pair to retry with
  defp num(a, op__m, op, [%RuBEAM.Obj{} = b], _, env) when op__m in ~w(+ - * / % ** < > <= >= <=> div divmod fdiv quo)a do
    coerces? = I.call(b, "respond_to?", [{:sym, "coerce"}, true], nil, nil, env) == true

    case coerces? && I.call(b, "coerce", [a], nil, nil, env) do
      [x, y] -> I.call(x, op, [y], nil, nil, env)
      _ when op__m == :"<=>" -> nil
      _ when op__m in ~w(< > <= >=)a -> err("ArgumentError", "comparison of #{Values.class_of(a)} with #{compared(b, env)} failed: coercion was not possible")
      _ -> err("TypeError", "#{Values.shown_class(Values.class_of(b))} can't be coerced into #{Values.class_of(a)}")
    end
  end

  defp num(_, :"<=>", _, [_], _, _), do: nil

  defp num(a, op__m, _op, [b], _, _) when op__m in ~w(+ - * / % **)a,
    do: err("TypeError", "#{if b == nil or is_boolean(b), do: inspect(b), else: Values.shown_class(Values.class_of(b))} can't be coerced into #{Values.class_of(a)}")

  defp num(a, op__m, _op, [b], _, env) when op__m in ~w(< > <= >=)a,
    do: err("ArgumentError", "comparison of #{Values.class_of(a)} with #{compared(b, env)} failed: coercion was not possible")

  defp num(a, :"-@", _, [], _, _), do: -a
  defp num(a, :"+@", _, [], _, _), do: a
  defp num(a, :abs, _, [], _, _), do: abs(a)
  defp num(a, n__m, _n, [], _, _) when n__m in [:to_i, :truncate], do: trunc(a)
  defp num(a, :to_f, _, [], _, _), do: a * 1.0
  defp num(a, n__m, _n, [], _, _) when n__m in [:to_s, :inspect], do: Values.num_to_s(a)
  defp num(a, :to_s, _, [base], _, _) when is_integer(a), do: String.downcase(Integer.to_string(a, base))
  defp num(a, :round, _, [], _, _), do: round(a)
  defp num(a, :round, _, [d], _, _) when is_integer(a) and d >= 0, do: a
  defp num(a, :round, _, [d], _, _), do: Float.round(a * 1.0, d)
  # finite numbers (infinities are their own values: see inf/5)
  defp num(_, n__m, n, [], _, _) when n__m in [:nan?, :infinite?], do: (if n == "nan?", do: false, else: nil)
  defp num(_, n__m, _n, [], _, _) when n__m in [:finite?, :real?], do: true
  defp num(a, :floor, _, [], _, _), do: floor(a)
  defp num(a, :ceil, _, [], _, _), do: ceil(a)
  defp num(a, :even?, _, [], _, _) when is_integer(a), do: rem(a, 2) == 0
  defp num(a, :odd?, _, [], _, _) when is_integer(a), do: rem(a, 2) != 0
  defp num(n, :nonzero?, _, [], _, _), do: if(n == 0, do: nil, else: n)
  defp num(a, :zero?, _, [], _, _), do: a == 0
  defp num(a, :positive?, _, [], _, _), do: a > 0
  defp num(a, :negative?, _, [], _, _), do: a < 0
  defp num(a, :integer?, _, [], _, _), do: is_integer(a)
  defp num(a, n__m, _n, [], _, _) when n__m in [:succ, :next], do: a + 1
  defp num(a, :pred, _, [], _, _), do: a - 1
  # without an encoding: one byte (0..255); with one (strings are UTF-8): the code point
  defp num(a, :chr, _, [], _, _) when is_integer(a) and a in 0..255, do: <<a>>
  defp num(a, :chr, _, [], _, _) when is_integer(a), do: err("RangeError", "#{a} out of char range")

  defp num(a, :chr, _, [_enc], _, _) when is_integer(a) do
    if a in 0..0x10FFFF and a not in 0xD800..0xDFFF,
      do: <<a::utf8>>,
      else: err("RangeError", "invalid codepoint 0x#{Integer.to_string(a, 16)} in UTF-8")
  end
  defp num(a, :fdiv, _, [b], _, _), do: a / b
  # floored division (Integer#div, Float#div -> Integer)
  defp num(a, :div, _, [b], _, _) when is_integer(a) and is_integer(b), do: if(b == 0, do: err("ZeroDivisionError", "divided by 0"), else: Integer.floor_div(a, b))
  defp num(a, :div, _, [b], _, _), do: if(b == 0, do: err("ZeroDivisionError", "divided by 0"), else: floor(a / b))
  defp num(a, :modulo, _, [b], _, env), do: num(a, :"%", "%", [b], nil, env)
  defp num(_, :divmod, _, [b], _, _) when is_number(b) and b == 0, do: err("ZeroDivisionError", "divided by 0")
  defp num(a, :divmod, _, [b], _, env), do: [num(a, :"/", "/", [b], nil, env) |> floor(), num(a, :"%", "%", [b], nil, env)]
  defp num(a, :gcd, _, [b], _, _), do: Integer.gcd(a, b)
  defp num(a, :anybits?, _, [m], _, _) when is_integer(a), do: Bitwise.band(a, m) != 0
  defp num(a, :allbits?, _, [m], _, _) when is_integer(a), do: Bitwise.band(a, m) == m
  defp num(a, :nobits?, _, [m], _, _) when is_integer(a), do: Bitwise.band(a, m) == 0
  defp num(a, n__m, _n, [], _, _) when is_integer(a) and n__m in [:numerator, :ord], do: a
  defp num(a, :denominator, _, [], _, _) when is_integer(a), do: 1
  defp num(a, :real, _, [], _, _), do: a
  defp num(a, :size, _, [], _, _) when is_integer(a), do: max(8, length(Integer.digits(abs(a), 256)))
  defp num(a, :bit_count, _, [], _, _) when is_integer(a) do
    if a < 0, do: err("ArgumentError", "bit_count is undefined for negative integers"), else: a |> :binary.encode_unsigned() |> popcount(0)
  end

  # bits needed in two's complement, sign excluded: (-1).bit_length == 0
  # Integer#[]: the bit at a position (two's complement, so -1[100] is 1)
  defp num(a, :"[]", _, [i], _, _) when is_integer(a) and is_integer(i), do: if(i < 0, do: 0, else: Bitwise.band(Bitwise.bsr(a, i), 1))
  defp num(a, :"[]", _, [i], _, _) when is_integer(a), do: err("TypeError", "no implicit conversion of #{if i == nil, do: "nil", else: Values.class_of(i)} into Integer")

  defp num(a, :bit_length, _, [], _, _) when is_integer(a), do: if(a < 0, do: bit_len(-a - 1), else: bit_len(a))
  defp num(a, :lcm, _, [b], _, _), do: div(abs(a * b), Integer.gcd(a, b))
  defp num(a, :gcdlcm, _, [b], _, env) when is_integer(a) and is_integer(b), do: [Integer.gcd(a, b), num(a, :lcm, "lcm", [b], nil, env)]
  defp num(a, :pow, _, [b], _, env), do: num(a, :"**", "**", [b], nil, env)

  defp num(a, :pow, _, [b, m], _, _) when is_integer(a) and is_integer(b) and is_integer(m) do
    cond do
      b < 0 -> err("RangeError", "Integer#pow() 1st argument cannot be negative when 2nd argument specified")
      m == 0 -> err("ZeroDivisionError", "divided by 0")
      true -> pow_mod(Integer.mod(a, m), b, m, Integer.mod(1, m))
    end
  end

  defp num(a, :pow, _, [b, _], _, _) when is_integer(a) and is_integer(b),
    do: err("TypeError", "Integer#pow() 2nd argument not allowed unless all arguments are integers")

  defp num(a, :remainder, _, [b], _, _) when is_integer(a) and is_integer(b),
    do: if(b == 0, do: err("ZeroDivisionError", "divided by 0"), else: rem(a, b))

  defp num(a, :remainder, _, [b], _, _) when is_number(b) and b != 0, do: :math.fmod(a, b)
  defp num(a, :coerce, _, [b], _, _) when is_integer(a) and is_integer(b), do: [b, a]
  defp num(a, :coerce, _, [b], _, _) when is_number(b), do: [b * 1.0, a * 1.0]
  defp num(a, :digits, _, _, _, _) when is_integer(a) and a < 0, do: err("Math::DomainError", "out of domain")

  defp num(a, :digits, _, [b], _, _) when is_integer(a) and is_integer(b) do
    cond do
      b < 0 -> err("ArgumentError", "negative radix")
      b < 2 -> err("ArgumentError", "invalid radix #{b}")
      true -> a |> Integer.digits(b) |> Enum.reverse()
    end
  end

  defp num(a, :digits, _, [], _, _), do: a |> Integer.digits() |> Enum.reverse()
  defp num(a, :between?, _, [lo, hi], _, _), do: a >= lo and a <= hi

  defp num(a, :times, _, [], nil, _), do: Values.to_list({:range, 0, a, true})

  defp num(a, :times, _, [], blk, env),
    do: (Enum.each(Values.to_list({:range, 0, a, true}), &yield1(blk, &1, env)); a)

  defp num(a, :upto, _, [b], blk, env), do: rng({:range, a, b, false}, :each, "each", [], blk, env)

  defp num(a, :downto, _, [b], blk, env) do
    xs = if b > a, do: [], else: Enum.to_list(a..b//-1)
    if blk, do: (Enum.each(xs, &yield1(blk, &1, env)); a), else: xs
  end

  # step(limit = nil, by = 1) / step(by:, to:): a list without a block
  defp num(a, :step, _, [{:hash, kw}], blk, env),
    do: num(a, :step, "step", [kwget(kw, "to"), kwget(kw, "by") || 1], blk, env)

  defp num(a, :step, _, args, blk, env) when length(args) <= 2 do
    {limit, by} =
      case args do
        [] -> {nil, 1}
        [l] -> {l, 1}
        [l, b] -> {l, b}
      end

    if by == 0, do: err("ArgumentError", "step can't be 0")

    cond do
      limit == nil and blk != nil ->
        Stream.iterate(a, &(&1 + by)) |> Enum.each(&yield1(blk, &1, env))

      limit == nil ->
        err("NotImplementedError", "endless step without a block")

      true ->
        float? = is_float(a) or is_float(limit) or is_float(by)
        count = if float?, do: floor((limit - a) / by + 1.0e-9), else: div(limit - a, by)
        xs = if count < 0, do: [], else: for(i <- 0..count, do: if(float?, do: a + i * by * 1.0, else: a + i * by))
        if blk, do: (Enum.each(xs, &yield1(blk, &1, env)); a), else: xs
    end
  end

  defp num(a, n__m, n, args, blk, env), do: generic(a, n__m, n, args, blk, env)

  defp kwget(kw, k), do: Enum.find_value(kw, fn {{:sym, ^k}, v} -> v; _ -> nil end)

  # --- String ------------------------------------------------------------
  # String methods given a Regexp go to RuBEAM.Regexp (Elixir Regex underneath)
  # with a block, split yields each field and answers the string
  # (`value.split(/\s+/) { |token| tokens << token }` in token_list)
  defp string(s, :split, n, args, blk, env) when blk != nil do
    Enum.each(string(s, :split, n, args, nil, env), &yield1(blk, &1, env))
    s
  end

  defp string(s, n__m, n, [{:regex, _, _} | _] = args, blk, env)
       when n__m in ~w(=~ !~ match match? [] slice index scan split sub gsub start_with?)a,
       do: RuBEAM.Regexp.str(s, n, args, blk, env)

  defp string(s, :"=~", _, [nil], _, _), do: (_ = s; nil)

  # an object that stands for a String (a MIME type) says whether it's this one
  defp string(s, :"==", _, [%Obj{ivars: ivars} = o], _, env) do
    case ivars do
      %{__value__: v} when is_binary(v) -> s == v
      _ -> I.responds?(o, "to_str", env) and t?(I.call(o, "==", [s], nil, nil, env))
    end
  end

  defp string(s, :"+", _, [o], _, _) when is_binary(o), do: s <> o
  # (a String subclass's instance, SafeBuffer: its string; the result is a String)
  defp string(s, :"+", _, [%Obj{ivars: %{__value__: o}}], _, _) when is_binary(o), do: s <> o
  defp string(_, :"+", _, [o], _, _), do: err("TypeError", "no implicit conversion of #{Values.class_of(o)} into String")
  defp string(s, :"*", _, [n], _, _) when is_integer(n) and n >= 0, do: times(s, n)
  defp string(_, :"*", _, [n], _, _) when is_integer(n), do: err("ArgumentError", "negative argument")
  defp string(s, :"*", _, [f], _, env) when is_float(f), do: string(s, :"*", "*", [trunc(f)], nil, env)
  defp string(_, :"*", _, [nil], _, _), do: err("TypeError", "no implicit conversion of nil into Integer")
  defp string(s, :"%", _, [args], _, env), do: format(s, if(is_list(args), do: args, else: [args]), env)
  defp string(s, op__m, op, [o], _, _) when is_binary(o) and op__m in ~w(< > <= >=)a, do: apply(Kernel, String.to_existing_atom(op), [s, o])
  defp string(s, :"<=>", _, [o], _, env) when is_binary(o), do: I.compare(s, o, env)
  defp string(s, :"<=>", _, [%Obj{ivars: %{__value__: o}}], _, env) when is_binary(o), do: I.compare(s, o, env)
  defp string(s, n__m, _n, [], _, _) when n__m in [:length, :size], do: RuBEAM.Str.length(s)
  defp string(s, :bytesize, _, [], _, _), do: byte_size(s)
  # +"x" / -"x" (unfrozen / frozen copies): strings are values, so both are the string
  defp string(s, op__m, _op, [], _, _) when op__m in [:"+@", :"-@", :dup, :freeze], do: s

  defp string(s, :byteslice, _, [start, len], _, _) when is_integer(start) and is_integer(len) do
    size = byte_size(s)
    start = if start < 0, do: size + start, else: start
    if start < 0 or start > size or len < 0, do: nil, else: binary_part(s, start, min(len, size - start))
  end

  defp string(s, :byteslice, _, [i], _, _) when is_integer(i) do
    case string(s, :byteslice, "byteslice", [i, 1], nil, nil) do
      "" -> nil
      r -> r
    end
  end

  defp string(s, :clamp, _, [{:range, lo, hi, _}], _, env), do: clamp(s, lo, hi, env)
  defp string(s, :clamp, _, [lo, hi], _, env), do: clamp(s, lo, hi, env)

  defp string(s, :byteslice, _, [{:range, a, b, excl}], _, _) do
    size = byte_size(s)
    a = if a == nil, do: 0, else: a
    a = if a < 0, do: size + a, else: a
    b = cond do
      b == nil -> size - 1
      b < 0 and excl -> size + b - 1
      b < 0 -> size + b
      excl -> b - 1
      true -> b
    end
    string(s, :byteslice, "byteslice", [a, max(b - a + 1, 0)], nil, nil)
  end
  defp string(s, :upcase, _, [], _, _), do: String.upcase(s)
  defp string(s, :downcase, _, [], _, _), do: String.downcase(s)
  defp string(s, :capitalize, _, [], _, _), do: String.capitalize(s)
  defp string(s, :downcase, _, [{:sym, "fold"}], _, _), do: :string.casefold(s)
  defp string(s, :downcase, _, [{:sym, "ascii"}], _, _), do: String.downcase(s, :ascii)
  defp string(s, :upcase, _, [{:sym, "ascii"}], _, _), do: String.upcase(s, :ascii)
  defp string(s, :capitalize, _, [{:sym, "ascii"}], _, _), do: String.capitalize(s, :ascii)
  defp string(_, n__m, _, [{:sym, "fold"}], _, _) when n__m in [:upcase, :capitalize, :swapcase], do: err("ArgumentError", "option :fold only allowed for downcasing")
  defp string(_, n__m, _, [{:sym, o}], _, _) when n__m in [:downcase, :upcase, :capitalize, :swapcase] and o not in ["ascii", "turkic", "lithuanian"],
    do: err("ArgumentError", "invalid option")
  # (characters are codepoints, as in Ruby, not Elixir's graphemes; whitespace
  # is ASCII and NUL: RuBEAM.Str)
  defp string(s, :reverse, _, [], _, _), do: RuBEAM.Str.reverse(s)
  defp string(s, :strip, _, [], _, _), do: RuBEAM.Str.strip(s)
  defp string(s, :lstrip, _, [], _, _), do: RuBEAM.Str.lstrip(s)
  defp string(s, :rstrip, _, [], _, _), do: RuBEAM.Str.rstrip(s)
  defp string(s, :chop, _, [], _, _), do: RuBEAM.Str.chop(s)
  defp string(s, :chomp, _, sep, _, _) when sep in [[], ["\n"]], do: s |> String.replace_suffix("\n", "") |> String.replace_suffix("\r", "")
  defp string(s, :chomp, _, [nil], _, _), do: s
  # chomp("") removes all trailing line breaks
  defp string(s, :chomp, _, [""], _, _), do: String.replace(s, ~r/(\r?\n)+\z/, "")
  defp string(s, :chomp, _, [suffix], _, _) when is_binary(suffix), do: String.replace_suffix(s, suffix, "")
  defp string(s, :chars, _, [], _, _), do: RuBEAM.Str.chars(s)
  # Strings are always UTF-8 (RuBEAM.Encoding): other encodings appear only as
  # the source or target of encode, at the boundary.
  defp string(s, :encode, _, args, _, _) do
    {args, opts} = enc_opts(args)

    case args do
      [] -> RuBEAM.Encoding.encode(s, "UTF-8", "UTF-8", opts)
      [to] -> RuBEAM.Encoding.encode(s, to, "UTF-8", opts)
      [to, from] -> RuBEAM.Encoding.encode(s, to, from, opts)
    end
  end

  defp string(s, :force_encoding, _, [enc], _, _), do: RuBEAM.Encoding.force(s, enc)
  defp string(s, :encoding, _, [], _, _), do: {:encoding, RuBEAM.Encoding.of(s)}
  # a byte string (for encode's source) is just the same bytes
  defp string(s, :b, _, [], _, _), do: s
  defp string(s, :valid_encoding?, _, [], _, _), do: String.valid?(s)
  defp string(s, :ascii_only?, _, [], _, _), do: ascii_only?(s)
  defp string(s, :scrub, _, [], _, _), do: String.replace_invalid(s, "\uFFFD")
  defp string(s, :scrub, _, [rep], _, _) when is_binary(rep), do: String.replace_invalid(s, rep)
  defp string(s, :unicode_normalize, _, [], _, _), do: :unicode.characters_to_nfc_binary(s)
  defp string(s, :unicode_normalize, _, [{:sym, f}], _, _), do: apply(:unicode, :"characters_to_#{f}_binary", [s])
  defp string(s, :codepoints, _, [], _, _), do: String.to_charlist(s)
  defp string(s, :unpack, _, ["U*"], _, _), do: String.to_charlist(s)
  defp string(s, :unpack, _, ["C*"], _, _), do: :binary.bin_to_list(s)
  defp string(s, :bytes, _, [], _, _), do: :binary.bin_to_list(s)

  defp string(s, :getbyte, _, [i], _, _) when is_integer(i) do
    j = if i < 0, do: byte_size(s) + i, else: i
    if j >= 0 and j < byte_size(s), do: :binary.at(s, j)
  end
  # hex: "H*" (whole string, high nibble first) / "H2H2…" (one byte each)
  defp string(s, :unpack1, _, ["H*"], _, _), do: Base.encode16(s, case: :lower)
  defp string(s, :unpack, _, ["H*"], _, _), do: [Base.encode16(s, case: :lower)]

  defp string(s, :unpack, _, [fmt], _, _) when is_binary(fmt) and fmt != "", do: RuBEAM.Pack.unpack(s, fmt)
  defp string(s, :unpack1, _, [fmt], _, _) when is_binary(fmt) and fmt != "", do: List.first(RuBEAM.Pack.unpack(s, fmt))
  defp string(s, :lines, _, [], _, _), do: Regex.split(~r/(?<=\n)/, s, trim: true)
  defp string(s, :lines, _, [{:hash, _} = kw], _, _), do: lines_chomp(s, kw)

  # without a block: the lines (an array stands in for the enumerator)
  defp string(s, :each_line, _, args, nil, env) when args == [] or (length(args) == 1 and elem(hd(args), 0) == :hash),
    do: string(s, :lines, "lines", args, nil, env)

  defp string(s, :each_line, _, args, blk, env) when args == [] or (length(args) == 1 and elem(hd(args), 0) == :hash) do
    Enum.each(string(s, :lines, "lines", args, nil, env), &yield1(blk, &1, env))
    s
  end

  defp string(s, :each_line, n, [sep], blk, env) when is_binary(sep) and sep != "", do: string(s, :each_line, n, [sep, {:hash, []}], blk, env)

  defp string(s, :each_line, _, [sep, {:hash, kw}], blk, env) when is_binary(sep) and sep != "" do
    {last, ended} = s |> :binary.split(sep, [:global]) |> List.pop_at(-1)
    chomp? = t?(elem(Values.h_find(kw, {:sym, "chomp"}) || {nil, nil}, 1))
    lines = Enum.map(ended, &if(chomp?, do: &1, else: &1 <> sep)) ++ if(last == "", do: [], else: [last])
    if blk, do: (Enum.each(lines, &yield1(blk, &1, env)); s), else: lines
  end

  # (a String is a pattern here, for scan the text itself)
  defp string(s, n__m, n, [o | rest], blk, env) when n__m in [:match, :match?] and is_binary(o), do: call(s, n__m, n, [RuBEAM.Regexp.new(o) | rest], blk, env)
  defp string(s, :scan, n, [o], blk, env) when is_binary(o), do: call(s, :scan, n, [RuBEAM.Regexp.new(Regex.escape(o))], blk, env)

  # (nil and " " split on runs of ASCII whitespace, as Ruby does: not on
  # U+3000 or a no-break space, which String.split/1 took for whitespace too)
  defp string(s, :split, _, [], _, _), do: awk_split(s, 0)
  defp string(s, :split, _, [nil], _, _), do: awk_split(s, 0)
  defp string(s, :split, _, [nil, limit], _, _) when is_integer(limit), do: awk_split(s, limit)
  defp string(s, :split, _, [sep], _, _) when is_binary(sep), do: string(s, :split, "split", [sep, 0], nil, nil)

  # limit > 0: at most `limit` fields; < 0: keep trailing empty fields; 0: drop them.
  # " " is awk-style: runs of whitespace, leading whitespace ignored.
  defp string(s, :split, _, [sep, limit], _, _) when is_binary(sep) and is_integer(limit) do
    parts =
      cond do
        sep == " " -> awk_split(s, limit)
        limit == 1 -> if s == "", do: [], else: [s]
        sep == "" and limit > 0 -> chars_split(s, limit)
        sep == "" -> String.codepoints(s)
        limit > 0 -> String.split(s, sep, parts: limit)
        true -> String.split(s, sep)
      end

    cond do
      s == "" -> []
      sep == " " -> parts
      limit == 0 -> drop_trailing_empty(parts)
      true -> parts
    end
  end
  defp string(s, :include?, _, [o], _, _) when is_binary(o), do: String.contains?(s, o)
  # the last position the pattern matches at
  defp string(s, :rindex, _, [pat | rest], _, env) do
    len = RuBEAM.Str.length(s)
    from =
      case Enum.map(rest, &RuBEAM.CoreArgs.int(&1, env)) do
        [] -> len
        [i] when i < 0 -> i + len
        [i] -> min(i, len)
      end

    cond do
      from < 0 -> nil
      is_binary(pat) -> RuBEAM.Str.rindex(s, pat, from)
      true -> Enum.find(from..0//-1, &(call(s, :index, "index", [pat, &1], nil, env) == &1))
    end
  end

  defp string(s, :partition, _, [sep], _, env) do
    case call(s, :index, "index", [sep], nil, env) do
      nil -> [s, "", ""]
      i -> split3(s, i, if(is_binary(sep), do: sep, else: call(s, :"[]", "[]", [sep], nil, env)))
    end
  end

  defp string(s, :rpartition, _, [sep], _, env) do
    case call(s, :rindex, "rindex", [sep], nil, env) do
      nil -> ["", "", s]
      i ->
        b = RuBEAM.Str.offset(s, i)
        split3(s, i, if(is_binary(sep), do: sep, else: call(binary_part(s, b, byte_size(s) - b), :"[]", "[]", [sep], nil, env)))
    end
  end

  defp string(s, :between?, _, [lo, hi], _, env), do: I.compare(s, lo, env) >= 0 and I.compare(s, hi, env) <= 0
  defp string(s, :start_with?, _, os, _, _), do: String.starts_with?(s, RuBEAM.CoreArgs.plain(os))
  defp string(s, :delete_prefix, _, [p], _, _), do: (if String.starts_with?(s, p), do: binary_part(s, byte_size(p), byte_size(s) - byte_size(p)), else: s)
  defp string(s, :delete_suffix, _, [p], _, _), do: (if String.ends_with?(s, p), do: binary_part(s, 0, byte_size(s) - byte_size(p)), else: s)
  defp string(s, :end_with?, _, os, _, _), do: String.ends_with?(s, RuBEAM.CoreArgs.plain(os))
  defp string(s, :empty?, _, [], _, _), do: s == ""

  defp string(s, :index, _, [o], _, _) do
    case :binary.match(s, o) do
      {i, _} -> RuBEAM.Str.length(binary_part(s, 0, i))
      :nomatch -> nil
    end
  end

  # index(needle, start): start is a character offset (negative from the end)
  defp string(s, :index, _, [o, start], _, _) when is_binary(o) and is_integer(start) do
    len = RuBEAM.Str.length(s)
    st = if start < 0, do: len + start, else: start

    if st < 0 or st > len do
      nil
    else
      skip = RuBEAM.Str.offset(s, st)

      case :binary.match(s, o, scope: {skip, byte_size(s) - skip}) do
        {i, _} -> RuBEAM.Str.length(binary_part(s, 0, i))
        :nomatch -> nil
      end
    end
  end

  # byteindex(needle, start), byterindex(needle, start): the same in bytes
  defp string(s, n__m, _, [pat | rest], _, env) when n__m in [:byteindex, :byterindex] and (rest == [] or is_integer(hd(rest))) do
    size = byte_size(s)
    back? = n__m == :byterindex

    from =
      case rest do
        [] -> if(back?, do: size, else: 0)
        [i] when i < 0 -> size + i
        [i] -> if(back?, do: min(i, size), else: i)
      end

    cond do
      from < 0 or from > size ->
        nil

      from < size and Bitwise.band(:binary.at(s, from), 0xC0) == 0x80 and String.valid?(s) ->
        err("IndexError", "offset #{from} does not land on character boundary")

      is_binary(pat) and back? ->
        n = byte_size(pat)
        Enum.find(min(from, size - n)..0//-1, &(binary_part(s, &1, n) == pat))

      pat == "" ->
        from

      is_binary(pat) ->
        case :binary.match(s, pat, scope: {from, size - from}) do
          {i, _} -> i
          :nomatch -> nil
        end

      true ->
        chars = RuBEAM.Str.length(binary_part(s, 0, from))
        {m, n} = if back?, do: {:rindex, "rindex"}, else: {:index, "index"}
        i = call(s, m, n, [pat, chars], nil, env)
        i && RuBEAM.Str.offset(s, i)
    end
  end

  defp string(s, :to_i, _, [], _, _) do
    case Integer.parse(String.trim_leading(s)) do
      # (`1_000`, `0d19`)
      {_, <<c, _::binary>>} when c in ~c"_dD" -> Values.leading_integer(s, 10)
      {n, _} -> n
      :error -> 0
    end
  end

  # (0: the base its prefix says)
  defp string(s, :to_i, _, [base], _, _) when is_integer(base) and (base in 2..36 or base == 0), do: Values.leading_integer(s, base)

  defp string(s, :to_f, _, [], _, _) do
    case Float.parse(String.trim_leading(s)) do
      {f, _} -> f
      :error -> 0.0
    end
  end

  defp string(s, n__m, _n, [], _, _) when n__m in [:to_s, :to_str], do: s
  defp string(s, n__m, _n, [], _, _) when n__m in [:to_sym, :intern], do: {:sym, s}
  defp string(s, :inspect, _, [], _, _), do: RuBEAM.Str.inspect(s)

  # Ruby character sets ("a-z", "^0-9"): every set must match (intersection)
  # (count and delete read the string in place: no list of its characters)
  defp string(s, :delete, _, [_ | _] = sets, _, _) when is_binary(hd(sets)),
    do: delete_scan(s, s, cmask(csets(sets)), 0)

  defp string(s, :count, _, [_ | _] = sets, _, _) when is_binary(hd(sets)),
    do: count_in(s, cmask(csets(sets)), 0)
  # runs of the same character (in the sets, when given) collapse to one
  defp string(s, :squeeze, _, sets, _, _) when sets == [] or is_binary(hd(sets)),
    do: s |> cps() |> squeeze(if(sets == [], do: nil, else: csets(sets)), nil, []) |> from_cps(s)

  defp string(s, :swapcase, _, [{:sym, "ascii"}], _, _),
    do: for(<<c <- s>>, into: "", do: <<if(c in ?A..?Z, do: c + 32, else: if(c in ?a..?z, do: c - 32, else: c))>>)

  # (runs of the same translated character collapse to one)
  defp string(s, :tr_s, _, [from, to], _, _) when is_binary(from) and is_binary(to) do
    {neg, map, _} = tr_table(from, to)

    s
    |> String.codepoints()
    |> Enum.map(fn <<c::utf8>> = ch -> if(is_map_key(map, c) != neg, do: {:tr, tr(ch, from, to)}, else: ch) end)
    |> Enum.chunk_by(&(&1))
    |> Enum.map_join(fn [{:tr, c} | _] -> c; same -> Enum.join(same) end)
  end

  # (Ruby 4: the characters to strip, as `delete` takes them)
  defp string(s, n__m, _n, [_ | _] = sets, _, _) when n__m in [:strip, :lstrip, :rstrip] and is_binary(hd(sets)) do
    cs = csets(sets)
    drop = fn chars -> Enum.drop_while(chars, &in_sets?(&1, cs)) end
    chars = cps(s)
    chars = if n__m == :rstrip, do: chars, else: drop.(chars)
    if(n__m == :lstrip, do: chars, else: chars |> :lists.reverse() |> drop.() |> :lists.reverse()) |> from_cps(s)
  end

  defp string(s, :swapcase, _, [], _, _) do
    if RuBEAM.Str.valid?(s),
      do: :unicode.characters_to_binary(:lists.map(&swapcase/1, String.to_charlist(s))),
      else: string(s, :swapcase, "swapcase", [{:sym, "ascii"}], nil, nil)
  end

  defp string(s, :chr, _, [], _, _), do: RuBEAM.Str.first(s)
  defp string(s, :dedup, _, [], _, _), do: s
  defp string(s, :grapheme_clusters, _, [], _, _), do: String.graphemes(s)
  defp string(s, :unicode_normalized?, _, [], _, _), do: :unicode.characters_to_nfc_binary(s) == s
  defp string(s, :sum, _, bits, _, _), do: rem(Enum.sum(:binary.bin_to_list(s)), Integer.pow(2, List.first(bits, 16)))

  defp string(s, :each_codepoint, _, [], nil, _), do: {:enum, String.to_charlist(s), "map"}

  defp string(s, :oct, _, [], _, _), do: Values.leading_integer(s, :oct)

  defp string(s, n__m, _n, [], _, _) when n__m in [:succ, :next], do: RuBEAM.Str.succ(s)
  defp string(s, :upto, _, [b | ex], nil, _), do: RuBEAM.Str.upto(s, b, ex == [true])
  defp string(s, :upto, _, [b | ex], blk, env), do: (Enum.each(RuBEAM.Str.upto(s, b, ex == [true]), &yield1(blk, &1, env)); s)

  # casecmp folds ASCII only; casecmp? folds Unicode
  defp string(s, :casecmp, _, [o], _, _) when is_binary(o) do
    a = ascii_downcase(s)
    b = ascii_downcase(o)
    cond do
      a < b -> -1
      a > b -> 1
      true -> 0
    end
  end

  defp string(s, :casecmp?, _, [o], _, _) when is_binary(o), do: String.downcase(s) == String.downcase(o)
  defp string(s, n__m, n, [%Obj{ivars: %{__value__: o}}], blk, env) when n__m in [:casecmp, :casecmp?] and is_binary(o), do: string(s, n__m, n, [o], blk, env)
  defp string(_s, n__m, _n, [_], _, _) when n__m in [:casecmp, :casecmp?], do: nil

  # inspect, with non-ASCII characters as \uXXXX
  defp string(s, :dump, _, [], _, _) do
    s
    |> RuBEAM.Str.inspect()
    # control characters as \xNN (inspect writes \u00NN)
    |> then(&Regex.replace(~r/\\u00([0-7][0-9A-F])/, &1, "\\\\x\\1"))
    |> String.to_charlist()
    |> Enum.map_join(fn
      c when c < 128 -> <<c>>
      c when c <= 0xFFFF -> "\\u" <> String.pad_leading(Integer.to_string(c, 16), 4, "0")
      c -> "\\u{" <> Integer.to_string(c, 16) <> "}"
    end)
  end
  defp string(s, :ord, _, [], _, _) do
    case s do
      <<c::utf8, _::binary>> -> c
      <<c, _::binary>> -> c
      "" -> err("ArgumentError", "empty string")
    end
  end
  defp string(s, n__m, _n, [i], _, _) when n__m in [:"[]", :slice] and is_integer(i), do: RuBEAM.Str.at(s, i)
  defp string(s, n__m, _n, [i, l], _, _) when n__m in [:"[]", :slice] and is_integer(i) and is_integer(l), do: RuBEAM.Str.slice(s, i, l)

  # (s[i..]: no length needed)
  defp string(s, n__m, _n, [{:range, a, nil, _}], _, _) when n__m in [:"[]", :slice] and is_integer(a) and a >= 0,
    do: RuBEAM.Str.drop(s, a)

  defp string(s, n__m, _n, [{:range, _, _, _} = r], _, _) when n__m in [:"[]", :slice] do
    len = RuBEAM.Str.length(s)

    case span(len, r) do
      {i, n} when i + n >= len and i <= len -> RuBEAM.Str.drop(s, i)
      {i, n} when i <= len -> RuBEAM.Str.slice(s, i, n)
      _ -> nil
    end
  end

  defp string(s, n__m, _n, [o], _, _) when n__m in [:"[]", :slice] and is_binary(o),
    do: if(String.contains?(s, o), do: o, else: nil)

  # a String pattern: with a block, a Hash or a backslash (`\\0`) in the
  # replacement, as the Regexp of it
  defp string(s, op__m, op, [p | rest], blk, env)
       when op__m in [:sub, :gsub] and is_binary(p) and ((rest == [] and blk != nil) or (rest != [] and tl(rest) == [])) do
    plain? = match?([r] when is_binary(r), rest) and :binary.match(hd(rest), "\\") == :nomatch

    cond do
      plain? -> String.replace(s, p, hd(rest), global: op__m == :gsub)
      p != "" and :binary.match(s, p) == :nomatch -> s
      true -> RuBEAM.Regexp.str(s, op, [{:regex, RuBEAM.Regexp.escape(p), ""} | rest], if(rest == [], do: blk), env)
    end
  end
  defp string(s, :tr, _, [from, to], _, _) when is_binary(from) and is_binary(to), do: tr(s, from, to)

  defp string(s, :tr, _, [from, to], _, env),
    do: tr(s, RuBEAM.CoreArgs.str(from, env), RuBEAM.CoreArgs.str(to, env))

  # Ruby 4.1: `tr(hash)`, each character mapped by the hash (single-character keys)
  defp string(_, :tr, _, [x], _, _) when not is_struct(x) and not is_tuple(x),
    do: err("TypeError", "wrong argument type #{if x == nil, do: "nil", else: Values.shown_class(Values.class_of(x))} (expected Hash)")

  defp string(s, :tr, n, [{:mhash, _, _} = h], blk, env), do: string(s, :tr, n, [Values.hn(h)], blk, env)
  defp string(s, :tr, _, [{:hash, pairs}], _, _) do
    for {k, v} <- pairs, x <- [k, v], not is_binary(x),
        do: err("TypeError", "no implicit conversion of #{if x == nil, do: "nil", else: Values.shown_class(Values.class_of(x))} into String")

    if Enum.any?(pairs, fn {k, _} -> length(RuBEAM.Str.chars(k)) != 1 end), do: err("ArgumentError", "keys must be of size 1")
    if not String.valid?(s), do: err("ArgumentError", "invalid byte sequence in UTF-8")

    map = Map.new(pairs)
    s |> RuBEAM.Str.chars() |> Enum.map_join(&Map.get(map, &1, &1))
  end

  # (other arguments: generic, which converts them or says what was wrong)
  defp string(_s, n__m, _n, [n, ""], _, _) when n__m in [:ljust, :rjust, :center] and is_integer(n), do: err("ArgumentError", "zero width padding")
  defp string(s, n__m, _n, [n | pad], _, _) when n__m in [:ljust, :rjust, :center] and is_integer(n) and (pad == [] or (tl(pad) == [] and is_binary(hd(pad)))),
    do: RuBEAM.Str.pad(s, n, List.first(pad, " "), pad_side(n__m))

  defp string(s, :each_char, _, [], nil, _), do: RuBEAM.Str.chars(s)
  defp string(s, :each_byte, _, [], nil, _), do: :binary.bin_to_list(s)
  defp string(s, :each_char, _, [], blk, env), do: (Enum.each(RuBEAM.Str.chars(s), &yield1(blk, &1, env)); s)
  defp string(s, :each_grapheme_cluster, _, [], nil, _), do: {:enum, String.graphemes(s), "each"}
  defp string(s, :each_grapheme_cluster, _, [], blk, env), do: (Enum.each(String.graphemes(s), &yield1(blk, &1, env)); s)
  defp string(s, :each_byte, _, [], blk, env), do: (Enum.each(:binary.bin_to_list(s), &yield1(blk, &1, env)); s)
  defp string(s, :hex, _, [], _, _), do: Values.leading_integer(s, 16)
  defp string(s, n__m, n, args, blk, env), do: generic(s, n__m, n, args, blk, env)

  defp drop_trailing_empty(parts),
    do: parts |> Enum.reverse() |> Enum.drop_while(&(&1 == "")) |> Enum.reverse()

  # Ruby tr: ranges (a-z), ^negation, last `to` char repeats. The table is built
  # once per (from, to) pair and cached; ASCII strings take a byte fast path.
  defp tr(s, from, to) do
    {neg, map, last} = tr_table(from, to)

    if neg do
      for <<c::utf8 <- s>>, into: "", do: if(Map.has_key?(map, c), do: <<c::utf8>>, else: last)
    else
      for <<c::utf8 <- s>>, into: "", do: (case map do %{^c => r} -> r; _ -> <<c::utf8>> end)
    end
  end

  defp tr_table(from, to) do
    key = {:rubeam_tr, from, to}

    case :persistent_term.get(key, nil) do
      nil ->
        {neg, from} = if String.starts_with?(from, "^") and from != "^", do: {true, binary_part(from, 1, byte_size(from) - 1)}, else: {false, from}
        f = tr_expand(from)
        t = Enum.map(tr_expand(to), &<<&1::utf8>>)
        last = List.last(t) || ""
        map = if neg, do: Map.new(f, &{&1, true}), else: f |> Enum.with_index() |> Map.new(fn {c, i} -> {c, Enum.at(t, i, last)} end)
        :persistent_term.put(key, {neg, map, last})
        {neg, map, last}

      table ->
        table
    end
  end

  defp tr_expand(str), do: str |> String.to_charlist() |> tr_ranges()
  defp tr_ranges([a, ?-, b | rest]) when a <= b, do: Enum.to_list(a..b) ++ tr_ranges(rest)
  defp tr_ranges([c | rest]), do: [c | tr_ranges(rest)]
  defp tr_ranges([]), do: []

  # --- Symbol ------------------------------------------------------------
  # Encoding objects: {:encoding, canonical_name}
  defp encoding({:encoding, n}, m__m, _m, [], _, _) when m__m in [:to_s, :name], do: n
  defp encoding({:encoding, "ASCII-8BIT"}, :inspect, _, [], _, _), do: "#<Encoding:BINARY (ASCII-8BIT)>"
  defp encoding({:encoding, n}, :inspect, _, [], _, _), do: "#<Encoding:#{n}>"
  defp encoding({:encoding, n}, :ascii_compatible?, _, [], _, _), do: n not in ["UTF-16LE", "UTF-16BE", "UTF-16", "UTF-32LE", "UTF-32BE"]
  defp encoding({:encoding, n}, :dummy?, _, [], _, _), do: n in ["UTF-16", "UTF-32", "UTF-7", "ISO-2022-JP"]
  defp encoding(e, m__m, m, args, blk, env), do: generic(e, m__m, m, args, blk, env)

  # as Ruby writes a symbol: bare when it reads back as one (`:a?`, `:[]=`,
  # `:@iv`), quoted otherwise (`:"de-AT"`)
  @sym_ops ~w(+ - * / % ** == === != =~ !~ < <= > >= <=> << >> & | ^ ~ ! [] []= +@ -@ `)
  def sym_inspect(s) do
    if s in @sym_ops or Regex.match?(~r/\A(?:[\p{L}_][\p{L}\p{N}_]*[?!=]?|@@?[\p{L}_][\p{L}\p{N}_]*|\$[\p{L}_][\p{L}\p{N}_]*)\z/u, s),
      do: ":" <> s,
      else: ":" <> RuBEAM.Str.inspect(s)
  end

  # a Hash's symbol key (`{a: 1, "de-AT": 2}`)
  defp sym_key(s), do: if(Regex.match?(~r/\A[\p{L}_][\p{L}\p{N}_]*[?!]?\z/u, s), do: s, else: RuBEAM.Str.inspect(s))

  defp sym({:sym, s}, n__m, _n, [], _, _) when n__m in [:to_s, :name, :id2name], do: s
  defp sym(r, :to_sym, _, [], _, _), do: r
  defp sym({:sym, s}, :to_proc, _, [], _, _), do: {:symproc, s}
  defp sym({:sym, s}, :inspect, _, [], _, _), do: sym_inspect(s)
  defp sym({:sym, s}, n__m, _n, [], _, _) when n__m in [:length, :size], do: RuBEAM.Str.length(s)
  defp sym({:sym, s}, :upcase, _, [], _, _), do: {:sym, String.upcase(s)}
  defp sym({:sym, a}, :"<=>", _, [{:sym, b}], _, env), do: I.compare(a, b, env)
  defp sym(_, :"<=>", _, [_], _, _), do: nil
  defp sym(a, :between?, _, [lo, hi], _, env), do: I.compare(a, lo, env) >= 0 and I.compare(a, hi, env) <= 0
  defp sym({:sym, s}, n__m, n, [{:regex, _, _} | _] = args, blk, env) when n__m in [:"=~", :"!~", :match, :match?],
    do: string(s, n__m, n, args, blk, env)

  # String-like queries answer from the name; case changes and succ give a Symbol
  defp sym({:sym, s}, n__m, n, args, blk, env)
       when n__m in ~w(start_with? end_with? [] slice empty? =~ match match? encoding casecmp casecmp?)a,
       do: string(s, n__m, n, Enum.map(args, fn {:sym, x} when n in ~w(casecmp casecmp?) -> x; a -> a end), blk, env)

  defp sym({:sym, s}, n__m, n, [], blk, env) when n__m in ~w(downcase capitalize swapcase succ next)a,
    do: {:sym, string(s, n__m, n, [], blk, env)}
  defp sym(r, n__m, n, args, blk, env), do: generic(r, n__m, n, args, blk, env)

  # --- Array -------------------------------------------------------------
  # (an enumerator that knows it's each: with_index gives the array back)
  defp arr(a, :each, _, [], nil, _), do: {:enum, a, "each"}
  defp arr(a, :each, _, [], blk, env), do: (Enum.each(a, &yield1(blk, &1, env)); a)

  defp arr(a, :each_with_index, _, [], nil, _), do: Enum.with_index(a, fn x, i -> [x, i] end)

  defp arr(a, :each_with_index, _, [], blk, env),
    do: (Enum.each(Enum.with_index(a), fn {x, i} -> I.call_block(blk, [x, i], env) end); a)

  defp arr(a, :with_index, _, off, nil, _), do: Enum.with_index(a, List.first(off) || 0) |> Enum.map(fn {x, i} -> [x, i] end)

  defp arr(a, n__m, _n, off, blk, env) when n__m in [:with_index, :map_with_index] and blk != nil,
    do: a |> Enum.with_index(List.first(off) || 0) |> Enum.map(fn {x, i} -> I.call_block(blk, [x, i], env) end)

  defp arr(a, n__m, _n, [], nil, _) when n__m in [:map, :collect, :each_entry], do: a
  # select/reject/filter_map/... without a block: an enumerator that remembers
  # the pending operation, so `.with_index { }` / `.each_with_index { }` apply it
  defp arr(a, n__m, n, [], nil, _) when n__m in [:select, :filter, :find_all, :reject, :filter_map, :flat_map, :collect_concat, :find, :detect, :find_index, :index,
                                                    :partition, :group_by, :min_by, :max_by, :minmax_by, :sort_by, :take_while, :drop_while],
    do: {:enum, a, n}
  defp arr(a, n__m, _n, [], blk, env) when n__m in [:map, :collect], do: lmap(a, &yield1(blk, &1, env))
  defp arr(a, :flat_map, _, [], blk, env), do: lflat_map(a, &flat_part(yield1(blk, &1, env), env))
  defp arr(a, n__m, _n, [], blk, env) when n__m in [:select, :filter, :find_all], do: lfilter(a, &t?(yield1(blk, &1, env)))
  defp arr(a, :reject, _, [], blk, env), do: lfilter(a, &(not t?(yield1(blk, &1, env))))

  defp arr(a, :filter_map, _, [], blk, env),
    do: lflat_map(a, fn x -> (v = yield1(blk, x, env)) |> t?() |> if(do: [v], else: []) end)

  # one element at a time, so `$~` in the block is that element's match
  defp arr(a, n__m, n, [pat], blk, env) when n__m in [:grep, :grep_v] do
    want = n == "grep"

    Enum.flat_map(a, fn x ->
      if t?(I.call(pat, "===", [x], nil, nil, env)) == want,
        do: [if(blk, do: yield1(blk, x, env), else: x)],
        else: []
    end)
  end

  defp arr(a, n__m, _n, [], blk, env) when n__m in [:find, :detect], do: Enum.find(a, &t?(yield1(blk, &1, env)))
  # (the argument: what to call when nothing is found)
  defp arr(a, n__m, _n, [none], blk, env) when n__m in [:find, :detect, :rfind] and blk != nil do
    found = Enum.find_index(a = if(n__m == :rfind, do: Enum.reverse(a), else: a), &t?(yield1(blk, &1, env)))

    cond do
      found != nil -> Enum.at(a, found)
      none == nil -> nil
      true -> I.call(none, "call", [], nil, nil, env)
    end
  end

  defp arr(a, n__m, n, [x, {:hash, [{{:sym, "offset"}, o}]}], blk, env) when n__m in [:index, :find_index], do: index_from(a, RuBEAM.CoreArgs.int(o, env), &arr(&1, n__m, n, [x], blk, env))
  defp arr(a, n__m, n, [{:hash, [{{:sym, "offset"}, o}]}], blk, env) when n__m in [:index, :find_index] and blk != nil, do: index_from(a, RuBEAM.CoreArgs.int(o, env), &arr(&1, n__m, n, [], blk, env))
  defp arr(a, n__m, _n, [x], nil, env) when n__m in [:index, :find_index], do: Enum.find_index(a, &same?(&1, x, env))
  defp arr(a, n__m, _n, [], blk, env) when n__m in [:index, :find_index], do: Enum.find_index(a, &t?(yield1(blk, &1, env)))

  defp arr(a, n__m, _n, args, blk, env) when n__m in [:reduce, :inject] do
    case {args, blk} do
      {[], b} when b != nil -> reduce_list(a, b, env)
      {[init], b} when b != nil -> Enum.reduce(a, init, &I.call_block(b, [&2, &1], env))
      {[{:sym, op}], nil} -> reduce_list(a, {:symproc, op}, env)
      {[init, {:sym, op}], nil} -> Enum.reduce(a, init, &I.call(&2, op, [&1], nil, nil, env))
    end
  end

  defp arr(a, :sum, _, args, blk, env) do
    init = List.first(args) || 0

    Enum.reduce(a, init, fn x, acc ->
      x = if blk, do: yield1(blk, x, env), else: x
      if is_number(x) and is_number(acc), do: acc + x, else: I.call(acc, "+", [x], nil, nil, env)
    end)
  end

  defp arr(a, n__m, _n, [], nil, _) when n__m in [:length, :size, :count], do: length(a)
  defp arr(a, :count, _, [x], nil, env), do: Enum.count(a, &same?(&1, x, env))
  defp arr(a, :count, _, [], blk, env), do: Enum.count(a, &t?(yield1(blk, &1, env)))
  defp arr(a, :empty?, _, [], _, _), do: a == []
  defp arr(a, :any?, _, [], nil, _), do: Enum.any?(a, &t?/1)
  defp arr(a, :any?, _, [], blk, env), do: Enum.any?(a, &t?(yield1(blk, &1, env)))
  defp arr(a, :any?, _, [p], nil, env), do: Enum.any?(a, &t?(I.call(p, "===", [&1], nil, nil, env)))
  defp arr(a, :all?, _, [], nil, _), do: Enum.all?(a, &t?/1)
  defp arr(a, :all?, _, [], blk, env), do: Enum.all?(a, &t?(yield1(blk, &1, env)))
  defp arr(a, :all?, _, [p], nil, env), do: Enum.all?(a, &t?(I.call(p, "===", [&1], nil, nil, env)))
  defp arr(a, :none?, _, args, blk, env), do: not arr(a, :any?, "any?", args, blk, env)
  defp arr(a, :one?, _, [], blk, env), do: Enum.count(a, &t?(if blk, do: yield1(blk, &1, env), else: &1)) == 1
  defp arr(a, n__m, _n, [x], _, env) when n__m in [:include?, :member?], do: Enum.any?(a, &same?(&1, x, env))
  defp arr(a, :intersect?, _, [b], _, env), do: arr(a, :"&", "&", [b], nil, env) != []
  defp arr(a, :each_index, _, [], nil, _), do: Enum.to_list(0..(length(a) - 1)//1)
  defp arr(a, :each_index, _, [], blk, env), do: (Enum.each(0..(length(a) - 1)//1, &yield1(blk, &1, env)); a)
  defp arr(a, :chain, _, os, _, _), do: a ++ Enum.flat_map(os, &Values.to_list/1)

  defp arr(a, :transpose, _, [], _, _) do
    a = plain_rows(a)
    if Enum.uniq_by(a, &length/1) |> length() > 1, do: err("IndexError", "element size differs")
    Enum.zip_with(a, & &1)
  end

  defp arr(a, :first, _, [], _, _), do: List.first(a)
  defp arr(a, :first, _, [n], _, _), do: Enum.take(a, n)
  defp arr(a, :last, _, [], _, _), do: List.last(a)
  defp arr(a, :last, _, [n], _, _), do: Enum.take(a, -n)
  defp arr(a, :take, _, [n], _, _), do: Enum.take(a, n)
  defp arr(a, :drop, _, [n], _, _), do: Enum.drop(a, n)
  defp arr(a, :take_while, _, [], blk, env), do: Enum.take_while(a, &t?(yield1(blk, &1, env)))
  defp arr(a, :drop_while, _, [], blk, env), do: Enum.drop_while(a, &t?(yield1(blk, &1, env)))
  # (compared by the block; `nil` for how many is the same as nothing)
  defp arr(a, n__m, n, [nil], blk, env) when n__m in [:min, :max], do: arr(a, n__m, n, [], blk, env)

  defp arr(a, n__m, _n, args, blk, env) when n__m in [:min, :max] and blk != nil and length(args) < 2 do
    order = if n__m == :min, do: fn x, y -> block_order(blk, x, y, env) <= 0 end, else: fn x, y -> block_order(blk, x, y, env) >= 0 end

    case args do
      [] -> Enum.min(a, order, fn -> nil end)
      [k] -> a |> Enum.sort(order) |> Enum.take(RuBEAM.CoreArgs.int(k, env))
    end
  end

  defp arr(a, :min, _, [], nil, env), do: Enum.min(a, sorter(env), fn -> nil end)
  defp arr(a, :max, _, [], nil, env), do: Enum.max(a, fn x, y -> I.compare(x, y, env) >= 0 end, fn -> nil end)
  defp arr(a, :min, _, [n], nil, env), do: a |> Enum.sort(sorter(env)) |> Enum.take(n)
  defp arr(a, :max, _, [n], nil, env), do: a |> Enum.sort(sorter(env)) |> Enum.reverse() |> Enum.take(n)
  defp arr(a, :minmax, _, [], nil, env), do: [arr(a, :min, "min", [], nil, env), arr(a, :max, "max", [], nil, env)]
  defp arr(a, :min_by, _, [], blk, env), do: Enum.min_by(a, &yield1(blk, &1, env), sorter(env), fn -> nil end)

  defp arr(a, :max_by, _, [], blk, env),
    do: Enum.max_by(a, &yield1(blk, &1, env), fn x, y -> I.compare(x, y, env) >= 0 end, fn -> nil end)

  defp arr(a, :sort, _, [], nil, env), do: Enum.sort(a, sorter(env))
  defp arr(a, :sort, _, [], blk, env), do: Enum.sort(a, &(block_order(blk, &1, &2, env) <= 0))
  defp arr(a, :sort_by, _, [], blk, env), do: Enum.sort_by(a, &yield1(blk, &1, env), sorter(env))

  defp arr(a, :group_by, _, [], blk, env) do
    # Build in a native map (O(n log n)); emit pairs in first-seen key order.
    {m, order, _} =
      Enum.reduce(a, {%{}, [], %{}}, fn x, {m, order, own} ->
        {key, own} = Equal.first(yield1(blk, x, env), own)

        case m do
          %{^key => xs} -> {%{m | key => [x | xs]}, order, own}
          _ -> {Map.put(m, key, [x]), [key | order], own}
        end
      end)

    Values.gathered(m, order, &:lists.reverse/1)
  end

  defp arr(a, :partition, _, [], blk, env),
    do: a |> Enum.split_with(&t?(yield1(blk, &1, env))) |> Tuple.to_list()

  # (counted in the process dictionary, under a key of this call's own, where
  # no element can have an eql? of its own: a small map with string keys copies
  # its values at every write. 600,000 strings into 21 keys, 105 -> ~50 ms; CRuby
  # 29. Nothing it calls can raise, so no key is left behind)
  defp arr(a, :tally, _, [], _, _) do
    r = make_ref()

    case pd_tally(a, r, []) do
      :own ->
        tally_eql(a)

      order ->
        pairs = for k <- :lists.reverse(order), do: {k, :erlang.erase({r, k})}
        if Values.large?(pairs), do: {:mhash, :maps.from_list(pairs), order}, else: {:hash, pairs}
    end
  end

  # runs split where the block (on neighbours) says so
  defp arr(a, n__m, n, [], blk, env) when n__m in [:chunk_while, :slice_when] and blk != nil do
    split? = fn x, y ->
      r = Values.truthy(yield2(blk, x, y, env))
      if n == "chunk_while", do: not r, else: r
    end

    case a do
      [] ->
        []

      [h | t] ->
        {runs, cur, _} =
          Enum.reduce(t, {[], [h], h}, fn y, {runs, cur, prev} ->
            if split?.(prev, y), do: {[Enum.reverse(cur) | runs], [y], y}, else: {runs, [y | cur], y}
          end)

        Enum.reverse([Enum.reverse(cur) | runs])
    end
  end

  defp arr(a, :each_slice, _, [n], nil, _), do: Enum.chunk_every(a, n)
  defp arr(a, :each_slice, _, [n], blk, env), do: (Enum.each(Enum.chunk_every(a, n), &yield1(blk, &1, env)); a)
  defp arr(a, :each_cons, _, [n], nil, _), do: Enum.chunk_every(a, n, 1, :discard)
  defp arr(a, :uniq, _, [], nil, _), do: uniq_list(a)
  defp arr(a, :uniq, _, [], blk, env) do
    {out, _} =
      Enum.flat_map_reduce(a, {%{}, %{}}, fn x, {seen, own} ->
        {k, own} = Equal.first(yield1(blk, x, env), own)
        if is_map_key(seen, k), do: {[], {seen, own}}, else: {[x], {Map.put(seen, k, true), own}}
      end)

    out
  end

  defp arr(a, :product, _, others, blk, env) do
    lists = [a | Enum.map(others, &Values.to_list/1)]
    if blk == nil and Enum.reduce(lists, 1, &(length(&1) * &2)) >= 0x8000000000000000, do: err("RangeError", "too big to product")

    combos =
      Enum.reduce(Enum.reverse(lists), [[]], fn xs, acc ->
        for x <- xs, rest <- acc, do: [x | rest]
      end)

    if blk, do: (Enum.each(combos, &I.call_block(blk, [&1], env)); a), else: combos
  end

  defp arr(a, :zip, _, others, nil, _) do
    zipped(a, Enum.map(others, &Values.to_list/1))
  end

  # (with a block: each tuple to the block, and nil)
  defp arr(a, :zip, n, others, blk, env) do
    Enum.each(arr(a, :zip, n, others, nil, env), &yield1(blk, &1, env))
    nil
  end

  defp arr(a, :reverse, _, [], _, _), do: Enum.reverse(a)
  defp arr(a, :to_ary, _, [], _, _), do: a
  defp arr(a, :compact, _, [], _, _), do: Enum.reject(a, &is_nil/1)
  # Ruby's flatten also expands objects that define to_ary
  defp arr(a, :flatten, _, [], _, env), do: arr(a, :flatten, "flatten", [-1], nil, env)
  defp arr(a, :flatten, _, [0], _, _), do: a

  defp arr(a, :flatten, _, [d], _, env) when is_integer(d) do
    {out, more?} =
      Enum.flat_map_reduce(a, false, fn x, more? ->
        case ary(x, env) do
          nil -> {[x], more?}
          l -> {l, true}
        end
      end)

    if more?, do: arr(out, :flatten, "flatten", [d - 1], nil, env), else: out
  end

  defp arr(a, :rotate, _, args, _, _) do
    case a do
      [] -> []
      _ -> (n = Integer.mod(List.first(args) || 1, length(a)); Enum.drop(a, n) ++ Enum.take(a, n))
    end
  end

  defp arr(a, :"+", _, [b], _, _) when is_list(b), do: a ++ b
  # (by eql?, as Ruby: `[1] - [1.0]` is [1]. The VM's member scan, no closure
  # per pair: `instance_variables - _protected_ivars` for every view; a set
  # cost more, the left side being a few names)
  defp arr(a, :"-", _, [[]], _, _), do: a
  defp arr(a, :"-", _, [b], _, _) when is_list(b) do
    if length(b) > 32 do
      set = Map.from_keys(b, true)
      for(x <- a, not (is_map_key(set, x) or ((is_struct(x, Obj) or (is_list(x) and Equal.own?(x))) and Equal.member?(x, b))), do: x)
    else
      for(x <- a, not Equal.member?(x, b), do: x)
    end
  end

  defp arr(a, :"*", _, [n], _, _) when is_integer(n), do: a |> List.duplicate(n) |> Enum.concat()
  defp arr(a, :"*", _, [s], _, env) when is_binary(s), do: arr(a, :join, "join", [s], nil, env)
  # Enumerable#to_set: the Set shim (shims/set.rb) must be loaded
  defp arr(a, :to_set, _, [], _, env), do: RuBEAM.Interpreter.call({:class, "Set"}, "new", [a], nil, nil, env)

  # pack: codepoints (U) and bytes (C/c); the inverse of String#unpack
  defp arr(a, :pack, _, [fmt], _, _) when fmt in ["U*", "U"], do: for(c <- a, into: "", do: <<c::utf8>>)
  defp arr(a, :pack, _, [fmt], _, env) when is_binary(fmt) and fmt not in ["C*", "c*", "C", "c"] do
    a |> RuBEAM.CoreArgs.plain() |> RuBEAM.Pack.pack(fmt, fn x -> if(is_struct(x, Obj) and Values.is_a?(x, "Numeric", env.program), do: I.call(x, "to_f", [], nil, nil, env), else: x) end)
  end
  defp arr(a, :pack, _, [fmt], _, _) when fmt in ["C*", "c*", "C", "c"], do: for(c <- a, into: "", do: <<c::8>>)
  defp arr(a, :"&", _, [b], _, _), do: (inb = uniq_set(b); a |> Enum.filter(&uniq_in?(inb, &1)) |> uniq_list())
  defp arr(a, :"|", _, [b], _, _), do: uniq_list(a ++ b)
  defp arr(a, n__m, _n, [i], _, _) when n__m in [:"[]", :at, :slice] and is_integer(i) and i >= 0, do: list_at(a, i)
  defp arr(a, n__m, _n, [i], _, _) when n__m in [:"[]", :at, :slice] and is_integer(i), do: RuBEAM.Runtime.list_at(a, i)
  # (nil from a start past the end or before the first element, as in Ruby;
  # Enum.slice gave [])
  defp arr(a, n__m, _n, [i, l], _, _) when n__m in [:"[]", :slice] and is_integer(i), do: slice_span(a, length(a), span(length(a), i, l))

  defp arr(a, n__m, _n, [{:range, _, _, _} = r], _, _) when n__m in [:"[]", :slice],
    do: slice_span(a, length(a), span(length(a), r))

  defp arr(a, :dig, _, [i | rest], _, env) do
    v = Enum.at(a, i)
    if rest == [] or v == nil, do: v, else: I.call(v, "dig", rest, nil, nil, env)
  end

  defp arr(a, :fetch, _, [i | default], blk, env) do
    case {Enum.fetch(a, i), default, blk} do
      {{:ok, v}, _, _} -> v
      {:error, [d], _} -> d
      {:error, [], b} when b != nil -> yield1(b, i, env)
      _ -> err("IndexError", "index #{i} outside of array bounds")
    end
  end

  defp arr(a, :values_at, _, is, _, _), do: Enum.map(is, &Enum.at(a, &1))
  defp arr(a, :join, _, [], _, env), do: arr(a, :join, "join", [""], nil, env)
  defp arr(a, :join, _, [sep], _, env), do: a |> plain_rows() |> List.flatten() |> Enum.map_join(sep, &str(&1, env))
  defp arr(a, n__m, _n, [], _, _) when n__m in [:to_a, :entries], do: a
  defp arr(a, :to_h, _, [], nil, _), do: a |> plain_rows() |> Values.from_lists()
  defp arr(a, :to_h, _, [], blk, env), do: a |> Enum.map(&yield1(blk, &1, env)) |> plain_rows() |> Values.from_lists()
  defp arr(a, :sample, _, [n], _, _) when is_integer(n),
    do: if(n < 0, do: err("ArgumentError", "negative sample number"), else: Enum.take_random(a, n))

  defp arr(a, :sample, _, [{:hash, [{{:sym, "random"}, r}]}], _, env),
    do: if(a == [], do: nil, else: Enum.at(a, random_index(r, length(a), env)))

  defp arr(a, :sample, _, [n, {:hash, [{{:sym, "random"}, _}]} = kw], _, env) do
    n = RuBEAM.CoreArgs.int(n, env)
    if n < 0, do: err("ArgumentError", "negative sample number")
    {:hash, [{_, r}]} = kw
    len = length(a)
    t = List.to_tuple(a)

    # (which elements a generator's numbers choose is Ruby's way: up to 10, each number
    # counts the elements not taken yet; more are swapped to the front)
    if min(n, len) <= 10 do
      1..min(n, len)//1
      |> Enum.map(&random_index(r, len - &1 + 1, env))
      |> Enum.map_reduce([], fn k, taken ->
        k = Enum.reduce_while(taken, k, &if(&2 < &1, do: {:halt, &2}, else: {:cont, &2 + 1}))
        {elem(t, k), Enum.sort([k | taken])}
      end)
      |> elem(0)
    else
      top = min(n, len)

      0..(top - 1)
      |> Enum.reduce(t, fn i, t ->
        j = random_index(r, len - i, env) + i
        x = elem(t, j)
        t |> put_elem(j, elem(t, i)) |> put_elem(i, x)
      end)
      |> Tuple.to_list()
      |> Enum.take(top)
    end
  end

  defp arr(a, :shuffle, _, [{:hash, [{{:sym, "random"}, r}]}], _, env) do
    # (from the end, each swapped with one before it, as Ruby does: a seed gives Ruby's order)
    {left, out} =
      Enum.reduce(length(a)..2//-1, {Map.new(Enum.with_index(a), fn {x, i} -> {i, x} end), []}, fn n, {left, out} ->
        j = random_index(r, n, env)
        {Map.put(left, j, Map.fetch!(left, n - 1)), [Map.fetch!(left, j) | out]}
      end)

    if a == [], do: [], else: [Map.fetch!(left, 0) | out]
  end

  defp arr([], :sample, _, [], _, _), do: nil
  defp arr(a, :sample, _, [], _, _), do: Enum.random(a)
  defp arr(a, :shuffle, _, [], _, _), do: Enum.shuffle(a)
  defp arr(a, :"<=>", _, [b], _, env) when is_list(b), do: I.compare(a, b, env)
  defp arr(a, :"<=>", _, [%Obj{ivars: %{__value__: b}}], _, env) when is_list(b), do: I.compare(a, b, env)
  defp arr(a, :inspect, _, [], _, env), do: "[" <> Enum.map_join(a, ", ", &insp(&1, env)) <> "]"
  defp arr(a, :to_s, _, [], _, env), do: arr(a, :inspect, "inspect", [], nil, env)

  defp arr(a, :pmap, _, [], blk, env) do
    a
    |> Task.async_stream(fn x -> safely(fn -> yield1(blk, x, env) end) end,
      timeout: :infinity,
      max_concurrency: System.schedulers_online() * 4
    )
    |> Enum.map(&unwrap/1)
  end

  defp arr(_, :each_with_object, _, _, _, _),
    do: err("ImmutableError", "each_with_object needs a mutable memo; use reduce / to_h / group_by / tally instead")

  # find-minimum (block gives true/false) or find-any (block gives a number)
  defp arr(a, n__m, n, [], blk, env) when n__m in [:bsearch, :bsearch_index] and blk != nil do
    t = List.to_tuple(a)

    i =
      bsearch(t, 0, tuple_size(t), nil, fn x ->
        case yield1(blk, x, env) do
          true -> :left
          r when r in [false, nil] -> :right
          0 -> :found
          r when is_number(r) and r < 0 -> :left_any
          r when is_number(r) -> :right
          r -> err("TypeError", "wrong argument type #{Values.class_of(r)} (must be numeric, true, false or nil)")
        end
      end)

    cond do
      i == nil -> nil
      n == "bsearch" -> elem(t, i)
      true -> i
    end
  end

  # runs of equal block values: [[value, [items]], …]; nil and :_separator drop
  # the item, :_alone keeps it in a run of its own
  defp arr(a, :chunk, _, [], blk, env) when blk != nil do
    a
    |> Enum.map(&{yield1(blk, &1, env), &1})
    |> Enum.chunk_while(nil, fn {k, x}, acc ->
      case acc do
        {^k, xs} when k != {:sym, "_alone"} -> {:cont, {k, [x | xs]}}
        nil -> {:cont, {k, [x]}}
        {pk, xs} -> {:cont, [pk, Enum.reverse(xs)], {k, [x]}}
      end
    end, fn
      nil -> {:cont, nil}
      {k, xs} -> {:cont, [k, Enum.reverse(xs)], nil}
    end)
    |> Enum.reject(fn [k, _] -> k in [nil, false, {:sym, "_separator"}] end)
    |> then(&{:enum, &1, "each"})
  end

  defp arr(a, :collect_concat, _, [], blk, env), do: arr(a, :flat_map, "flat_map", [], blk, env)

  defp arr(a, :cycle, n, [nil], blk, env), do: arr(a, :cycle, n, [], blk, env)
  defp arr([], :cycle, _, [], blk, _), do: if(blk, do: nil, else: {:enum, [], "each"})
  defp arr(a, :cycle, n, [x], blk, env) when not is_integer(x), do: arr(a, :cycle, n, [RuBEAM.CoreArgs.int(x, env)], blk, env)
  defp arr(a, :cycle, _, [n], nil, _), do: {:enum, Enum.concat(for _ <- 1..n//1, do: a), "each"}

  defp arr(_, :cycle, _, [], nil, _),
    do: err("NotImplementedError", "cycle without a block or a count never ends: enumerators are arrays in RuBEAM; give it one of them")

  defp arr(a, :cycle, _, [n], blk, env) when is_integer(n) and blk != nil,
    do: (for(_ <- 1..n//1, x <- a, do: yield1(blk, x, env)); nil)

  defp arr(a, :cycle, _, [], blk, env) when blk != nil and a != [],
    do: Stream.cycle(a) |> Enum.each(&yield1(blk, &1, env))

  defp arr(a, :difference, _, others, _, _), do: Enum.reduce(others, a, fn o, acc -> Enum.reject(acc, &Equal.member?(&1, o)) end)
  defp arr(a, :intersection, _, others, _, _), do: Enum.reduce(others, uniq_list(a), fn o, acc -> Enum.filter(acc, &Equal.member?(&1, o)) end)
  defp arr(a, :union, _, others, _, _), do: uniq_list(a ++ Enum.concat(others))
  defp arr(a, :deconstruct, _, [], _, _), do: a

  defp arr(a, :fetch_values, _, idx, blk, env) do
    len = length(a)

    Enum.map(idx, fn i ->
      j = if i < 0, do: i + len, else: i

      cond do
        j >= 0 and j < len -> Enum.at(a, j)
        blk != nil -> yield1(blk, i, env)
        true -> err("IndexError", "index #{i} outside of array bounds: #{-len}...#{len}")
      end
    end)
  end

  defp arr(a, :minmax_by, _, [], blk, env) when blk != nil,
    do: [arr(a, :min_by, "min_by", [], blk, env), arr(a, :max_by, "max_by", [], blk, env)]

  defp arr(a, n__m, n, [k], blk, env) when n__m in [:combination, :repeated_combination, :repeated_permutation] do
    k = RuBEAM.CoreArgs.int(k, env)
    len = length(a)

    walk =
      case n__m do
        _ when k < 0 -> fn acc, _ -> acc end
        :combination -> &combinations(a, len, k, [], &1, &2)
        :repeated_combination -> &repeated_combinations(a, k, [], &1, &2)
        :repeated_permutation -> &repeated_permutations(a, k, [], &1, &2)
      end

    if blk do
      # (one at a time: there may be more than memory holds)
      walk.(nil, fn c, _ -> yield1(blk, c, env); nil end)
      a
    else
      many = 5_000_000

      {_, all} =
        walk.({0, []}, fn c, {i, acc} ->
          if i == many, do: err("NotImplementedError", "#{n} without a block makes them all, over #{many} here: enumerators are arrays in RuBEAM; give it a block")
          {i + 1, [c | acc]}
        end)

      {:enum, Enum.reverse(all), "each"}
    end
  end

  defp arr(a, :permutation, _, args, blk, env) do
    n = List.first(args, length(a))
    perms = if n < 0 or n > length(a), do: [], else: permutations(a, n)
    if blk, do: (Enum.each(perms, &yield1(blk, &1, env)); a), else: {:enum, perms, "each"}
  end

  defp arr(a, :assoc, _, [x], _, env), do: Enum.find(a, &(match?([_ | _], plain_row(&1)) and same?(hd(plain_row(&1)), x, env)))
  defp arr(a, :rassoc, _, [x], _, env), do: Enum.find(a, &(match?([_, _ | _], &1) and same?(hd(tl(&1)), x, env)))
  defp arr(a, :rindex, n, [x, {:hash, [{{:sym, "offset"}, o}]}], blk, env), do: rindex_from(a, RuBEAM.CoreArgs.int(o, env), &arr(&1, :rindex, n, [x], blk, env))
  defp arr(a, :rindex, n, [{:hash, [{{:sym, "offset"}, o}]}], blk, env) when blk != nil, do: rindex_from(a, RuBEAM.CoreArgs.int(o, env), &arr(&1, :rindex, n, [], blk, env))
  defp arr(a, :rindex, _, [x], nil, env), do: last_index(a, &same?(&1, x, env))
  defp arr(a, :rindex, _, [], blk, env) when blk != nil, do: last_index(a, &t?(yield1(blk, &1, env)))
  defp arr(a, :reverse_each, _, [], nil, _), do: {:enum, Enum.reverse(a), "reverse_each"}
  defp arr(a, :reverse_each, _, [], blk, env), do: (a |> Enum.reverse() |> Enum.each(&yield1(blk, &1, env)); a)
  defp arr(a, :rfind, _, [], blk, env) when blk != nil, do: a |> Enum.reverse() |> Enum.find(&t?(yield1(blk, &1, env)))

  defp arr(a, n__m, n, args, blk, env), do: generic(a, n__m, n, args, blk, env)

  defp pd_tally([x | t], r, order) do
    if is_struct(x, RuBEAM.Obj) or is_list(x) do
      # (one that may have an eql? of its own: counted as before, from the start)
      for k <- order, do: :erlang.erase({r, k})
      :own
    else
      k = {r, x}

      case :erlang.get(k) do
        :undefined -> :erlang.put(k, 1); pd_tally(t, r, [x | order])
        c -> :erlang.put(k, c + 1); pd_tally(t, r, order)
      end
    end
  end

  defp pd_tally([], _, order), do: order

  defp tally_eql(a) do
    {m, order, _} =
      Enum.reduce(a, {%{}, [], %{}}, fn x, {m, order, own} ->
        {x, own} = Equal.first(x, own)

        case m do
          %{^x => c} -> {%{m | x => c + 1}, order, own}
          _ -> {Map.put(m, x, 1), [x | order], own}
        end
      end)

    Values.gathered(m, order)
  end

  defp bsearch(_t, lo, hi, best, _f) when lo >= hi, do: best

  defp bsearch(t, lo, hi, best, f) do
    mid = div(lo + hi, 2)

    case f.(elem(t, mid)) do
      :found -> mid
      :left -> bsearch(t, lo, mid, mid, f)
      :left_any -> bsearch(t, lo, mid, best, f)
      :right -> bsearch(t, mid + 1, hi, best, f)
    end
  end

  # each calls f with what it makes and f's last answer
  defp combinations(_, _, 0, made, acc, f), do: f.(Enum.reverse(made), acc)
  defp combinations(_, len, k, _, acc, _) when len < k, do: acc

  defp combinations([x | rest], len, k, made, acc, f),
    do: combinations(rest, len - 1, k, made, combinations(rest, len - 1, k - 1, [x | made], acc, f), f)

  defp repeated_combinations(_, 0, made, acc, f), do: f.(Enum.reverse(made), acc)
  defp repeated_combinations([], _, _, acc, _), do: acc

  defp repeated_combinations([x | rest] = a, k, made, acc, f),
    do: repeated_combinations(rest, k, made, repeated_combinations(a, k - 1, [x | made], acc, f), f)

  defp repeated_permutations(_, 0, made, acc, f), do: f.(Enum.reverse(made), acc)
  defp repeated_permutations(a, k, made, acc, f), do: Enum.reduce(a, acc, &repeated_permutations(a, k - 1, [&1 | made], &2, f))

  # is every pair of p in q?
  defp within?(p, q), do: (get = Values.finder(q); Enum.all?(p, fn {k, v} -> get.(k) == {:ok, v} end))
  defp same?(a, b, env), do: Equal.same?(a, b, env)

  # `a <=> b` as -1, 0 or 1; nil when they don't compare (`(1..) === "x"` is false)
  defp ordered(a, b, _) when is_number(a) and is_number(b), do: if(a < b, do: -1, else: if(a == b, do: 0, else: 1))
  defp ordered(a, b, _) when is_binary(a) and is_binary(b), do: if(a < b, do: -1, else: if(a == b, do: 0, else: 1))

  defp ordered(a, b, env) do
    case I.call(a, "<=>", [b], nil, nil, env) do
      c when is_number(c) and c < 0 -> -1
      c when is_number(c) and c > 0 -> 1
      c when is_number(c) -> 0
      _ -> nil
    end
  end

  # what a comparing block says of two elements
  defp block_order(blk, x, y, env) do
    case yield2(blk, x, y, env) do
      c when is_number(c) -> c
      nil -> err("ArgumentError", "comparison of #{Values.class_of(x)} with #{compared(y, env)} failed: comparator returned nil")
      c -> I.compare(c, 0, env)
    end
  end

  # `sample(random: r)`: an index below n, by r's rand
  defp random_index(r, n, env) do
    i = RuBEAM.CoreArgs.int(I.call(r, "rand", [n], nil, nil, env), env)
    if i < 0 or i >= n, do: err("RangeError", "random number too #{if i < 0, do: "small", else: "big"} #{i}")
    i
  end

  defp pow_mod(_, 0, _, acc), do: acc

  defp pow_mod(a, b, m, acc),
    do: pow_mod(Integer.mod(a * a, m), Bitwise.bsr(b, 1), m, if(Bitwise.band(b, 1) == 1, do: Integer.mod(acc * a, m), else: acc))

  defp permutations(_, 0), do: [[]]

  defp permutations(a, n) do
    a
    |> Enum.with_index()
    |> Enum.flat_map(fn {x, i} -> for rest <- permutations(List.delete_at(a, i), n - 1), do: [x | rest] end)
  end

  # `index(x, offset: n)`: from there on (rindex: from there back)
  defp index_from(a, off, find) do
    off = if off < 0, do: off + length(a), else: off
    if off >= 0, do: (with i when i != nil <- find.(Enum.drop(a, off)), do: i + off)
  end

  defp rindex_from(a, off, find) do
    off = if off < 0, do: off + length(a), else: off
    if off >= 0, do: find.(Enum.take(a, off + 1))
  end

  defp popcount(<<>>, n), do: n
  defp popcount(<<b, rest::binary>>, n), do: popcount(rest, n + bits(b, 0))
  defp bits(0, n), do: n
  defp bits(b, n), do: bits(Bitwise.band(b, b - 1), n + 1)

  defp last_index(a, pred) do
    case a |> Enum.reverse() |> Enum.find_index(pred) do
      nil -> nil
      i -> length(a) - 1 - i
    end
  end

  defp reduce_list([], _blk, _env), do: nil
  defp reduce_list([h | t], blk, env), do: Enum.reduce(t, h, &I.call_block(blk, [&2, &1], env))

  @doc """
  Enum.uniq, for Ruby values: keyed by each element's phash2. A small map's
  insert compares the new key with every key in it, and Ruby values are mostly
  tuples holding binaries ({:sym, "html"}), slow to compare: Enum.uniq of 35
  symbols took 19 us, this 3.5 (Rails' LookupContext#formats= does it per render).
  """
  def uniq_list(xs), do: uniq_list(xs, %{}, [])
  defp uniq_list([], _, acc), do: :lists.reverse(acc)

  defp uniq_list([x | t], seen, acc) do
    h = Equal.code(x)

    case seen do
      %{^h => l} -> if Equal.member?(x, l), do: uniq_list(t, seen, acc), else: uniq_list(t, %{seen | h => [x | l]}, [x | acc])
      _ -> uniq_list(t, Map.put(seen, h, [x]), [x | acc])
    end
  end

  defp uniq_set(xs), do: Enum.reduce(xs, %{}, fn x, seen -> Map.update(seen, Equal.code(x), [x], &[x | &1]) end)
  defp uniq_in?(seen, x), do: (h = Equal.code(x); case seen do %{^h => l} -> Equal.member?(x, l); _ -> false end)


  # --- Hash --------------------------------------------------------------
  @hash_enum ~w(grep grep_v chain to_set map collect flat_map filter_map find detect sort_by min_by max_by sum reduce inject group_by
                partition each_with_index to_a sort first any? all? none? count find_all zip each_slice uniq take drop
                find_index max min minmax one? tally take_while drop_while entries reverse_each each_entry minmax_by
                each_cons chunk_while slice_when cycle chunk collect_concat)

  defp hsh(r, n, args, blk, env), do: hsh(r, ma(n), n, args, blk, env)

  defp hsh(h, :fetch_values, _, keys, blk, env) do
    Enum.map(keys, fn k ->
      case hsh(h, :key?, "key?", [k], nil, env) do
        true -> hsh(h, :"[]", "[]", [k], nil, env)
        _ when blk != nil -> yield1(blk, k, env)
        _ -> RubyError.key_error!("key not found: #{I.inspect_value(k, env)}", k, h)
      end
    end)
  end

  # values have no identity: such keys are the same when their contents are
  defp hsh(h, :compare_by_identity, _, [], _, _), do: Values.identity(h)
  defp hsh(_h, :compare_by_identity?, _, [], _, _), do: false
  defp hsh(h, :flatten, _, [], _, _), do: h |> Values.to_list() |> Enum.concat()
  defp hsh(h, :to_proc, _, [], _, env), do: fn [k | _] -> hsh(h, :"[]", "[]", [k], nil, env) end

  defp hsh({:hash, p}, :"[]", _, [k], _, _), do: (case Values.h_get(p, k) do {:ok, v} -> v; :error -> nil end)

  defp hsh({:hash, p} = h, :fetch, _, [k | default], blk, env) do
    case {Values.h_get(p, k), default, blk} do
      {{:ok, v}, _, _} -> v
      {:error, [d], _} -> d
      {:error, [], b} when b != nil -> yield1(b, k, env)
      _ -> RubyError.key_error!("key not found: #{insp(k, env)}", k, h)
    end
  end

  defp hsh({:hash, _} = h, :dig, _, [k | rest], _, env) do
    v = hsh(h, :"[]", "[]", [k], nil, env)
    if rest == [] or v == nil, do: v, else: I.call(v, "dig", rest, nil, nil, env)
  end

  defp hsh({:hash, p}, n__m, _n, [%Obj{ivars: %{__value__: s}} = k], _, _) when n__m in [:key?, :has_key?, :include?, :member?] and is_binary(s),
    do: Values.h_key?(p, k) or Values.h_key?(p, s)

  defp hsh({:hash, p}, n__m, _n, [k], _, _) when n__m in [:key?, :has_key?, :include?, :member?], do: Values.h_key?(p, k)
  defp hsh({:hash, p}, n__m, _n, [v], _, env) when n__m in [:value?, :has_value?], do: Enum.any?(p, fn {_, x} -> same?(x, v, env) end)
  defp hsh({:hash, p}, :"<=", _, [{:hash, q}], _, _), do: within?(p, q)
  defp hsh({:hash, p}, :">=", _, [{:hash, q}], _, _), do: within?(q, p)
  defp hsh({:hash, p}, :"<", _, [{:hash, q}], _, _), do: length(p) < length(q) and within?(p, q)
  defp hsh({:hash, p}, :">", _, [{:hash, q}], _, _), do: length(q) < length(p) and within?(q, p)
  defp hsh(h, n__m, n, [{:dhash, q, _}], blk, env) when n__m in [:"<=", :">=", :"<", :">"], do: hsh(h, n__m, n, [{:hash, Values.held(q)}], blk, env)
  # (the key that's found, or else the first that's ==)
  defp hsh({:hash, p}, :assoc, _, [x], _, env),
    do: with({k, v} <- Values.h_find(p, x) || Enum.find(p, fn {k, _} -> same?(x, k, env) end), do: [k, v])
  defp hsh({:hash, p}, :rassoc, _, [x], _, env), do: Enum.find_value(p, fn {k, v} -> if same?(v, x, env), do: [k, v] end)

  # (`transform_keys({a: :b})`: the block, or the key itself, for the others)
  defp hsh({:hash, p}, :transform_keys, _, [{:hash, to}], blk, env) do
    get = Values.finder(to)

    Values.from_pairs(
      Enum.map(p, fn {k, v} ->
        case get.(k) do
          {:ok, new} -> {new, v}
          :error -> {if(blk, do: yield1(blk, k, env), else: k), v}
        end
      end)
    )
  end

  defp hsh({:hash, _} = h, n__m, n, [], nil, _) when n__m in [:select, :filter, :reject, :transform_keys, :transform_values] do
    xs =
      case n__m do
        :transform_keys -> hsh(h, :keys, "keys", [], nil, nil)
        :transform_values -> hsh(h, :values, "values", [], nil, nil)
        _ -> Values.to_list(h)
      end

    {:enum, xs, {:of, h, n}}
  end

  defp hsh({:hash, p}, :key, _, [v], _, env), do: Enum.find_value(p, fn {k, x} -> if same?(x, v, env), do: k end)
  defp hsh({:hash, p}, :keys, _, [], _, _), do: Enum.map(p, &elem(&1, 0))
  defp hsh({:hash, p}, :values, _, [], _, _), do: Enum.map(p, &elem(&1, 1))
  defp hsh(h, :values_at, _, ks, _, env), do: Enum.map(ks, &hsh(h, "[]", [&1], nil, env))
  defp hsh({:hash, p}, n__m, _n, [], nil, _) when n__m in [:size, :length, :count], do: length(p)
  defp hsh({:hash, p}, :empty?, _, [], _, _), do: p == []

  defp hsh({:hash, p} = h, n__m, _n, [], blk, env) when n__m in [:each, :each_pair] and blk != nil,
    do: (Enum.each(p, fn {k, v} -> I.call_block(blk, [[k, v]], env) end); h)

  # without a block: an enumerator over the [key, value] pairs
  defp hsh({:hash, p} = h, n__m, _n, [], nil, _) when n__m in [:each, :each_pair], do: {:enum, Enum.map(p, fn {k, v} -> [k, v] end), {:over, h}}

  defp hsh({:hash, p}, :each_key, _, [], nil, _), do: Enum.map(p, &elem(&1, 0))
  defp hsh({:hash, p}, :each_value, _, [], nil, _), do: Enum.map(p, &elem(&1, 1))
  defp hsh({:hash, p} = h, :each_key, _, [], blk, env), do: (Enum.each(p, &yield1(blk, elem(&1, 0), env)); h)
  defp hsh({:hash, p} = h, :each_value, _, [], blk, env), do: (Enum.each(p, &yield1(blk, elem(&1, 1), env)); h)

  defp hsh({:hash, p}, n__m, _n, [], blk, env) when n__m in [:select, :filter] and blk != nil,
    do: {:hash, Enum.filter(p, fn {k, v} -> t?(I.call_block(blk, [[k, v]], env)) end)}

  defp hsh({:hash, p}, :reject, _, [], blk, env) when blk != nil,
    do: {:hash, Enum.reject(p, fn {k, v} -> t?(I.call_block(blk, [[k, v]], env)) end)}

  defp hsh({:hash, _}, :default, _, [_], _, _), do: nil
  defp hsh({:hash, _}, n__m, _n, [], _, _) when n__m in [:default, :default_proc], do: nil

  defp hsh({:hash, _} = h, :merge, _, others, nil, env), do: merged(h, others, env)

  defp hsh({:hash, _} = h, :merge, _, others, blk, env), do: merged_by(h, others, blk, env)

  defp hsh({:hash, p}, :transform_values, _, [], blk, env),
    do: {:hash, Enum.map(p, fn {k, v} -> {k, yield1(blk, v, env)} end)}

  defp hsh({:hash, p}, :transform_keys, _, [], blk, env),
    do: Values.from_pairs(Enum.map(p, fn {k, v} -> {yield1(blk, k, env), v} end))

  defp hsh(h, :to_h, _, [], nil, _), do: h
  defp hsh(h, :to_hash, _, [], _, _), do: h

  defp hsh({:hash, p}, :to_h, _, [], blk, env),
    do: Values.from_lists(Enum.map(p, fn {k, v} -> I.call_block(blk, [[k, v]], env) end))

  defp hsh({:hash, p}, :invert, _, [], _, _), do: Values.from_pairs(Enum.map(p, fn {k, v} -> {v, k} end))
  defp hsh({:hash, p}, :slice, _, ks, _, _), do: {:hash, for(k <- Enum.uniq(ks), pair <- [Values.h_find(p, k)], pair != nil, do: pair)}
  defp hsh(h, :deconstruct_keys, _, [_], _, _), do: h
  defp hsh({:hash, p}, :except, _, ks, _, _) when length(ks) > 16 do
    set = Map.from_keys(ks, true)
    {:hash, Enum.reject(p, fn {k, _} -> is_map_key(set, k) or ((is_struct(k, Obj) or (is_list(k) and Equal.own?(k))) and Equal.member?(k, ks)) end)}
  end

  defp hsh({:hash, p}, :except, _, ks, _, _), do: {:hash, Enum.reject(p, fn {k, _} -> Equal.member?(k, ks) end)}
  defp hsh({:hash, p}, :compact, _, [], _, _), do: {:hash, Enum.reject(p, fn {_, v} -> v == nil end)}
  # (the other may have a default, or be an instance of a class that extends Hash)
  defp hsh({:hash, _} = h, :"==", _, [o], _, env), do: Equal.same?(h, o, env)
  defp hsh({:hash, _} = h, :eql?, _, [o], _, _), do: Equal.eql?(h, o)
  defp hsh({:hash, p}, :hash, _, [], _, _), do: :erlang.phash2(Enum.sort(p))

  defp hsh({:hash, p}, n__m, _n, [], _, env) when n__m in [:inspect, :to_s] do
    inner =
      Enum.map_join(p, ", ", fn
        {{:sym, k}, v} -> "#{sym_key(k)}: #{insp(v, env)}"
        {k, v} -> "#{insp(k, env)} => #{insp(v, env)}"
      end)

    "{" <> inner <> "}"
  end

  # (these give their receiver)
  defp hsh(h, n__m, n, args, blk, env) when blk != nil and n__m in [:each_with_index, :each_slice, :each_cons, :each_entry, :reverse_each],
    do: (arr(Values.to_list(h), n__m, n, args, blk, env); h)

  defp hsh(h, n__m, n, args, blk, env) when n in @hash_enum, do: arr(Values.to_list(h), n__m, n, args, blk, env)
  defp hsh(h, n__m, n, args, blk, env), do: generic(h, n__m, n, args, blk, env)

  # --- Range -------------------------------------------------------------
  # a range of objects (Dates…): its elements by succ / <=>, for iteration
  defp rng({:range, %Obj{} = a, %Obj{} = b, ex} = r, n__m, n, args, blk, env)
       when n__m not in [:first, :begin, :min, :last, :end, :max, :include?, :member?, :cover?, :"===", :exclude_end?, :inspect, :to_s, :"==", :eql?, :hash, :class, :is_a?, :kind_of?, :frozen?, :respond_to?] do
    if RuBEAM.MethodTables.responds?("Enumerable", n) or n in ["each", "step", "reverse_each", "size", "count", "to_a"],
      do: arr(obj_range(a, b, ex, env), n__m, n, args, blk, env),
      else: generic(r, n__m, n, args, blk, env)
  end

  # what every object answers is about the range, not a list of it
  defp rng(r, n__m, n, args, blk, env) when n__m in [:freeze, :dup, :clone, :itself, :eql?, :equal?, :object_id, :__id__, :instance_variables,
         :instance_variable_get, :instance_variable_defined?, :singleton_methods, :display, :extend, :instance_variable_set],
    do: generic(r, n__m, n, args, blk, env)

  # an empty range has neither (a block's order is the list's, below)
  defp rng({:range, a, b, ex}, n__m, _n, [], nil, _) when n__m in [:min, :max, :minmax] and is_integer(a) and is_integer(b) do
    last = if ex, do: b - 1, else: b

    case n__m do
      :minmax -> if last < a, do: [nil, nil], else: [a, last]
      _ when last < a -> nil
      :min -> a
      :max -> last
    end
  end

  defp rng({:range, a, _, _}, n__m, _n, [], _, _) when n__m in [:first, :begin], do: a
  defp rng({:range, a, _, _}, :min, _n, [], nil, _), do: a

  # (whole numbers one at a time, where a list of them all isn't needed)
  defp rng({:range, a, b, ex}, n__m, _n, [k], nil, _) when n__m in [:first, :take] and is_integer(a) and is_integer(b) and is_integer(k) and k >= 0,
    do: ints(a, b, ex) |> Enum.take(k)

  defp rng({:range, a, b, ex} = r, :each, _, [], blk, env) when blk != nil and is_integer(a) and is_integer(b),
    do: (Enum.each(ints(a, b, ex), &yield1(blk, &1, env)); r)

  defp rng({:range, a, b, ex}, n__m, _, [], blk, env) when blk != nil and n__m in [:find, :detect] and is_integer(a) and is_integer(b),
    do: Enum.find(ints(a, b, ex), &t?(yield1(blk, &1, env)))

  defp rng({:range, a, b, ex}, :take_while, _, [], blk, env) when blk != nil and is_integer(a) and is_integer(b),
    do: Enum.take_while(ints(a, b, ex), &t?(yield1(blk, &1, env)))

  # (no number is nil or false)
  defp rng({:range, a, b, ex}, n__m, _, [], nil, _) when n__m in [:any?, :none?] and is_integer(a) and is_integer(b),
    do: Enum.empty?(ints(a, b, ex)) == (n__m == :none?)

  # (1..), (1..Float::INFINITY): lazily
  defp rng({:range, a, b, _}, :first, _, [n], _, _) when is_integer(a) and b in [nil, :infinity], do: Enum.to_list(a..(a + n - 1)//1)
  defp rng({:range, _, b, _}, n__m, _n, [], _, _) when b in [nil, :infinity] and n__m in [:size, :count], do: :infinity
  defp rng({:range, _, b, false}, n__m, _n, [], _, _) when n__m == :last, do: b
  defp rng({:range, _, b, false}, :max, _n, [], nil, _), do: b
  defp rng({:range, _, b, true}, :max, _, [], nil, _), do: b - 1
  defp rng({:range, _, b, _}, :end, _, [], _, _), do: b
  defp rng({:range, _, _, ex}, :exclude_end?, _, [], _, _), do: ex

  defp rng({:range, a, b, ex}, n__m, _n, [x], _, env) when n__m in [:include?, :member?, :cover?, :"==="] do
    (a == nil or ordered(a, x, env) in [-1, 0]) and (b == nil or ordered(x, b, env) in if(ex, do: [-1], else: [-1, 0]))
  end

  defp rng({:range, a, b, ex}, n__m, _n, [], nil, _) when n__m in [:size, :count] and is_integer(a) and is_integer(b),
    do: max(0, b - a + if(ex, do: 0, else: 1))

  defp rng({:range, a, b, ex} = r, :sum, _, [], nil, _) when is_integer(a) and is_integer(b) do
    last = if ex, do: b - 1, else: b
    if last < a, do: (_ = r; 0), else: div((a + last) * (last - a + 1), 2)
  end

  defp rng({:range, a, b, ex}, :step, _, [s], blk, env) do
    if is_number(s) and s == 0, do: err("ArgumentError", "step can't be 0")

    if b == nil and blk == nil,
      do: err("NotImplementedError", "an endless range's step without a block: enumerators are arrays in RuBEAM; give it a block, or the range an end")

    down? = is_number(s) and s < 0

    in? = fn x ->
      cond do
        b == nil -> true
        down? -> if(ex, do: x > b, else: x >= b)
        true -> if(ex, do: x < b, else: x <= b)
      end
    end

    # (one at a time to a block, which may end an endless one)
    xs = Stream.take_while(Stream.iterate(a, &(&1 + s)), in?)
    if blk, do: (Enum.each(xs, &yield1(blk, &1, env)); {:range, a, b, ex}), else: Enum.to_list(xs)
  end

  defp rng({:range, a, b, ex}, :inspect, _, [], _, env),
    do: if(a == nil, do: "", else: insp(a, env)) <> if(ex, do: "...", else: "..") <> if(b == nil, do: "", else: insp(b, env))

  defp rng({:range, a, b, ex}, :to_s, _, [], _, env),
    do: str(a, env) <> if(ex, do: "...", else: "..") <> if(b == nil, do: "", else: str(b, env))

  defp rng(r, :each, _, [], nil, _), do: {:enum, Values.to_list(r), {:over, r}}
  defp rng(r, :each, _, [], blk, env) when blk != nil, do: (arr(Values.to_list(r), :each, "each", [], blk, env); r)
  defp rng(r, n__m, _n, [], _, _) when n__m in [:to_a, :entries], do: Values.to_list(r)
  defp rng(r, n__m, n, args, blk, env) when n__m in [:"==", :"!=", :class, :is_a?, :nil?, :hash, :frozen?, :then, :yield_self, :__rubeam_tap, :tap, :send, :public_send, :__send__, :method, :instance_of?, :kind_of?, :respond_to?, :"!"],
    do: generic(r, n__m, n, args, blk, env)

  defp rng(r, n__m, n, args, blk, env), do: arr(Values.to_list(r), n__m, n, args, blk, env)

  defp ints(a, b, ex), do: a..if(ex, do: b - 1, else: b)//1

  # --- Proc --------------------------------------------------------------
  # `l.call(1) { … }`: to a `&blk` parameter, where there is one
  defp prc(pr, n__m, _n, args, blk, env) when blk != nil and n__m in [:call, :"()", :yield, :"[]", :"==="] do
    {f, ps} =
      case pr do
        %Proc{body: {:compiled, f}, params: ps} -> {f, ps}
        %Proc{body: {:self_compiled, f, _}, params: ps} -> {f, ps}
        %Proc{params: ps, env: %{}} -> {&I.call_block(pr, &1, env), ps}
        f when is_function(f, 1) -> {f, block_params(f)}
        _ -> {nil, nil}
      end

    if is_map(ps) and is_binary(ps[:block]), do: f.({:__rubeam_block__, blk, args}), else: I.call_block(pr, args, env)
  end

  defp prc(pr, n__m, _n, args, _, env) when n__m in [:call, :"()", :yield, :"[]", :"==="], do: I.call_block(pr, args, env)
  defp prc(f, :">>", _, [g], _, _), do: {:compose, f, g}
  defp prc(f, :"<<", _, [g], _, _), do: {:compose, g, f}
  defp prc(pr, :to_proc, _, [], _, _), do: pr
  defp prc(f, :lambda?, _, [], _, _) when not is_struct(f), do: match?({:symproc, _}, f)
  defp prc(_, :source_location, _, [], _, _), do: nil
  defp prc(%Proc{lambda: l}, :lambda?, _, [], _, _), do: l

  defp prc(%Proc{params: ps} = pr, :arity, _, [], _, _) do
    n = length(ps.req) + length(Map.get(ps, :last, []))
    req_kw? = Enum.any?(ps.kw, &match?({_, :required}, &1))
    n = if req_kw?, do: n + 1, else: n
    opt_kw? = not req_kw? and (ps.kw != [] or ps.kwrest != nil)
    # (optional arguments only count for a lambda: `proc { |a, b = 1| }` is 1)
    if ps.rest != nil or (pr.lambda and (ps.opt != [] or opt_kw?)), do: -n - 1, else: n
  end

  defp prc(%Proc{params: ps} = pr, :parameters, _, [], _, _) do
    # (as they were written: RuBEAM.Parser renames one that would assign a variable outside, and (a, b) has no name)
    name = fn k, n ->
      if n =~ ~r/\A__destructure_\d+x\d+\z/, do: [{:sym, k}], else: [{:sym, k}, {:sym, String.replace(n, ~r/__own\d+x\d+\z/, "")}]
    end

    Enum.map(ps.req, &name.(if(pr.lambda, do: "req", else: "opt"), &1)) ++
      Enum.map(ps.opt, &name.("opt", elem(&1, 0))) ++
      if(ps.rest, do: [name.("rest", ps.rest)], else: []) ++
      Enum.map(Map.get(ps, :last, []), &name.(if(pr.lambda, do: "req", else: "opt"), &1)) ++
      Enum.map(ps.kw, fn {k, v} -> name.(if(v == :required, do: "keyreq", else: "key"), k) end) ++
      if(ps.kwrest, do: [if(ps.kwrest == "__nokey", do: [{:sym, "nokey"}], else: name.("keyrest", ps.kwrest))], else: []) ++
      if(ps.block, do: [name.("block", ps.block)], else: [])
  end
  # a compiled block answers its parameter list when asked (Compiler.c_block2);
  # a function made elsewhere doesn't know it: arity unknown, as for |*a|
  defp prc(f, n__m, n, [], blk, env) when is_function(f, 1) and n__m in [:arity, :parameters] do
    case block_params(f) do
      nil -> if n__m == :arity, do: -1, else: [[{:sym, "rest"}]]
      ps -> prc(%Proc{params: ps, lambda: false}, n__m, n, [], blk, env)
    end
  end

  defp prc(f, :arity, _, [], _, _) when is_function(f), do: -1
  defp prc(%Proc{lambda: true}, n__m, _n, [], _, _) when n__m in [:inspect, :to_s], do: "#<Proc (lambda)>"
  defp prc(_, n__m, _n, [], _, _) when n__m in [:inspect, :to_s], do: "#<Proc>"

  defp prc(pr, :curry, _, [], _, _) do
    case pr do
      %Proc{params: %{req: req}} when length(req) > 1 -> curry(pr, length(req), [])
      _ -> pr
    end
  end

  defp prc(pr, n__m, n, args, blk, env), do: generic(pr, n__m, n, args, blk, env)

  @doc false
  def block_params(f) do
    {:module, m} = :erlang.fun_info(f, :module)

    case Atom.to_string(m) do
      # (code eval'd at run time too: its modules are the program's)
      "Elixir.RuBEAM.Prog." <> _ -> f.(:__rubeam_params__)
      _ -> nil
    end
  rescue
    FunctionClauseError -> nil
  end

  # A curried proc is itself a Proc whose body is a native continuation.
  defp curry(pr, arity, acc) do
    %Proc{
      lambda: true,
      params: %{req: ["x"], opt: [], rest: nil, kw: [], kwrest: nil, block: nil},
      env: %RuBEAM.Env{},
      body: {:native, fn x, env ->
        args = acc ++ [x]
        if length(args) == arity, do: I.call_block(pr, args, env), else: curry(pr, arity, args)
      end}
    }
  end

  # --- Future ------------------------------------------------------------
  defp future(f, n__m, _n, [], _, _) when n__m in [:value, :await, :join], do: await(f)
  defp future(_, n__m, _n, [], _, _) when n__m in [:inspect, :to_s], do: "#<Future>"
  defp future(f, n__m, n, args, blk, env), do: generic(f, n__m, n, args, blk, env)

  defp clamp(r, lo, hi, env) do
    cond do
      lo != nil and I.compare(r, lo, env) < 0 -> lo
      hi != nil and I.compare(r, hi, env) > 0 -> hi
      true -> r
    end
  end

  # (an end of nil is open: any bound is inside it)
  defp clamp_range({:range, b, e, excl}, lo, hi, env) do
    b2 = if b == nil, do: lo, else: clamp(b, lo, hi, env)
    e2 = if e == nil, do: hi, else: clamp(e, lo, hi, env)
    {:range, b2, e2, excl and e2 === e}
  end

  # --- Objects (user classes & exceptions) --------------------------------
  defp obj(o, :with, _, [], _, _), do: o

  defp obj(o, :with, _, [{:hash, pairs}], _, _) do
    Enum.reduce(pairs, o, fn {{:sym, k}, v}, acc ->
      iv = String.to_atom("@" <> k)

      if Map.has_key?(acc.ivars, iv),
        do: %{acc | ivars: Map.put(acc.ivars, iv, v)},
        else: err("ArgumentError", "unknown attribute '#{k}' for #{o.class}")
    end)
  end

  defp obj(%Obj{ivars: iv}, :instance_variables, _, [], _, _), do: iv |> RuBEAM.Holder.state() |> Map.keys() |> Enum.map(&Atom.to_string/1) |> Enum.filter(&match?("@" <> _, &1)) |> Enum.map(&{:sym, &1})
  # (a name with no atom was never set: asking makes none)
  defp obj(%Obj{ivars: iv}, :instance_variable_get, _, [n], _, _), do: (k = Values.existing_atom(const_str(n))) && RuBEAM.Holder.get(iv, k)
  defp obj(%Obj{ivars: iv}, :instance_variable_defined?, _, [n], _, _), do: (k = Values.existing_atom(const_str(n))) != nil and RuBEAM.Holder.key?(iv, k)

  # Module.new / Class.new without a constant: anonymous
  defp obj(%Obj{class: c}, :name, _, [], _, _) when c in ["Module", "Class"], do: nil

  defp obj(%Obj{} = o, :cause, _, [], _, env) do
    if Values.is_a?(o, "Exception", env.program), do: o.ivars[:__cause], else: generic(o, :cause, "cause", [], nil, env)
  end

  defp obj(%Obj{ivars: iv}, n__m, _n, [], _, _) when n__m in [:backtrace, :backtrace_locations] and is_map_key(iv, :__backtrace), do: iv.__backtrace
  defp obj(%Obj{} = o, :exception, _, args, _, env) when length(args) < 2 do
    cond do
      not Values.is_a?(o, "Exception", env.program) -> generic(o, :exception, "exception", args, nil, env)
      args == [] -> o
      true -> exc_put(o, :__message, hd(args))
    end
  end

  # frames aren't kept as Ruby lines: none, until set_backtrace gives some
  defp obj(%Obj{} = o, n__m, n, [], _, env) when n__m in [:backtrace, :backtrace_locations] do
    if Values.is_a?(o, "Exception", env.program), do: [], else: generic(o, n__m, n, [], nil, env)
  end

  defp obj(%Obj{} = o, :name, n, [], _, env) do
    if Values.is_a?(o, "NameError", env.program), do: o.ivars[:__name], else: generic(o, :name, n, [], nil, env)
  end

  # LoadError#path: what a failed `require` looked for (the errors are made by the loader, as text)
  defp obj(%Obj{ivars: %{__message: "cannot load such file -- " <> path}} = o, :path, n, [], _, env) do
    if Values.is_a?(o, "LoadError", env.program), do: path, else: generic(o, :path, n, [], nil, env)
  end

  defp obj(%Obj{} = o, :path, n, [], _, env) do
    if Values.is_a?(o, "LoadError", env.program), do: nil, else: generic(o, :path, n, [], nil, env)
  end

  defp obj(%Obj{} = o, m, n, [], _, env) when m in [:key, :receiver, :matchee] do
    at = %{key: :__key, receiver: :__receiver, matchee: :__matchee}[m]

    cond do
      not Values.is_a?(o, if(m == :receiver, do: "KeyError", else: "NoMatchingPatternKeyError"), env.program) and
          not (m == :key and Values.is_a?(o, "KeyError", env.program)) -> generic(o, m, n, [], nil, env)
      is_map_key(o.ivars, at) -> o.ivars[at]
      true -> err("ArgumentError", "no #{n} is available")
    end
  end

  # $?
  defp obj(%Obj{class: "Process::Status", ivars: %{__status: st, __pid: pid}} = o, m, n, args, blk, env) do
    code = Bitwise.bsr(st, 8)

    case {m, args} do
      {:success?, []} -> code == 0
      {:exitstatus, []} -> code
      {:exited?, []} -> true
      {:signaled?, []} -> false
      {:stopped?, []} -> false
      {:termsig, []} -> nil
      {:pid, []} -> pid
      {:to_i, []} -> st
      {:to_s, []} -> "pid #{pid} exit #{code}"
      {:inspect, []} -> "#<Process::Status: pid #{pid} exit #{code}>"
      {:==, [i]} when is_integer(i) -> st == i
      _ -> generic(o, m, n, args, blk, env)
    end
  end

  defp obj(%Obj{} = o, :message, n, [], _, env) do
    if Values.is_a?(o, "Exception", env.program), do: Values.exc_message(o), else: generic(o, :message, n, [], nil, env)
  end

  defp obj(%Obj{} = o, n__m, n, args, _, env) when n__m in [:full_message, :detailed_message] and (args == [] or (tl(args) == [] and elem(hd(args), 0) == :hash)) do
    cond do
      not Values.is_a?(o, "Exception", env.program) -> generic(o, n__m, n, args, nil, env)
      n__m == :full_message -> RuBEAM.FullMessage.full(o, List.first(args), env)
      true -> RuBEAM.FullMessage.detailed(o, List.first(args), env)
    end
  end

  defp obj(o, op__m, op, [x], _, env) when op__m in ~w(< > <= >=)a do
    if I.user_method(o, "<=>", env.program, false) do
      c = I.compare(o, x, env)

      case op do
        "<" -> c < 0
        ">" -> c > 0
        "<=" -> c <= 0
        ">=" -> c >= 0
      end
    else
      generic(o, op__m, op, [x], nil, env)
    end
  end

  # a connection's state isn't something to print (and may refer back to it)
  defp obj(%Obj{ivars: %{__holder__: _}} = o, :inspect, _, [], _, _), do: "#<#{Values.shown_class(o.class)}>"
  defp obj(%Obj{ivars: iv} = o, n__m, _n, args, _, env) when n__m in [:dup, :clone] and (args == [] or n__m == :clone) do
    copy = if is_map_key(iv, :__holder__), do: RuBEAM.Holder.dup(o), else: o
    # (a dup isn't extended with what the object was; a clone is)
    copy = if n__m == :dup and match?("+" <> _, o.class), do: (c = Values.shown_class(o.class); %{copy | class: c, mod: env.program.classes[c].mod}), else: copy
    RuBEAM.Runtime.copied(env, copy, o, if(n__m == :dup, do: "initialize_dup", else: "initialize_clone"))
  end

  defp obj(%Obj{} = o, :inspect, _, [], _, env) do
    if Values.is_a?(o, "Exception", env.program) do
      "#<#{Values.shown_class(o.class)}: #{Values.exc_message(o)}>"
    else
      attrs = I.all_attrs(o.class, env.program)

      fields =
        o.ivars
        |> Enum.reject(fn {k, _} -> k == :__identity__ end)
        # (a map's own order is that of when the VM first saw each name)
        |> Enum.sort_by(fn {k, _} -> Enum.find_index(attrs, &(&1 == String.trim_leading(Atom.to_string(k), "@"))) || length(attrs) end)
        |> Enum.map_join(", ", fn {k, v} -> "#{String.trim_leading(Atom.to_string(k), "@")}=#{insp(v, env)}" end)
      if fields == "", do: "#<#{Values.shown_class(o.class)}>", else: "#<#{Values.shown_class(o.class)} #{fields}>"
    end
  end

  defp obj(%Obj{} = o, :to_s, _, [], _, env) do
    if Values.is_a?(o, "Exception", env.program), do: Values.exc_message(o), else: "#<#{Values.shown_class(o.class)}>"
  end

  # Enumerable in a user class: the elements its `each` yields, then Array's version
  defp obj(%Obj{} = o, n__m, n, args, blk, env) when n__m != :each do
    if RuBEAM.MethodTables.responds?("Enumerable", n) and Values.is_a?(o, "Enumerable", env.program) and
         I.user_method(o, "each", env.program, false) != nil,
       do: arr(enum_items(o, env), n__m, n, args, blk, env),
       else: generic(o, n__m, n, args, blk, env)
  end

  defp obj(o, n__m, n, args, blk, env), do: generic(o, n__m, n, args, blk, env)

  defp obj_range(a, b, ex, env) do
    Stream.iterate(a, &I.call(&1, "succ", [], nil, nil, env))
    |> Enum.reduce_while([], fn x, acc ->
      case I.compare(x, b, env) do
        c when c < 0 -> {:cont, [x | acc]}
        0 -> {:halt, if(ex, do: acc, else: [x | acc])}
        _ -> {:halt, acc}
      end
    end)
    |> Enum.reverse()
  end

  @doc "Everything a user Enumerable's each yields (several values come as an array)"
  def enum_items(o, env) do
    ref = make_ref()
    PD.put(ref, [])

    collect = %Proc{
      params: %{req: [], opt: [], rest: "xs", kw: [], kwrest: nil, block: nil, post: []},
      body: {:compiled, fn args -> PD.put(ref, [(case args do [x] -> x; xs -> xs end) | PD.get(ref)]); nil end}
    }

    try do
      I.call(o, "each", [], nil, collect, env)
      Enum.reverse(PD.get(ref))
    after
      PD.delete(ref)
    end
  end

  # --- Anything -----------------------------------------------------------
  # `subscriber.public_methods(false)`: its class's instance methods
  defp generic(r, n, args, blk, env), do: generic(r, ma(n), n, args, blk, env)

  defp generic(%Obj{class: c}, m__m, _m, args, blk, env) when m__m in [:methods, :public_methods],
    do: klass(c, :instance_methods, "instance_methods", if(args == [false], do: [false], else: []), blk, env)

  defp generic(r, :"==", _, [o], _, env) when is_list(r), do: Equal.same?(r, o, env)
  defp generic(r, :"==", _, [o], _, _), do: r == o
  defp generic(r, :"!=", _, [o], _, env), do: not t?(I.call(r, "==", [o], nil, nil, env))
  defp generic(r, :"!", _, [], _, _), do: not t?(r)
  defp generic(r, :eql?, _, [o], _, _) when is_list(r), do: Equal.eql?(r, o)
  defp generic(r, n__m, _n, [o], _, _) when n__m in [:eql?, :equal?], do: r === o
  defp generic(r, :hash, _, [], _, _) when is_list(r), do: Equal.code(r)
  defp generic(r, :"===", _, [o], _, env), do: t?(I.call(r, "==", [o], nil, nil, env))
  defp generic(nil, :"=~", _, [_], _, _), do: nil
  defp generic(r, :"!~", _, [o], _, env), do: not t?(I.call(r, "=~", [o], nil, nil, env))
  defp generic({:class, c}, :class, _, [], _, env), do: {:class, if(Values.module?(c, env.program), do: "Module", else: "Class")}
  defp generic(r, :class, _, [], _, _), do: {:class, Values.shown_class(Values.class_of(r))}
  # a class is an instance of its own and its superclasses' singleton classes
  defp generic({:class, k}, n__m, _n, [{:class, "#<Class:" <> c}], _, env) when n__m in [:is_a?, :kind_of?],
    do: defining(k, env, &(&1.name <> ">" == c)) != nil

  defp generic(r, n__m, _n, [{:class, c}], _, env) when n__m in [:is_a?, :kind_of?], do: Values.is_a?(r, c, env.program)
  defp generic({:class, k}, :instance_of?, _, [{:class, c}], _, env), do: c == if(Values.module?(k, env.program), do: "Module", else: "Class")
  defp generic(r, :instance_of?, _, [{:class, c}], _, _), do: Values.shown_class(Values.class_of(r)) == c
  defp generic(r, :nil?, _, [], _, _), do: r == nil
  # objects change through their methods (rebinding the receiver), so code
  # guarding a mutation with `raise FrozenError if frozen?` must see them as
  # not frozen; plain values (strings, numbers, collections) are
  defp generic(%Obj{}, :frozen?, _, [], _, _), do: false
  defp generic(r, :frozen?, _, [], _, _), do: (_ = r; true)
  defp generic(r, n__m, _n, [], _, _) when n__m in [:freeze, :dup, :clone, :itself], do: r
  # (whether a copy is frozen makes no difference to a value)
  defp generic(r, :clone, _n, [{:hash, [{{:sym, "freeze"}, f}]}], _, _) do
    cond do
      f not in [true, false, nil] -> err("ArgumentError", "unexpected value for freeze: #{Values.shown_class(Values.class_of(f))}")
      f == false and (is_number(r) or is_atom(r) or match?({:sym, _}, r)) -> err("ArgumentError", "can't unfreeze #{Values.shown_class(Values.class_of(r))}")
      true -> r
    end
  end
  defp generic(r, n__m, _n, [], blk, env) when n__m in [:then, :yield_self, :__rubeam_tap] and blk != nil, do: yield1(blk, r, env)
  defp generic(r, :tap, _, [], blk, env) when blk != nil, do: (yield1(blk, r, env); r)
  defp generic(r, n__m, _n, [], _, _) when n__m in [:hash, :object_id, :__id__], do: :erlang.phash2(r)
  defp generic(r, :respond_to?, _, [m | rest], blk, env) when is_binary(m), do: generic(r, :respond_to?, "respond_to?", [{:sym, m} | rest], blk, env)

  # (what the class table answers is kept in MethodCache, shared by every
  # process and dropped when a method is defined at run time: it took 1.2 us,
  # CRuby 0.1, and a view asks its controller twice as it's made. Only
  # respond_to_missing? is asked each time.)
  defp generic(%Obj{} = r, :respond_to?, _, [{:sym, m} | rest], _, %{program: %{main: _} = program} = env) do
    priv = t?(List.first(rest))

    {found, missing?} =
      RuBEAM.MethodCache.method(program, {:responds, Values.class_of(r), m, priv}, m, fn ->
        {(I.responds?(r, m, env) and (priv or not I.private?(r, m, program))) or
           (priv and (RuBEAM.MethodTables.kernel_private?(m) or I.user_method(r, m, program, true) != nil)),
         I.user_method(r, "respond_to_missing?", program, false) != nil}
      end)

    found or
      (missing? and t?(I.call(r, "respond_to_missing?", [{:sym, m}, List.first(rest) || false], nil, nil, env)))
  end

  defp generic(%Obj{} = r, :respond_to?, _, [{:sym, m} | rest], _, env) do
    (I.responds?(r, m, env) and (t?(List.first(rest)) or not I.private?(r, m, env.program))) or
      (t?(List.first(rest)) and (RuBEAM.MethodTables.kernel_private?(m) or I.user_method(r, m, env.program, true) != nil)) or
      (I.user_method(r, "respond_to_missing?", env.program, false) != nil and
         t?(I.call(r, "respond_to_missing?", [{:sym, m}, List.first(rest) || false], nil, nil, env)))
  end

  defp generic(r, :respond_to?, _, [{:sym, m} | rest], _, env),
    do: if(t?(List.first(rest)), do: I.responds?(r, m, env) or RuBEAM.MethodTables.kernel_private?(m), else: I.responds?(r, m, env) and not I.private?(r, m, env.program))
  # enum_for(:each_pair, …): what the method yields, collected (so it must end)
  defp generic(r, n__m, _n, args, _, env) when n__m in [:enum_for, :to_enum] do
    {m, rest} = case args do
      [] -> {"each", []}
      [m | rest] -> {const_str(m), rest}
    end

    slot = {:rubeam_enum_for, make_ref()}
    PD.put(slot, [])

    collect = fn args ->
      PD.put(slot, [if(match?([_], args), do: hd(args), else: args) | PD.get(slot)])
      nil
    end

    # (keywords came folded into a trailing Hash, as for send)
    {rest, kw} =
      case Values.hn(List.last(rest)) do
        {:hash, [_ | _] = pairs} -> if Enum.all?(pairs, &match?({{:sym, _}, _}, &1)), do: {Enum.drop(rest, -1), pairs}, else: {rest, nil}
        _ -> {rest, nil}
      end

    I.call(r, m, rest, kw, collect, env)
    slot |> Process.delete() |> Enum.reverse()
  end

  # obj.method(:name): a Method object. Objects are values, so it holds a copy of
  # obj: calling a mutating method through it doesn't change the original.
  defp generic(r, :method, _, [m], _, _) when is_binary(m) or is_tuple(m), do: {:method, r, if(is_binary(m), do: m, else: elem(m, 1))}

  defp generic(r, :public_method, _, [m], _, env) when is_binary(m) or is_tuple(m) do
    n = if is_binary(m), do: m, else: elem(m, 1)
    if Values.truthy(RuBEAM.Runtime.respond_to(env, r, n)), do: {:method, r, n}, else: err("NameError", "undefined method '#{n}' for #{Values.describe(r)}")
  end

  defp generic(r, n__m, n, [m | rest], blk, env) when n__m in [:send, :public_send, :__send__] and is_binary(m),
    do: generic(r, n__m, n, [{:sym, m} | rest], blk, env)

  # keywords reach here folded into a trailing Hash: passed on as keywords (a
  # method without keyword parameters takes them back as a trailing Hash)
  defp generic(r, n__m, _n, [{:sym, m} | rest], blk, env) when n__m in [:send, :public_send, :__send__] do
    case Values.hn(List.last(rest)) do
      {:hash, [_ | _] = pairs} ->
        if Enum.all?(pairs, &match?({{:sym, _}, _}, &1)),
          do: RuBEAM.Runtime.send_call(env, r, m, Enum.drop(rest, -1), pairs, blk),
          else: RuBEAM.Runtime.send_call(env, r, m, rest, nil, blk)

      _ ->
        RuBEAM.Runtime.send_call(env, r, m, rest, nil, blk)
    end
  end

  defp generic(r, :"<=>", _, [o], _, env), do: if(same?(r, o, env), do: 0, else: nil)
  defp generic(nil, :to_s, _, [], _, _), do: ""
  defp generic(nil, :to_a, _, [], _, _), do: []
  defp generic(nil, :to_i, _, [], _, _), do: 0
  defp generic(nil, :to_f, _, [], _, _), do: 0.0
  defp generic(nil, :to_h, _, [], _, _), do: {:hash, []}
  defp generic(nil, :inspect, _, [], _, _), do: "nil"
  defp generic(b, n__m, _n, [], _, _) when is_boolean(b) and n__m in [:to_s, :inspect], do: to_string(b)
  defp generic(b, :"&", _, [o], _, _) when is_boolean(b), do: b and t?(o)
  defp generic(b, :"|", _, [o], _, _) when is_boolean(b), do: b or t?(o)
  defp generic(b, :"^", _, [o], _, _) when is_boolean(b), do: b != t?(o)
  defp generic(nil, :"&", _, [_], _, _), do: false
  defp generic(nil, n__m, _n, [o], _, _) when n__m in [:"|", :"^"], do: t?(o)
  defp generic({:class, c}, n__m, _n, [], _, _) when n__m in [:to_s, :inspect], do: c

  # the core (Kernel/Object) method, past the class's own (see Lower:
  # `define_method(:x, Kernel.instance_method(:y))`)
  defp generic(r, :__object_send, _, [{:sym, m} | rest], blk, env), do: call(r, m, rest, blk, env)
  defp generic(_, :__rubeam_undef, _, [], _, _), do: :__rubeam_undef__
  defp generic(_, :__rubeam_undef?, _, [x], _, _), do: x === :__rubeam_undef__

  # method_missing / respond_to_missing? in a user class
  defp generic(_, :respond_to_missing?, _, [_ | _], _, _), do: false

  defp generic(%Obj{} = r, n__m, n, args, blk, env) when n__m != :method_missing do
    case I.user_method(r, "method_missing", env.program, false) do
      nil -> err("NoMethodError", Values.no_method(r, n))
      mm -> I.invoke_value(mm, r, [{:sym, n} | args], nil, blk, env)
    end
  end

  # `super` from a class's own method_missing: the method that was missing
  defp generic(r, :method_missing, _, [{:sym, n} | _], _, _),
    do: err("NoMethodError", Values.no_method(r, n))

  defp generic(r, _n__m, n, args, blk, env),
    do: RuBEAM.CoreArgs.unmatched(r, n, args, env, &call(r, n, &1, blk, env))

  # Erlang's monotonic clock starts far below zero, CRuby's at the machine's boot:
  # `now - 0 > interval`, for what never ran, goes by that. What's between them, in ns
  defp since_boot do
    :persistent_term.get(:rubeam_since_boot, nil) ||
      RuBEAM.Once.put(:rubeam_since_boot, os_monotonic() - :erlang.monotonic_time(:nanosecond))
  end

  defp os_monotonic do
    case :erlang.system_info(:os_monotonic_time_source)[:time] do
      t when is_integer(t) and t > 0 -> :erlang.convert_time_unit(t, :native, :nanosecond)
      # (a machine with no such clock)
      _ -> :os.system_time(:nanosecond)
    end
  end

  # ===================================================================
  # format / sprintf (subset)
  # ===================================================================

  # `%{name}` and `%<name>05.2f`, from a hash
  @named_re ~r/%%|%([-+0 #]*\d*)(?:<(\w+)>([-+0 #]*\d*(?:\.\d+)?[a-zA-Z])|\{(\w*)\})/

  # (any Hash: a large one, one with a default, an instance of a class that extends it)
  def format(fmt, [h] = args, env) when is_tuple(h) and elem(h, 0) in [:hash, :mhash, :dhash], do: format_named(fmt, h, args, env)
  def format(fmt, [%Obj{ivars: %{__value__: v}} = h] = args, env) when is_tuple(v) and elem(v, 0) in [:hash, :mhash, :dhash], do: format_named(fmt, h, args, env)
  def format(fmt, args, env), do: format_args(fmt, args, env)

  defp format_named(fmt, h, args, env) do
    if String.contains?(fmt, ["<", "{"]) and Regex.match?(~r/%[-+0 #]*\d*[<{]/, fmt) do
      get = fn name, ref ->
        k = {:sym, name}
        # (what the Hash holds, whatever `[]` a class that extends it has; for a key that isn't there, its default)
        case Values.held_find(Values.holds(h), k) do
          {_, v} -> v
          nil -> with(nil <- I.call(h, "default", [k], nil, nil, env), do: RubyError.key_error!("key#{ref} not found", k, h))
        end
      end

      Regex.replace(@named_re, fmt, fn
        "%%", _, _, _, _ -> "%"
        _, flags, name, conv, "" when name != "" -> fmt_one("%" <> flags <> conv, get.(name, "<#{name}>"), env)
        _, flags, _, _, name -> v = str(get.(name, "{#{name}}"), env); if(flags == "", do: v, else: fmt_one("%" <> flags <> "s", v, env))
      end)
    else
      format_args(fmt, args, env)
    end
  end

  # (the format is scanned once, as bytes: it was split by a regex and each
  # piece matched by another, 5.5 us for "Views: %.1fms" (CRuby 0.3), which
  # every request's log line formats)
  defp format_args(fmt, args, env), do: fmt_args(fmt, args, env, [])

  defp fmt_args(s, args, env, out) do
    case :binary.match(s, "%") do
      :nomatch ->
        IO.iodata_to_binary(Enum.reverse(out, [s]))

      {i, 1} ->
        <<lit::binary-size(^i), rest::binary>> = s

        case fmt_spec(rest) do
          {:ok, {"", "", nil, "%"}, after_} ->
            fmt_args(after_, args, env, ["%", lit | out])

          {:ok, {_, _, _, "%"}, _} ->
            err("ArgumentError", "invalid format character - %")

          {:ok, spec, after_} ->
            case args do
              [v | args] -> fmt_args(after_, args, env, [fmt_apply(spec, v, env), lit | out])
              [] -> err("ArgumentError", "too few arguments")
            end

          :error ->
            case rest do
              <<"%">> -> err("ArgumentError", "incomplete format specifier; use %% (double %) instead")
              _ -> err("ArgumentError", "malformed format string - " <> String.slice(rest, 0, 2))
            end
        end
    end
  end

  # `%[-+0 #]*\d*(?:\.\d*)?[sdifxXobepcg%]`, parsed: {flags, width, precision, conversion}
  defp fmt_spec(<<"%", r::binary>>) do
    nf = fmt_flags(r, 0)
    nw = fmt_digits(r, nf)

    {prec, np} =
      case r do
        <<_::binary-size(^nw), ".", _::binary>> ->
          np = fmt_digits(r, nw + 1)
          {if(np == nw + 1, do: 0, else: String.to_integer(binary_part(r, nw + 1, np - nw - 1))), np}

        _ ->
          {nil, nw}
      end

    wl = nw - nf
    pl = np - nw

    case r do
      <<flags::binary-size(^nf), width::binary-size(^wl), _::binary-size(^pl), c, r::binary>> when c in ~c"sdifxXobepcg%" ->
        {:ok, {flags, width, prec, <<c>>}, r}

      _ ->
        :error
    end
  end

  defp fmt_flags(s, n) do
    case s do
      <<_::binary-size(^n), c, _::binary>> when c in ~c"-+0 #" -> fmt_flags(s, n + 1)
      _ -> n
    end
  end

  defp fmt_digits(s, n) do
    case s do
      <<_::binary-size(^n), c, _::binary>> when c in ?0..?9 -> fmt_digits(s, n + 1)
      _ -> n
    end
  end

  # %f rounds the exact value, and an exact half to even (2.25 -> "2.2")
  defp fmt_f(v, p) do
    {n, d} = if is_integer(v), do: {v, 1}, else: Float.ratio(v)
    neg? = n < 0 or (is_float(v) and <<v::float>> == <<-0.0::float>>)
    n = abs(n) * Integer.pow(10, p)
    q = div(n, d)
    r2 = 2 * rem(n, d)
    q = if r2 > d or (r2 == d and rem(q, 2) == 1), do: q + 1, else: q
    # (digits: bytes, not graphemes, which String.split_at counts at 0.7 us)
    s = Integer.to_string(q)
    s = if byte_size(s) < p + 1, do: :binary.copy("0", p + 1 - byte_size(s)) <> s, else: s
    s = if p == 0, do: s, else: binary_part(s, 0, byte_size(s) - p) <> "." <> binary_part(s, byte_size(s) - p, p)
    if neg?, do: "-" <> s, else: s
  end

  # %g: %e when the exponent is < -4 or >= precision, else %f; trailing zeros dropped
  defp fmt_g(v, p) do
    p = max(p, 1)
    e = if v == 0, do: 0, else: floor(:math.log10(abs(v)))

    s =
      if e < -4 or e >= p,
        do: :io_lib.format(~c"~.#{p}e", [v]) |> to_string(),
        else: :erlang.float_to_binary(v, decimals: max(p - 1 - e, 0))

    case String.split(s, "e") do
      [m, x] -> trim_zeros(m) <> "e" <> exp2(x)
      [m] -> trim_zeros(m)
    end
  end

  defp trim_zeros(m), do: if(String.contains?(m, "."), do: m |> String.trim_trailing("0") |> String.trim_trailing("."), else: m)

  defp exp2(x) do
    {sign, d} = if String.starts_with?(x, ["-", "+"]), do: String.split_at(x, 1), else: {"+", x}
    sign <> String.pad_leading(d, 2, "0")
  end

  defp to_number(name, v, env) do
    {:ok, n} = kernel(name, [v], nil, nil, env)
    n
  end

  defp fmt_one(spec, v, env) do
    {:ok, parsed, ""} = fmt_spec(spec)
    fmt_apply(parsed, v, env)
  end

  # (Infinity and NaN by name, padded with spaces, never zeros)
  defp fmt_apply({flags, width, _prec, conv}, v, env) when conv in ["f", "e", "g"] and v in @floats do
    {sign, name} = case v do :neg_infinity -> {"-", "Inf"}; :infinity -> {"", "Inf"}; {:nan} -> {"", "NaN"} end
    sign = cond do sign != "" -> sign; flags =~ "+" -> "+"; flags =~ " " -> " "; true -> "" end
    fmt_apply({String.replace(flags, "0", ""), width, nil, "s"}, sign <> name, env)
  end

  # what isn't a number: as Float() and Integer() take it, or their error
  defp fmt_apply({_, _, _, conv} = spec, v, env) when conv in ["f", "e", "g"] and not is_number(v),
    do: fmt_apply(spec, to_number("Float", v, env), env)

  defp fmt_apply({_, _, _, conv} = spec, v, env) when conv in ["d", "i", "x", "X", "o", "b"] and not is_number(v),
    do: fmt_apply(spec, to_number("Integer", v, env), env)

  defp fmt_apply({flags, width, prec, conv}, v, env) do
    body =
      case conv do
        "s" -> (s = str(v, env); if prec, do: binary_part(s, 0, RuBEAM.Str.offset(s, prec)), else: s)
        "p" -> insp(v, env)
        c when c in ["d", "i"] -> Integer.to_string(trunc(v))
        "f" -> fmt_f(v, prec || 6)
        "e" -> :erlang.float_to_binary(v * 1.0, scientific: prec || 6)
        "x" -> String.downcase(Integer.to_string(trunc(v), 16))
        "X" -> Integer.to_string(trunc(v), 16)
        "c" -> if(is_integer(v), do: <<v::utf8>>, else: RuBEAM.Str.first(v))
        "g" -> fmt_g(v * 1.0, prec || 6)
        "o" -> Integer.to_string(trunc(v), 8)
        "b" -> Integer.to_string(trunc(v), 2)
      end

    body =
      cond do
        flags == "" or not is_number(v) or v < 0 -> body
        String.contains?(flags, "+") -> "+" <> body
        String.contains?(flags, " ") -> " " <> body
        true -> body
      end

    w = if width == "", do: 0, else: String.to_integer(width)

    cond do
      # (widths count codepoints, as Ruby does)
      w == 0 ->
        body

      String.contains?(flags, "-") ->
        RuBEAM.Str.pad(body, w, " ", :right)

      String.contains?(flags, "0") and is_number(v) ->
        {sign, digits} = if String.starts_with?(body, ["-", "+"]), do: String.split_at(body, 1), else: {"", body}
        sign <> RuBEAM.Str.pad(digits, w - byte_size(sign), "0", :left)

      true ->
        RuBEAM.Str.pad(body, w, " ", :left)
    end
  end

  # trailing keyword hash of String#encode -> %{invalid: :replace, undef: :replace, replace: s}
  defp enc_opts(args) do
    case Values.hn(List.last(args)) do
      {:hash, pairs} ->
        opts = for {{:sym, k}, v} <- pairs, into: %{}, do: {String.to_atom(k), (case v, do: ({:sym, x} -> String.to_atom(x); x -> x))}
        {Enum.drop(args, -1), opts}

      _ ->
        {args, %{}}
    end
  end


  defp find_const(c, n, inherit?, env) do
    case RuBEAM.MethodCache.constant(env.program, {:const, c, n, inherit?}, n, fn -> const_owner(c, n, inherit?, env) end) do
      nil -> nil
      {:at, a} -> {:ok, RuBEAM.Runtime.const_at(env.program.main, a)}
      class -> {:ok, class}
    end
  end

  # {:class, name}, {:at, the constant's whole name} or nil
  defp const_owner(c, n, inherit?, env) do
    scopes =
      if c == "Object" or not inherit?, do: [c], else: Values.ancestors(c, env.program) ++ ["Object"]

    Enum.find_value(scopes, fn sc ->
      full = if(sc == "Object", do: n, else: sc <> "::" <> n)

      cond do
        Map.has_key?(env.program.classes, full) -> {:class, full}
        sc == "Object" and Values.builtin?(n) -> {:class, n}
        # (most of a class's ancestors haven't it: said without an exception, which costs a microsecond)
        not RuBEAM.Runtime.const_set?(env.program.main, full) -> nil
        true ->
          try do
            RuBEAM.Runtime.const_get(env.program.main, full)
            {:at, String.to_existing_atom(full)}
          rescue
            e in RubyError -> if e.value.class == "NameError", do: nil, else: reraise(e, __STACKTRACE__)
          end
      end
    end)
  end

  # `raise X, msg, cause: e`: cause is raise's own, other keywords are X.new's
  defp raise_opts(args) do
    with {:hash, ps} <- Values.hn(List.last(args)), {{_, c}, rest} <- List.keytake(ps, {:sym, "cause"}, 0) do
      init = Enum.drop(args, -1)
      {if(rest == [], do: init, else: init ++ [{:hash, rest}]), %{cause: c}}
    else
      _ -> {args, %{}}
    end
  end

  defp defining(nil, _env, _f), do: nil

  defp defining(c, env, f) do
    case env.program.classes[c] do
      nil -> nil
      k -> if f.(k), do: c, else: defining(k.superclass, env, f)
    end
  end

  defp exc_put(%Obj{ivars: iv} = e, k, v), do: %{e | ivars: Map.put(iv, k, v)}
  defp exc_put(e, _, _), do: e

  # how the first class or module that has the method has it; nil: none does
  defp visibility(c, n, env) when n in ~w(initialize initialize_copy initialize_clone initialize_dup respond_to_missing?) do
    # (every class has Object's; a module, only its own or that of one it includes)
    has? = fn a -> (k = env.program.classes[a]) != nil and (is_map_key(k.methods, n) or is_map_key(k.privates || %{}, n) or n in (k.own || [])) end
    if Values.module?(c, env.program) and not Enum.any?(Values.ancestors(c, env.program), has?), do: nil, else: :private
  end

  defp visibility(c, n, env) do
    main = env.program.main

    Enum.find_value(Values.ancestors(c, env.program), fn a ->
      k = env.program.classes[a]

      cond do
        v = RuBEAM.Runtime.dyn_visibility(main, a, n) -> v
        is_map_key(RuBEAM.Runtime.dyn_table(main, a), n) -> :public
        k != nil and is_map_key(k.privates || %{}, n) -> k.privates[n]
        # (at the top of a file: a private one of every object)
        k != nil and match?(%{^n => {:compiled, _, _, true}}, k.methods) -> :private
        # (a module's methods live in its includers: it only has their names)
        k != nil and (is_map_key(k.methods, n) or n in (k.own || []) or attr?(k, n)) -> :public
        RuBEAM.MethodTables.responds?(a, n) == true -> :public
        true -> nil
      end
    end) || if(I.user_method(%Obj{class: c}, n, env.program, false) != nil or RuBEAM.Runtime.dyn_method(env.program, c, n) != nil, do: :public)
  end

  defp attr?(k, n), do: Enum.any?(k.attrs, fn {a, kind} -> (n == a and kind != :writer) or (kind != :reader and n == a <> "=") end)

  # Whether the class's or module's own body, or the running program in it, defines the method
  # or says how visible it is. (A class has copies of its modules' methods, and only the names of
  # the public ones of its own. The core classes' own methods aren't told from those they inherit)
  defp own_method?(c, n, env) do
    k = env.program.classes[c]
    main = env.program.main

    RuBEAM.MethodTables.responds?(c, n) == true or is_map_key(RuBEAM.Runtime.dyn_table(main, c), n) or RuBEAM.Runtime.dyn_visibility(main, c, n) != nil or
      (k != nil and
         (n in (k.own || []) or attr?(k, n) or
            (is_map_key(k.privates || %{}, n) and
               not Enum.any?(Values.ancestors(c, env.program), &(&1 != c and module_method?(env.program.classes[&1], n))))))
  end

  defp const_str({:sym, s}), do: s
  defp const_str(s) when is_binary(s), do: s


  # Ruby's awk-style split (`split`, `split(nil)`, `split(" ")`): fields between
  # runs of ASCII whitespace, leading whitespace skipped. A positive limit makes
  # the rest of the string, from its next field on, the last field (1: the
  # string as it is); any limit keeps the empty field after trailing
  # whitespace. A byte loop:
  # the two regexes it was took 2.5 us for "alpha beta 7", String.split/1 6.5,
  # this 0.2.
  defp awk_split("", _), do: []
  defp awk_split(s, 1), do: [s]
  defp awk_split(s, limit), do: awk_split(s, limit, 0, 0, byte_size(s), false, 0, [])

  # (start: of the field being read, or where whitespace began; in: inside a field)
  defp awk_split(s, limit, start, i, n, inf, count, acc) when i < n do
    c = :binary.at(s, i)

    cond do
      c in ~c" \t\n\v\f\r" ->
        if inf,
          do: awk_split(s, limit, i + 1, i + 1, n, false, count + 1, [binary_part(s, start, i - start) | acc]),
          else: awk_split(s, limit, i + 1, i + 1, n, false, count, acc)

      inf ->
        awk_split(s, limit, start, i + 1, n, true, count, acc)

      # a field starts: the last one a limit allows takes the rest
      limit > 0 and count == limit - 1 ->
        :lists.reverse([binary_part(s, i, n - i) | acc])

      true ->
        awk_split(s, limit, i, i + 1, n, true, count, acc)
    end
  end

  defp awk_split(s, limit, start, n, n, inf, _count, acc) do
    acc =
      cond do
        inf -> [binary_part(s, start, n - start) | acc]
        # (whitespace at the end: an empty field, kept unless there's no limit)
        limit != 0 -> ["" | acc]
        true -> acc
      end

    :lists.reverse(acc)
  end

  defp pad_side(:ljust), do: :right
  defp pad_side(:rjust), do: :left
  defp pad_side(:center), do: :both

  # (a byte that isn't part of a UTF-8 character counts as itself)
  defp count_in(<<c, rest::binary>>, cs, n) when c < 128, do: count_in(rest, cs, if(in_cmask?(c, cs), do: n + 1, else: n))
  defp count_in(<<c::utf8, rest::binary>>, cs, n), do: count_in(rest, cs, if(in_cmask?(c, cs), do: n + 1, else: n))
  defp count_in(<<c, rest::binary>>, cs, n), do: count_in(rest, cs, if(in_cmask?(c, cs), do: n + 1, else: n))
  defp count_in(<<>>, _, n), do: n

  # (the characters kept appended to a binary, which grows in place. Each clause calls itself on the rest: through a helper, the
  # match context was lost and every character made a sub-binary)
  defp delete_in(<<c, rest::binary>>, s, cs, acc) when c < 128,
    do: delete_in(rest, s, cs, if(in_cmask?(c, cs), do: acc, else: <<acc::binary, c>>))

  defp delete_in(<<c::utf8, rest::binary>>, s, cs, acc),
    do: delete_in(rest, s, cs, if(in_cmask?(c, cs), do: acc, else: <<acc::binary, c::utf8>>))

  defp delete_in(<<c, rest::binary>>, s, cs, acc),
    do: delete_in(rest, s, cs, if(in_cmask?(c, cs), do: acc, else: <<acc::binary, c>>))

  defp delete_in(<<>>, _, _, acc), do: acc

  # (up to the first character deleted nothing is built: s itself when none is)
  defp delete_scan(<<c, rest::binary>>, s, cs, i) when c < 128,
    do: if(in_cmask?(c, cs), do: delete_in(rest, s, cs, binary_part(s, 0, i)), else: delete_scan(rest, s, cs, i + 1))

  defp delete_scan(<<c::utf8, rest::binary>>, s, cs, i),
    do: if(in_cmask?(c, cs), do: delete_in(rest, s, cs, binary_part(s, 0, i)), else: delete_scan(rest, s, cs, i + utf8_size(c)))

  defp delete_scan(<<c, rest::binary>>, s, cs, i),
    do: if(in_cmask?(c, cs), do: delete_in(rest, s, cs, binary_part(s, 0, i)), else: delete_scan(rest, s, cs, i + 1))

  defp delete_scan(<<>>, s, _, _), do: s

  defp utf8_size(c) when c < 0x800, do: 2
  defp utf8_size(c) when c < 0x10000, do: 3
  defp utf8_size(_), do: 4

  # (cs nil: every character squeezes)
  defp squeeze([c | t], cs, c, acc) when cs == nil, do: squeeze(t, cs, c, acc)
  defp squeeze([c | t], cs, c, acc), do: squeeze(t, cs, c, if(in_sets?(c, cs), do: acc, else: [c | acc]))
  defp squeeze([c | t], cs, _, acc), do: squeeze(t, cs, c, [c | acc])
  defp squeeze([], _, _, acc), do: :lists.reverse(acc)

  defp swapcase(c) when c in ?a..?z, do: c - 32
  defp swapcase(c) when c in ?A..?Z, do: c + 32
  defp swapcase(c) when c < 128, do: c

  defp swapcase(c) do
    ch = <<c::utf8>>

    case String.upcase(ch) do
      ^ch -> String.downcase(ch)
      u -> u
    end
  end

  defp chars_split(s, limit) do
    {first, rest} = Enum.split(String.codepoints(s), limit - 1)
    if rest == [], do: first, else: first ++ [Enum.join(rest)]
  end

  defp bit_len(0), do: 0
  defp bit_len(n), do: length(Integer.digits(n, 2))
end
