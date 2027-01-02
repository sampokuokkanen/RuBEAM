defmodule RuBEAM.Mutation do
  @moduledoc """
  Swift-style mutating methods, inferred for the whole program.

  Objects are values. A method may still assign instance variables, like a
  Swift `mutating func`; the caller then rebinds the receiver to the updated
  copy (`cb.discard_a(e)` rebinds `cb`). A method that mutates one of its
  parameters (`list << x`, `cb.match(e)`, passing it on to another inout
  position) without reassigning it gets an inout parameter: the final value is
  handed back and the caller rebinds the argument variable.

  Ruby code that mutates objects therefore keeps working. What changes is
  aliasing: two variables never share one object, so mutating through one is
  never visible through the other.

  The result is keyed by method name (dispatch is by name):
  `%{name => %{self: boolean, inout: [positional index]}}`, holding only the
  names that mutate something. Every method with such a name uses the
  mutating calling convention.

  `blk: true` on a name: some object calls it on itself with a block that
  changes that object (`def save = with_transaction { @saved = true }`). The
  method and its block then work on one object through two variables, so the
  method keeps its self in step with the block's around every use of the block
  (see Compiler.share_self).
  """

  @sends ~w(send public_send __send__)
  # (the last three: dup and clone run them on the copy, see Runtime.copied)
  @mutators ~w(__extend << push append unshift prepend concat []= pop shift delete delete_at clear store update replace
               insert fill sort! map! select! reject! uniq! compact! flatten! shuffle! reverse! rotate! keep_if delete_if
               transform_values! transform_keys! merge! filter! instance_eval instance_exec set_backtrace instance_variable_set remove_instance_variable send public_send __send__
               initialize_copy initialize_dup initialize_clone)
  # (of the above, the ones Object has: handled where they're called, not as data)
  @object_mutators ~w(__extend instance_eval instance_exec set_backtrace instance_variable_set remove_instance_variable send public_send __send__)
  @not_setters ~w(== != <= >= === =~ !)
  @ivar_writes ~w(instance_variable_write_node instance_variable_operator_write_node instance_variable_or_write_node
                  instance_variable_and_write_node instance_variable_target_node)
  @index_writes ~w(index_operator_write_node index_or_write_node index_and_write_node call_operator_write_node
                   call_or_write_node call_and_write_node)
  @local_writes ~w(local_variable_write_node local_variable_operator_write_node local_variable_or_write_node
                   local_variable_and_write_node local_variable_target_node)

  @key :rubeam_mut

  def put(info), do: Process.put(@key, info)
  def get, do: Process.get(@key, %{})
  def lookup(name), do: Map.get(get(), name)

  # A `!` name mutates when a builtin's method of the name does (`map!`), or
  # when the program defines no method of the name: the call reaches
  # method_missing or a method defined at run time (ActiveModel's
  # `title_will_change!`), which may change the receiver. One the program
  # defines (`save!`, `fetch_value_at!`) mutates only as its definitions do,
  # which the analysis sees.
  def mutator?("__extended:" <> _), do: true

  def mutator?(name) do
    name in @mutators or RuBEAM.MethodTables.core_bang?(name) or undefined_bang?(name) or
      setter?(name)
  end

  defp setter?(name), do: String.ends_with?(name, "=") and name not in @not_setters

  @bangs :rubeam_defined_bangs

  @doc "Records the `!` names among the program's method names (see mutator?/1)"
  def put_defined(names, readers), do: Process.put(@bangs, MapSet.new(for(n <- names, String.ends_with?(n, "!"), do: n) ++ readers))

  # (the names that end in !, and fresh_value?'s that are readers in the program, picked before)
  def put_defined_bangs(set), do: Process.put(@bangs, set)

  # (before put_defined: every `!` name)
  def undefined_bang?(name),
    do: String.ends_with?(name, "!") and name != "!" and not MapSet.member?(Process.get(@bangs) || MapSet.new(), name)

  @doc "Analyze a list of top-level statements (classes, modules, defs anywhere inside)."
  def analyze(stmts) do
    defs = collect(stmts, [])
    base = with_core(dynamic_mutators(stmts), defs)
    fix(defs, base, base, block_uses(defs, stmts))
  end

  # Methods that exist only once the program boots, compiled from source text,
  # which callers must still treat as changing self: ActiveSupport's
  # `_run_<name>_callbacks` (define_callbacks' module_eval), which run
  # callbacks that update the object
  @dynamic_mutator ~r/\A_run_\w+_callbacks!?\z/

  defp dynamic_mutators(stmts) do
    names = stmts |> call_names(MapSet.new()) |> Enum.filter(&Regex.match?(@dynamic_mutator, &1))
    # (they pass their block to run_callbacks on self, in code the analysis
    # doesn't see: it shares the block too, and so what it passes it on to)
    names = if names != [], do: ["run_callbacks" | names], else: names
    Map.new(names, &{&1, %{self: true, inout: [], blk: true}})
  end

  # A name a core class mutates its receiver with (`push`, `delete`, `map!`)
  # that the program also defines: the program's definitions add to what the
  # core's does, they don't replace it. (`Bag#push(a)` changing only its
  # argument made every `list.push(x)` lose the element.)
  defp with_core(info, defs) do
    for d <- defs, n = d["name"], (n in @mutators and n not in @object_mutators) or match?("__extended:" <> _, n) or RuBEAM.MethodTables.core_bang?(n), reduce: info do
      acc -> Map.update(acc, n, %{self: true, inout: []}, &Map.put(&1, :self, true))
    end
  end

  defp call_names(%{"type" => "call_node", "name" => n} = c, acc), do: c |> children() |> call_names(MapSet.put(acc, n))
  defp call_names(%{"type" => _} = n, acc), do: n |> children() |> call_names(acc)
  defp call_names(list, acc) when is_list(list), do: Enum.reduce(list, acc, &call_names/2)
  defp call_names(_, acc), do: acc

  @doc "Methods compiled later (a runtime module_eval), on top of the program's table."
  def analyze_more(stmts, known) do
    defs = collect(stmts, [])
    known = with_core(known, defs)
    fix(defs, known, known, block_uses(defs, stmts))
  end

  # Operators: equality, arithmetic; hashing and printing are queries: never treated as mutating, even
  # when some class's version happens to touch state (it would make every
  # `a == b` in the program a mutating call)
  @queries ~w(+ - * / % ** | & ^ ~ ! < > <= >= == != eql? equal? hash <=> === =~ inspect to_s to_str nil? is_a? kind_of? instance_of? respond_to?)

  @typing :rubeam_mut_typing
  @owner :rubeam_mut_owner
  @inst_owner :rubeam_mut_inst_owner
  @def :rubeam_mut_def
  @holders :rubeam_mut_holders

  @doc """
  `analyze/1` where some instance variables' classes are known
  (Compiler.IvarTypes): `@x.m(…)` with `@x` a Set changes what Set's `m` changes,
  not what every class's `m` does. `typing` is `%{ivars: %{"@x" => classes},
  resolve: fn class, name -> {:def, def} | :builtin | :unknown end}`.
  Returns `{info, effects}`, effects being each def's own `{self?, inout}`
  (`typed_effect/3` reads them).

  `typing.holders`: the classes whose objects are handles (RuBEAM.Holder). Their
  methods write instance variables outside the value, so none changes its self:
  the caller's handle is as good as before. (`Post#title` counted as changing the
  post, and with it every `title` in the program.) `effects.writers` has those that
  do write: inside them self is one that changes, so each write is carried out.
  """
  def analyze_typed(stmts, typing) do
    Process.put(@holders, typing[:holders])
    defs = owned_defs(stmts, "Object", [])
    base = with_core(dynamic_mutators(stmts), defs)
    uses = block_uses(defs, stmts)
    Process.put(@typing, {typing, %{}})
    scanners = scanners(defs)

    try do
      typed_fix(scanners, base, base, uses, typing, %{})
    after
      stop(scanners)
      Process.delete(@typing)
      Process.delete(@holders)
      Process.delete(@owner)
      Process.delete(@inst_owner)
      Process.delete(@def)
    end
  end

  # each round starts from the effects the last one found for each def, from
  # none: they only grow, as the names do
  # one fixpoint over the names and each def's effects together: a round reads
  # the effects the last one found
  defp typed_fix(defs, info, base, uses, typing, effects) do
    Process.put(@typing, {typing, effects})
    {new, found} = merge_round(scan_all(defs, info, effects), info, base, uses)

    if new == info and found == effects,
      do: {info, effects},
      else: typed_fix(defs, new, base, uses, typing, found)
  end

  # Each round scans every method of the program, and each scan only reads what the
  # last round found: for a big program (Active Record alone: 12,800 methods, several rounds), a process
  # a core scans its part of them, and stays for the next round.
  @scanned_together 2000

  defp scanners(defs) do
    defs = Enum.reject(defs, &(&1["name"] in @queries))
    n = System.schedulers_online()

    if length(defs) < @scanned_together or n == 1 do
      defs
    else
      # (a persistent term: read by all of them, copied for none. `resolve` alone holds the program)
      key = {__MODULE__, make_ref()}
      :persistent_term.put(key, {List.to_tuple(defs), Process.get()})
      last = length(defs) - 1

      # (every n-th: neighbours are of one class, and classes differ in size)
      {:scanners, key, length(defs), for(i <- 0..(n - 1), do: spawn_monitor(fn -> scanner(key, i..last//n) end))}
    end
  end

  defp scanner(key, mine) do
    {defs, dict} = :persistent_term.get(key)
    for {k, v} <- dict, k not in [:"$ancestors", :"$initial_call", :"$callers"], do: Process.put(k, v)
    {typing, _} = Process.get(@typing)
    scan_rounds(defs, typing, mine)
  end

  defp scan_rounds(defs, typing, mine) do
    receive do
      {:scan, from, info, effects} ->
        Process.put(@typing, {typing, effects})
        send(from, {:scanned, self(), for(i <- mine, do: (d = elem(defs, i); {i, summary(d, scan(d, info))}))})
        scan_rounds(defs, typing, mine)

      :stop ->
        :ok
    end
  end

  defp stop({:scanners, key, _, pids}) do
    for {p, m} <- pids, do: (Process.demonitor(m, [:flush]); send(p, :stop))
    :persistent_term.erase(key)
  end

  defp stop(_), do: :ok

  # in the order of the methods, as one process would
  defp scan_all({:scanners, _, _, pids}, info, effects) do
    for {p, _} <- pids, do: send(p, {:scan, self(), info, effects})

    pids
    |> Enum.flat_map(fn {p, m} ->
      receive do
        {:scanned, ^p, found} -> found
        {:DOWN, ^m, _, _, reason} -> exit(reason)
      end
    end)
    |> List.keysort(0)
    |> Enum.map(&elem(&1, 1))
  end

  defp scan_all(defs, info, _), do: Enum.map(defs, &summary(&1, scan(&1, info)))

  # (all that a round needs of a method, not its code)
  defp summary(d, found), do: {d["name"], d["line"], d["__owner"], found}

  # a module's methods are copied into each class including it: each copy is
  # its own def (its ivars may hold other things there)
  def def_key(d), do: def_key(d, d["__owner"])
  def def_key(d, owner), do: {owner, d["line"], d["name"]}

  # defs, each with the class whose code it is (as `collect/2`)
  # (each def's owner: the class around it. "__inst_owner" too when self in the
  # def is surely an instance of that class or of a subclass: a def without a
  # receiver right in the class's body, not in a module, `class << self`, a
  # block (`included do`, `class_eval do`) or another def)
  defp owned_defs(n, o, acc) when is_binary(o), do: owned_defs(n, {o, nil}, acc)
  defp owned_defs(%{"type" => "class_node", "name" => c} = n, _, acc), do: n |> children() |> owned_defs({c, c}, acc)
  defp owned_defs(%{"type" => "def_node", "name" => "initialize"} = d, {o, _}, acc), do: d |> children() |> owned_defs({o, nil}, acc)

  defp owned_defs(%{"type" => "def_node"} = d, {o, inst}, acc) do
    d2 = Map.put(d, "__owner", o)
    d2 = if inst != nil and d["receiver"] == nil, do: Map.put(d2, "__inst_owner", inst), else: d2
    d |> children() |> owned_defs({o, nil}, [d2 | acc])
  end

  defp owned_defs(%{"type" => t} = n, {o, _}, acc) when t in ~w(module_node singleton_class_node block_node lambda_node),
    do: n |> children() |> owned_defs({o, nil}, acc)

  defp owned_defs(%{"type" => _} = n, o, acc), do: n |> children() |> owned_defs(o, acc)
  defp owned_defs(list, o, acc) when is_list(list), do: Enum.reduce(list, acc, &owned_defs(&1, o, &2))
  defp owned_defs(_, _, acc), do: acc

  @doc """
  What a call on a typed ivar changes, `{self?, inout}`, from the methods it can
  reach; nil when the receiver isn't a typed ivar or some class it may hold has
  no method of that name the compiler knows (one defined at run time).
  """
  def typed_effect(call, typing, effects, owner, defk \\ nil)

  def typed_effect(%{"type" => "call_node", "name" => name, "receiver" => r}, typing, effects, owner, defk)
      when typing != nil and owner != nil do
    case recv_type(r, name, typing, owner, defk) do
      %MapSet{} = classes ->
        classes
        |> Enum.reduce_while({false, []}, fn c, {s, io} ->
          case typing.resolve.(c, name) do
            {:def, d, downer} ->
              {s2, io2} = Map.get(effects, def_key(d, downer), {false, []})
              {:cont, {s or s2, Enum.sort(Enum.uniq(io ++ io2))}}

            :builtin ->
              {:cont, {s or mutator?(name) or RuBEAM.Builtins.mutator?(name), io}}

            :unknown ->
              {:halt, nil}
          end
        end)

      _ ->
        nil
    end
  end

  def typed_effect(_, _, _, _, _), do: nil

  defp recv_type(%{"type" => "instance_variable_read_node", "name" => iv}, _, typing, owner, _),
    do: RuBEAM.Compiler.IvarTypes.type_of(typing.ivars, owner, iv)

  defp recv_type(%{"type" => "local_variable_read_node", "name" => p}, _, typing, owner, defk) when defk != nil,
    do: RuBEAM.Compiler.IvarTypes.param_type(typing.ivars, owner, defk, p)

  # self in a core value class's method (`class String; def blank? = empty? || …`).
  # A name no class of the program defines must be the core class's own: a bare
  # `format(…)` is Kernel's, which isn't typed
  defp recv_type(r, name, typing, owner, _) when r == nil or :erlang.map_get("type", r) == "self_node" do
    case RuBEAM.Compiler.IvarTypes.self_type(typing.ivars, owner) do
      %MapSet{} = t ->
        if typing.resolve.(owner, name) != :builtin or RuBEAM.MethodTables.responds?(owner, name) == true, do: t

      # (self in an instance method of one of the program's classes, during
      # the analysis: the class and its subclasses. `tag` in
      # I18n::Locale::Tag::Simple is its attr_reader, not whatever some other
      # class's `tag` does, and its `to_sym` (`= tag`) changes nothing)
      nil ->
        if owner != nil and Map.get(typing, :inst_owner) == owner,
          do: RuBEAM.Compiler.IvarTypes.class_self_type(typing.ivars, owner)
    end
  end

  defp recv_type(%{"type" => "constant_read_node", "name" => c}, _, typing, owner, _),
    do: RuBEAM.Compiler.IvarTypes.const_type(typing.ivars, owner, c)

  defp recv_type(_, _, _, _, _), do: nil

  defp typed_effect(c) do
    case Process.get(@typing) do
      {typing, effects} -> typed_effect(c, Map.put(typing, :inst_owner, Process.get(@inst_owner)), effects, Process.get(@owner), Process.get(@def))
      nil -> nil
    end
  end

  # per instance method: {name, does it use its block, its calls on self that get
  # a block: {name, the block's body, or :own for the method's own block}}
  defp block_uses(defs, stmts) do
    per_def =
      for %{"receiver" => nil, "name" => n} = d <- defs, n not in @queries do
        b = block_param(d)
        # (a holder's method and its block work on one state as it is)
        {n, uses_block?(d["body"], b), if(holder?(d), do: [], else: self_block_calls(d["body"], n, b, []))}
      end

    # and blocks outside any method, which instance_exec may run on an object
    # (`draw { scope(:x) { get "/" } }`)
    [{nil, false, loose_calls(stmts, false, [])} | per_def]
  end

  defp holder?(d), do: (hs = Process.get(@holders)) != nil and MapSet.member?(hs, d["__owner"])

  defp loose_calls(%{"type" => "def_node"}, _, acc), do: acc
  defp loose_calls(%{"type" => t} = n, _, acc) when t in ~w(class_node module_node singleton_class_node), do: n |> children() |> loose_calls(false, acc)
  defp loose_calls(%{"type" => "block_node", "body" => body}, false, acc), do: loose_calls(body, true, acc)

  defp loose_calls(%{"type" => _} = n, in?, acc) do
    acc =
      case in? && self_call_name(n, nil) do
        name when is_binary(name) -> if match?(%{"type" => "block_node"}, n["block"]), do: [{name, n["block"]["body"]} | acc], else: acc
        _ -> acc
      end

    n |> children() |> loose_calls(in?, acc)
  end

  defp loose_calls(list, in?, acc) when is_list(list), do: Enum.reduce(list, acc, &loose_calls(&1, in?, &2))
  defp loose_calls(_, _, acc), do: acc

  def block_param(d), do: get_in(d, ["parameters", "block", "name"])

  def uses_block?(body, b), do: any?(body, &own_block_use?(&1, b))

  @doc "a node that runs (or passes on) the method's own block"
  def own_block_use?(%{"type" => "yield_node"}, _), do: true
  def own_block_use?(%{"type" => t, "block" => nil}, _) when t in ["super_node", "forwarding_super_node"], do: true
  def own_block_use?(%{"block" => %{"type" => "block_argument_node", "expression" => e}}, b), do: e == nil or own_block?(e, b)
  def own_block_use?(%{"type" => "call_node", "receiver" => r, "name" => n}, b) when n in ["call", "()", "yield", "[]"], do: own_block?(r, b)
  def own_block_use?(_, _), do: false

  defp own_block?(%{"type" => "local_variable_read_node", "name" => b}, b) when b != nil, do: true
  defp own_block?(_, _), do: false

  defp self_block_calls(%{"type" => t}, _, _, acc) when t in ~w(def_node class_node module_node singleton_class_node), do: acc

  defp self_block_calls(%{"type" => _} = n, m, b, acc) do
    acc =
      case self_call_name(n, m) do
        nil -> acc
        name ->
          case n["block"] do
            # (a `super` in the block is the method's: named, for mutates_self?)
            %{"type" => "block_node", "body" => body} -> [{name, name_supers(body, m)} | acc]
            _ -> if own_block_use?(n, b), do: [{name, :own} | acc], else: acc
          end
      end

    n |> children() |> Enum.reduce(acc, &self_block_calls(&1, m, b, &2))
  end

  defp self_block_calls(_, _, _, acc), do: acc

  defp name_supers(%{"type" => t} = n, m) when t in ["super_node", "forwarding_super_node"], do: Map.put_new(n, "__super_name", m)
  defp name_supers(%{"type" => t} = n, _m) when t in ~w(def_node class_node module_node singleton_class_node), do: n
  defp name_supers(%{} = n, m), do: Map.new(n, fn {k, v} -> {k, name_supers(v, m)} end)
  defp name_supers(l, m) when is_list(l), do: Enum.map(l, &name_supers(&1, m))
  defp name_supers(x, _m), do: x

  @doc "the method a node calls on self (`super` in method `m`: m), or nil"
  def self_call_name(%{"type" => "call_node", "name" => n, "receiver" => r}, _) when r == nil or :erlang.map_get("type", r) == "self_node", do: n
  def self_call_name(%{"type" => t} = n, m) when t in ["super_node", "forwarding_super_node"], do: n["__super_name"] || m
  def self_call_name(_, _), do: nil

  # names called on self with a block that changes self, and the methods of those
  # names that use their block
  defp share(info, uses) do
    shared? = fn n -> match?(%{blk: true}, info[n]) end

    targets =
      for {n, uses?, calls} <- uses, {name, body} <- calls, not shared?.(name),
          (if body == :own, do: uses? and shared?.(n), else: mutates_self?(body, info) or (shared?.(n) and any?(body, &match?(%{"type" => "yield_node"}, &1)))),
          into: MapSet.new(), do: name

    for {n, true, _} <- uses, MapSet.member?(targets, n), reduce: info do
      acc -> Map.update(acc, n, %{self: true, inout: [], blk: true}, &Map.merge(&1, %{self: true, blk: true}))
    end
  end

  defp fix(defs, info, base, uses) do
    {new, _} = round(defs, info, base, uses)
    if new == info, do: info, else: fix(defs, new, base, uses)
  end

  # the names that mutate, given what `info` says of the calls in them; and what
  # each def does on its own ({self?, inout}, by def_key)
  defp round(defs, info, base, uses),
    do: defs |> Enum.reject(&(&1["name"] in @queries)) |> scan_all(info, nil) |> merge_round(info, base, uses)

  defp merge_round(scanned, info, base, uses) do
    {new, found} =
      Enum.reduce(scanned, {base, %{}}, fn {name, line, owner, {self?, inout, writes?}}, {acc, found} ->
        key = {owner, line, name}

        acc =
          if self? or inout != [] do
            # (a setter may always change its receiver, whatever this one does: with
            # only a `list=` that changes its argument known, `a.b.list = x` on
            # another class's object wasn't stored back)
            self? = self? or setter?(name)
            Map.update(acc, name, %{self: self?, inout: inout}, fn old ->
              Map.merge(old, %{self: old.self or self?, inout: Enum.sort(Enum.uniq(old.inout ++ inout))})
            end)
          else
            acc
          end

        found = if writes? and not self?, do: Map.update(found, :writers, MapSet.new([key]), &MapSet.put(&1, key)), else: found
        {acc, if(self? or inout != [], do: Map.put(found, key, {self?, inout}), else: found)}
      end)

    # (what's shared stays so: each round starts from the base again)
    shared = for {n, %{blk: true}} <- info, reduce: new do
      acc -> Map.update(acc, n, %{self: true, inout: [], blk: true}, &Map.merge(&1, %{self: true, blk: true}))
    end

    {share(shared, uses), found}
  end

  defp collect(%{"type" => "def_node", "name" => "initialize"} = d, acc), do: collect_children(d, acc)
  defp collect(%{"type" => "def_node"} = d, acc), do: collect_children(d, [d | acc])
  defp collect(%{"type" => _} = n, acc), do: collect_children(n, acc)
  defp collect(list, acc) when is_list(list), do: Enum.reduce(list, acc, &collect/2)
  defp collect(_, acc), do: acc
  defp collect_children(n, acc), do: n |> children() |> collect(acc)

  # {does the caller's self change?, inout positions, does the method write its
  # state?} for one def: the first and the last differ in a holder's
  defp scan(d, info) do
    found = scan_def(d, info)

    if dbg = System.get_env("RUBEAM_DEBUG_MUT") do
      {self?, inout, _} = found
      names = String.split(dbg, ",")

      if d["name"] in names and (self? or inout != []),
        do: IO.puts(:stderr, "mutating def #{d["name"]} #{inspect(RuBEAM.Loader.decode_line(d["line"]))} in #{d["__owner"]} self=#{self?} inout=#{inspect(inout)} root=#{inspect(scan_def(d, Map.drop(info, names)))}")
    end

    found
  end

  defp scan_def(d, info) do
    if Map.has_key?(d, "__owner"), do: (Process.put(@owner, d["__owner"]); Process.put(@def, {d["line"], d["name"]}); Process.put(@inst_owner, d["__inst_owner"]))
    req = req_params(d)
    body = d["body"]
    # `super` from a mutating method (`def []=(k, v) = super(k.downcase, v)`)
    # mutates self as the overridden method does
    writes? = mutates_self?(body, info) or ((mutator?(d["name"]) or d["name"] in ["send", "public_send"]) and any?(body, &(&1["type"] in ["super_node", "forwarding_super_node"]))) or
        any?(body, &(&1["type"] == "super_node" and is_binary(&1["__super_name"]) and mutator?(&1["__super_name"])))
    reassigned = writes(body, MapSet.new())

    inout =
      for {p, i} <- Enum.with_index(req),
          not MapSet.member?(reassigned, p),
          mutates_local?(body, p, info),
          do: i

    # (`def m(a, b = 1, h)`: h is the second or the third, by what was given)
    inout = Enum.uniq(inout ++ for({p, at} <- posts(d), not MapSet.member?(reassigned, p), mutates_local?(body, p, info), i <- at, do: i))

    {writes? and not holder?(d), inout, writes?}
  end

  # positional parameters (required, then optional), in call order
  def req_params(%{"parameters" => %{"requireds" => reqs} = ps}) when is_list(reqs),
    do: for(%{"type" => "required_parameter_node", "name" => n} <- reqs, do: n) ++ for(%{"name" => n} <- ps["optionals"] || [], do: n)

  def req_params(_), do: []

  # the parameters after optional ones, each with the positions it can have (after a splat: any, so none)
  defp posts(%{"parameters" => %{"rest" => %{"__posts" => posts, "__open" => false}} = ps}) do
    {nreq, nopt} = {length(ps["requireds"] || []), length(ps["optionals"] || [])}
    for {p, k} <- Enum.with_index(posts), do: {p, Enum.to_list((nreq + k)..(nreq + k + nopt))}
  end

  defp posts(_), do: []

  defp mutates_self?(node, info), do: any?(node, &self_mut_node?(&1, info))

  defp self_mut_node?(%{"type" => t}, _) when t in @ivar_writes, do: true

  defp self_mut_node?(%{"type" => t, "receiver" => %{"type" => "instance_variable_read_node"}}, _) when t in @index_writes,
    do: true

  defp self_mut_node?(%{"type" => "call_node"} = c, info) do
    case typed_effect(c) do
      nil ->
        untyped_self_mut?(c, info)

      # (the receiver changing is self changing only when it's self or its ivar)
      {s, inout} ->
        (s and (c["receiver"] == nil or c["receiver"]["type"] in ["instance_variable_read_node", "self_node"])) or
          Enum.any?(inout, &match?(%{"type" => t} when t in ["instance_variable_read_node", "self_node"], arg_at(c, &1))) or
          (c["name"] in @sends and Enum.any?(args_of(c), &match?(%{"type" => "self_node"}, &1)))
    end
  end

  # `super` in method m: m on self
  # (`initialize` isn't in `info`: it always answers the object. This is a module's, kept under another name)
  defp self_mut_node?(%{"type" => t, "__super_name" => "initialize"}, _) when t in ["super_node", "forwarding_super_node"], do: true

  defp self_mut_node?(%{"type" => t, "__super_name" => m}, info) when t in ["super_node", "forwarding_super_node"],
    do: match?(%{self: true}, info[m])

  defp self_mut_node?(_, _), do: false

  defp untyped_self_mut?(%{"name" => name, "receiver" => r} = c, info) do
    recv_self = r == nil or match?(%{"type" => "self_node"}, r)
    recv_ivar = match?(%{"type" => "instance_variable_read_node"}, r)
    m = Map.get(info, name)

    (recv_ivar and (mutator?(name) or (m != nil and m.self))) or
      (recv_self and m != nil and m.self) or
      # a bare builtin mutator (`store(k, v)`, `clear` in a `Hash` subclass)
      (r == nil and name in @mutators) or
      (r != nil and match?(%{"type" => "self_node"}, r) and mutator?(name)) or
      (m != nil and Enum.any?(m.inout, &match?(%{"type" => t} when t in ["instance_variable_read_node", "self_node"], arg_at(c, &1)))) or
      # `validator.public_send(scope, self)`: the target may update self
      (name in @sends and Enum.any?(args_of(c), &match?(%{"type" => "self_node"}, &1))) or
      # `errors.add(x)`, `@a.list << x`: written back through the reader
      ((mutator?(name) or (m != nil and m.self)) and match?(%{"type" => "call_node"}, r) and
         element_root(r) in [:self, :ivar] and not fresh_value?(r) and not computed_reader?(r))
  end

  # `to_a` in `to_a.any?`, called on self where self's classes are known
  # (analyze_typed), and in each of them a def nothing goes back through
  defp computed_reader?(%{"type" => "call_node", "name" => n, "receiver" => r, "arguments" => nil, "block" => nil})
       when r == nil or :erlang.map_get("type", r) == "self_node" do
    with {typing, _} <- Process.get(@typing),
         %MapSet{} = classes <- recv_type(nil, n, Map.put(typing, :inst_owner, Process.get(@inst_owner)), Process.get(@owner), nil) do
      Enum.all?(classes, fn k ->
        case typing.resolve.(k, n) do
          {:def, d, _} -> not RuBEAM.Compiler.reader_writes_back?(n, d, match?({:def, _, _}, typing.resolve.(k, "__back_" <> n <> "=")))
          _ -> false
        end
      end)
    else
      _ -> false
    end
  end

  defp computed_reader?(_), do: false

  defp mutates_local?(node, p, info), do: any?(node, &local_mut_node?(&1, p, info))

  defp local_mut_node?(%{"type" => t, "receiver" => %{"type" => "local_variable_read_node", "name" => p}}, p, _)
       when t in @index_writes,
       do: true

  defp local_mut_node?(%{"type" => "call_node", "receiver" => r} = c, p, info) do
    case typed_effect(c) do
      nil -> untyped_local_mut?(c, p, info)
      {s, inout} -> (s and match?(%{"type" => "local_variable_read_node", "name" => ^p}, r)) or
                      Enum.any?(inout, &match?(%{"type" => "local_variable_read_node", "name" => ^p}, arg_at(c, &1))) or
                      (c["name"] in @sends and Enum.any?(args_of(c), &match?(%{"type" => "local_variable_read_node", "name" => ^p}, &1)))
    end
  end

  # (an alias of an inherited method: `super` of another name)
  defp local_mut_node?(%{"type" => "super_node", "__super_name" => name} = c, p, info) when is_map_key(info, name),
    do: Enum.any?(:erlang.map_get(name, info).inout, &match?(%{"type" => "local_variable_read_node", "name" => ^p}, arg_at(c, &1)))

  defp local_mut_node?(_, _, _), do: false

  defp untyped_local_mut?(%{"name" => name, "receiver" => r} = c, p, info) do
    m = Map.get(info, name)

    (match?(%{"type" => "local_variable_read_node", "name" => ^p}, r) and (mutator?(name) or (m != nil and m.self))) or
      (m != nil and Enum.any?(m.inout, &match?(%{"type" => "local_variable_read_node", "name" => ^p}, arg_at(c, &1)))) or
      (name in @sends and Enum.any?(args_of(c), &match?(%{"type" => "local_variable_read_node", "name" => ^p}, &1))) or
      # `record.errors.add(x)`: written back through the reader into p
      ((mutator?(name) or (m != nil and m.self)) and match?(%{"type" => "call_node"}, r) and
         element_root(r) == {:local, p} and not fresh_value?(r))
  end

  @doc """
  The variable a reader chain starts from (`record` in `record.errors`):
  {:local, name}, :ivar, :self or :const; nil when it isn't a plain reader chain.
  """
  def reader_root(%{"type" => "local_variable_read_node", "name" => n}), do: {:local, n}
  def reader_root(%{"type" => "instance_variable_read_node"}), do: :ivar
  def reader_root(%{"type" => "self_node"}), do: :self
  def reader_root(nil), do: :self
  # `ActiveSupport.event_reporter.subscribe(s)`: class-level state, back
  # through the class's writer
  def reader_root(%{"type" => t}) when t in ["constant_read_node", "constant_path_node"], do: :const

  def reader_root(%{"type" => "call_node", "name" => r, "arguments" => nil, "block" => nil} = c) do
    if Regex.match?(~r/\A[a-z_][A-Za-z0-9_]*\z/, r), do: element_root(c["receiver"])
  end

  def reader_root(_), do: nil

  # `@parts[i].body << s`: the reader of an element, which goes back with []=
  defp element_root(%{"type" => "call_node", "name" => "[]", "block" => nil, "receiver" => %{} = r, "arguments" => %{"arguments" => [key]}}),
    do: if(plain_key?(key), do: element_root(r))

  defp element_root(r), do: reader_root(r)

  @doc """
  a key that's evaluated again to store an element back: a variable, a literal,
  argument-free calls on one (`attribute.to_sym`, `Process.pid`), or a sum of
  those (`@rows[top + i][x] = true`)
  """
  def plain_key?(%{"type" => t})
      when t in ~w(local_variable_read_node symbol_node string_node integer_node instance_variable_read_node nil_node constant_read_node),
      do: true

  def plain_key?(%{"type" => "call_node", "receiver" => r, "arguments" => nil, "block" => nil}) when r != nil, do: plain_key?(r)

  def plain_key?(%{"type" => "call_node", "name" => op, "receiver" => r, "arguments" => %{"arguments" => [x]}, "block" => nil})
      when op in ~w(+ - * / %) and r != nil,
      do: plain_key?(r) and plain_key?(x)

  def plain_key?(_), do: false

  defp args_of(%{"arguments" => %{"arguments" => [_ | args]}}), do: args
  defp args_of(_), do: []

  def arg_at(%{"arguments" => %{"arguments" => args}}, i) when is_list(args), do: Enum.at(args, i)
  def arg_at(_, _), do: nil

  # `p ||= default` only rebinds when the caller passed nil: p can still be inout
  @doc "the locals a method body assigns (`p ||= x` aside), not looking into nested definitions"
  def reassigned(body), do: writes(body, MapSet.new())

  defp writes(%{"type" => "local_variable_or_write_node"} = node, acc), do: writes_children(node, acc)
  # (nor does a default that the body evaluates: `p = default if __rubeam_undef?(p)`, see Desugar)
  defp writes(%{"type" => "if_node", "predicate" => %{"name" => "__rubeam_undef?", "arguments" => %{"arguments" => [%{"name" => p}]}},
                "statements" => %{"body" => [%{"type" => "local_variable_write_node", "name" => p, "value" => v}]}}, acc), do: writes(v, acc)

  # (a parameter taking its value, see Desugar.posts)
  defp writes(%{"type" => "local_variable_write_node", "__post" => true}, acc), do: acc
  defp writes(%{"type" => t, "name" => n} = node, acc) when t in @local_writes, do: writes_children(node, MapSet.put(acc, n))
  defp writes(%{"type" => t}, acc) when t in ~w(def_node class_node module_node), do: acc
  defp writes(%{"type" => _} = node, acc), do: writes_children(node, acc)
  defp writes(list, acc) when is_list(list), do: Enum.reduce(list, acc, &writes/2)
  defp writes(_, acc), do: acc
  defp writes_children(node, acc), do: node |> children() |> writes(acc)

  # walk a method body, not descending into nested definitions
  defp any?(%{"type" => t}, _) when t in ~w(def_node class_node module_node singleton_class_node), do: false
  defp any?(%{"type" => _} = n, f), do: f.(n) or Enum.any?(children(n), &any?(&1, f))
  defp any?(list, f) when is_list(list), do: Enum.any?(list, &any?(&1, f))
  defp any?(_, _), do: false

  # what adds to its receiver and returns it (Array, String and Set, and by convention others)
  @adds ~w(<< push append concat add prepend unshift insert)

  def adds, do: @adds

  @doc "Is n one call of a chain of them, `x << a << b`?"
  def adds?(%{"name" => m, "block" => nil, "receiver" => %{"type" => "call_node", "name" => m2, "block" => nil, "receiver" => r}}),
    do: m in @adds and m2 in @adds and r != nil

  def adds?(_), do: false

  @doc "What the chain starts at: `x.items` in `x.items << a << b`"
  def added_to(%{"type" => "call_node", "name" => m, "block" => nil, "receiver" => r}) when m in @adds and r != nil, do: added_to(r)
  def added_to(n), do: n

  @doc """
  `x.items << a << b` -> `r = x.items << a; r = r is x.items ? x.items << b : r << b`, for a variable,
  a constant, an element or an attribute. Each call is one of its own, which writes back what it changed; with value
  semantics the second would add to a temporary. Not every `<<` returns its receiver: an Integer's and a
  Proc's return another value, and the next call is made on that. When it's something x.items keeps
  (`def <<(x) = @list << x`), what's added to it would be lost, which raises (RT.adds_kept!). nil when the chain
  starts elsewhere.

  Whether r is x.items (the node `__adds_on`) is asked before the next argument is computed: that may change x.items,
  and the add is made on what it is then. (`x.items << 1 << (x.items = []; 2)` gives it another: the add is on r.)
  """
  def chain_of_adds(n, attr? \\ fn _ -> false end) do
    from = added_to(n)

    with true <- adds?(n), true <- place?(from, attr?), {to, writes} <- settle(from) do
      l = n["line"]
      r = "__ad#{RuBEAM.Fresh.id(l)}"
      [first | rest] = calls(n, [])

      nexts =
        if variable?(to) and not Enum.any?(rest, &mentions?(&1["arguments"], to["name"])),
          do: Enum.flat_map(rest, &next_on_variable(&1, to, r, l)),
          else: rest |> Enum.with_index() |> Enum.flat_map(fn {c, i} -> next_on_place(c, to, r, i, given?(c["arguments"], bare(from)), l) end)

      stmts = writes ++ [write(r, %{first | "receiver" => to}, l)] ++ nexts ++ [read(r, l)]
      %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "body" => stmts, "line" => l}}
    else
      _ -> nil
    end
  end

  # `on = r is x; t = on ? x : r; q = t << b; on ? x = t : kept!(…); r = q`: one call, so that a long chain stays small
  defp next_on_variable(c, to, r, l) do
    {on, t, q} = {r <> "s", r <> "t", r <> "q"}
    set = %{"type" => String.replace(to["type"], "_read_", "_write_"), "name" => to["name"], "value" => read(t, l), "line" => l}

    [
      write(on, adds_on(r, to, l), l),
      choose(on, write(t, to, l), write(t, read(r, l), l), l),
      write(q, %{c | "receiver" => read(t, l)}, l),
      choose(on, set, kept(r, t, to, c, l), l),
      write(r, read(q, l), l)
    ]
  end

  # `on = r is x.items; a = b; if on && x.items is still there; r = x.items << a; else t = r; q = t << a; kept!(…); r = q; end`
  # (`h[:k] << 1 << h.delete(:k).size`: r is on its own by then, as in Ruby)
  defp next_on_place(c, to, r, i, given?, l) do
    {on, t, q} = {r <> "s", r <> "t", r <> "q"}
    {c, args} = arguments_first(c, r <> "a#{i}", l)
    alone = &([write(t, read(r, l), l), write(q, %{c | "receiver" => read(t, l)}, l)] ++ &1 ++ [write(r, read(q, l), l)])
    kept = kept(r, t, to, c, l)
    add = write(r, %{c | "receiver" => to}, l)

    cond do
      given? ->
        args ++ alone.([])

      args == [] ->
        [write(on, adds_on(r, to, l), l), choose(on, add, alone.([kept]), l)]

      true ->
        still = %{"type" => "and_node", "line" => l, "left" => read(on, l), "right" => Map.put(adds_on(r, to, l), "after", true)}
        [write(on, adds_on(r, to, l), l)] ++ args ++ [write(on <> "s", still, l), choose(on <> "s", add, alone.([choose(on, nil, kept, l)]), l)]
    end
  end

  # is x given another value in an argument? (`x.items = v`, `h[:k] = v`)
  defp given?(%{"type" => t} = n, to) do
    here =
      case to do
        %{"type" => "call_node", "name" => "[]"} -> t == "call_node" and n["name"] == "[]=" and bare(n["receiver"]) == to["receiver"] and hd(n["arguments"]["arguments"]) |> bare() == hd(to["arguments"]["arguments"])
        %{"type" => "call_node", "name" => a} -> t == "call_node" and n["name"] == a <> "=" and bare(n["receiver"]) == to["receiver"]
        %{"name" => name} -> String.ends_with?(t, "_write_node") and n["name"] == name and t not in ["call_or_write_node", "call_and_write_node", "call_operator_write_node"]
      end

    here or Enum.any?(Map.values(n), &given?(&1, to))
  end

  defp given?(l, to) when is_list(l), do: Enum.any?(l, &given?(&1, to))
  defp given?(_, _), do: false

  # without what says where it stands, to compare
  defp bare(%{} = n), do: for({k, v} <- n, k not in ["line", "depth", "location"], into: %{}, do: {k, bare(v)})
  defp bare(l) when is_list(l), do: Enum.map(l, &bare/1)
  defp bare(x), do: x

  defp choose(on, yes, no, l) do
    %{"type" => "if_node", "line" => l, "predicate" => on && read(on, l), "statements" => body(yes, l),
      "subsequent" => no && %{"type" => "else_node", "line" => l, "statements" => body(no, l)}}
  end

  defp read(name, l), do: %{"type" => "local_variable_read_node", "name" => name, "line" => l}
  defp write(name, value, l), do: %{"type" => "local_variable_write_node", "name" => name, "value" => value, "line" => l}
  defp body(nil, l), do: body(%{"type" => "nil_node", "line" => l}, l)
  defp body(st, l), do: %{"type" => "statements_node", "body" => List.wrap(st), "line" => l}
  defp adds_on(r, to, l), do: %{"type" => "__adds_on", "value" => read(r, l), "place" => to, "line" => l}
  defp kept(r, t, to, c, l), do: %{"type" => "__adds_kept", "value" => read(r, l), "changed" => read(t, l), "place" => to, "name" => c["name"], "line" => l}

  @constant ~w(integer_node float_node string_node symbol_node nil_node true_node false_node self_node)
  @plain @constant ++ ~w(local_variable_read_node instance_variable_read_node constant_read_node constant_path_node)

  @doc """
  The call with its arguments read from variables, and the variables' writes, when one of them isn't plain. Those before
  it are read first, too (`push(@n, next_id)`, where next_id changes @n); a literal stays where it is.
  """
  def arguments_first(%{"arguments" => %{"arguments" => args} = all} = c, name, l) do
    last = args |> Enum.with_index() |> Enum.reduce(-1, fn {a, i}, last -> if(plain_argument?(a), do: last, else: i) end)

    {args, writes} =
      args
      |> Enum.with_index()
      |> Enum.map_reduce([], fn
        {%{"type" => t} = a, i}, ws when i > last or t in @constant or t in ~w(keyword_hash_node block_argument_node) -> {a, ws}
        {%{"type" => "splat_node", "expression" => %{} = e} = a, i}, ws -> {%{a | "expression" => read("#{name}_#{i}", l)}, ws ++ [write("#{name}_#{i}", e, l)]}
        {a, i}, ws -> {read("#{name}_#{i}", l), ws ++ [write("#{name}_#{i}", a, l)]}
      end)

    {%{c | "arguments" => %{all | "arguments" => args}}, writes}
  end

  def arguments_first(c, _, _), do: {c, []}

  defp plain_argument?(%{"type" => "splat_node", "expression" => %{"type" => t}}), do: t in @plain
  defp plain_argument?(%{"type" => t}), do: t in @plain or t in ~w(keyword_hash_node block_argument_node)

  defp variable?(%{"type" => t}), do: t in ~w(local_variable_read_node instance_variable_read_node)

  # (a method of self may change an instance variable, too, as may one that is given self)
  defp mentions?(%{"name" => name}, name), do: true
  defp mentions?(%{"type" => t}, "@" <> _) when t in ~w(self_node super_node forwarding_super_node yield_node), do: true
  defp mentions?(%{"type" => "call_node", "receiver" => r}, "@" <> _) when r == nil, do: true
  defp mentions?(%{} = n, name), do: Enum.any?(Map.values(n), &mentions?(&1, name))
  defp mentions?(l, name) when is_list(l), do: Enum.any?(l, &mentions?(&1, name))
  defp mentions?(_, _), do: false

  defp calls(%{"type" => "call_node", "name" => m, "block" => nil, "receiver" => r} = n, acc) when m in @adds and r != nil,
    do: calls(r, [Map.drop(n, ["__plain_chain", "__attr_chained", "__chained"]) | acc])

  defp calls(_, acc), do: acc

  @doc "Can n be read again, with its indexes settled?"
  def place?(%{"type" => t}, _) when t in ~w(local_variable_read_node instance_variable_read_node class_variable_read_node constant_read_node), do: true
  # (`Registry::ALL`; not `x.class::ALL`, which would be computed twice)
  def place?(%{"type" => "constant_path_node", "parent" => p}, attr?), do: p == nil or (p["type"] in ~w(constant_read_node constant_path_node) and place?(p, attr?))
  def place?(%{"type" => "call_node", "name" => "[]", "receiver" => %{} = r} = n, attr?), do: element?(n) and place?(r, attr?)
  # (Thread.current[:k])
  def place?(%{"type" => "call_node", "name" => "__tl_get", "arguments" => %{"arguments" => [%{"type" => t}]}}, _), do: t in ~w(symbol_node string_node)
  def place?(%{"type" => "call_node"} = n, attr?), do: attr?.(n)
  def place?(_, _), do: false

  # (not `list[0..2]` or `list[0, 2]`, a new list)
  defp element?(%{"arguments" => %{"arguments" => [%{"type" => t}]}}), do: t not in ~w(range_node splat_node keyword_hash_node)
  defp element?(_), do: false

  @doc "`@@h[key] << a` for a class variable: the key, then the arguments, before `@@h` is read"
  def in_turn(n, name, l) do
    case arguments_first(n, name, l) do
      {n, []} ->
        {n, []}

      {%{"receiver" => r} = n, writes} ->
        {r, keys} = settle(r)
        {%{n | "receiver" => r}, keys ++ writes}
    end
  end

  # {the place, with what its indexes are read from variables, their writes}: it's read more than once
  defp settle(%{"type" => "call_node", "name" => "[]", "receiver" => r, "arguments" => args} = n) do
    {r, before} = settle(r)

    {as, writes} =
      Enum.map_reduce(args["arguments"], [], fn
        %{"type" => t} = a, ws when t in ~w(symbol_node integer_node string_node) ->
          {a, ws}

        a, ws ->
          name = "__ax#{RuBEAM.Fresh.id(n["line"])}"
          {%{"type" => "local_variable_read_node", "name" => name, "line" => n["line"]},
           ws ++ [%{"type" => "local_variable_write_node", "name" => name, "value" => a, "line" => n["line"]}]}
      end)

    {%{n | "receiver" => r, "arguments" => %{args | "arguments" => as}}, before ++ writes}
  end

  defp settle(%{"type" => "call_node", "receiver" => %{} = r} = n) do
    {r, writes} = settle(r)
    {%{n | "receiver" => r}, writes}
  end

  defp settle(n), do: {n, []}

  @doc """
  `h[k] << x` / `@grid[i][j] = v` / `@items[i].incr`: mutation through an index
  expression is `t = h[k]; t << x; h[k] = t` (the container is rebound in turn).
  Returns the rewritten node, or nil when `n` isn't such a call.
  """
  def index_chain(%{"type" => "call_node", "name" => name, "receiver" => %{"type" => "call_node", "name" => "[]"} = r} = n) do
    m = lookup(name)

    if (mutator?(name) or (m != nil and m.self)) and root(r) != nil and plain_args?(r) do
      l = n["line"]
      u = RuBEAM.Fresh.id(l)
      idx = Enum.with_index(r["arguments"]["arguments"], fn a, j -> {"__ix#{u}_#{j}", a} end)
      {t, res} = {"__it#{u}", "__ir#{u}"}
      w = fn name, val -> %{"type" => "local_variable_write_node", "name" => name, "value" => val, "line" => l} end
      rd = fn name -> %{"type" => "local_variable_read_node", "name" => name, "line" => l} end
      args = fn list -> %{"type" => "arguments_node", "arguments" => list, "line" => l} end
      call = fn recv, nm, list -> %{"type" => "call_node", "receiver" => recv, "name" => nm, "arguments" => args.(list), "block" => nil, "line" => l} end
      ixs = Enum.map(idx, fn {nm, _} -> rd.(nm) end)

      orig = "__io#{u}"
      same = call.(rd.(t), "equal?", [rd.(orig)])

      # written back only when the element changed: a by-name guess (`to_i`
      # mutates in some class) mustn't write into a MatchData/frozen value
      back = %{
        "type" => "unless_node",
        "line" => l,
        "predicate" => if(slice = slice?(r["receiver"], Enum.map(idx, &elem(&1, 1)), ixs, l), do: %{"type" => "or_node", "left" => same, "right" => slice, "line" => l}, else: same),
        "statements" => %{"type" => "statements_node", "line" => l, "body" => [call.(r["receiver"], "[]=", ixs ++ [rd.(t)])]},
        "else_clause" => nil
      }

      stmts =
        Enum.map(idx, fn {nm, a} -> w.(nm, a) end) ++
          [
            w.(t, call.(r["receiver"], "[]", ixs)),
            w.(orig, rd.(t)),
            w.(res, %{n | "receiver" => rd.(t)}),
            back,
            rd.(res)
          ]

      %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "body" => stmts, "line" => l}}
    end
  end

  def index_chain(_), do: nil

  # `list[0, 2]`, `list[0..2]` and any part of a String are new values, which aren't written back.
  # nil when it can't be one of them: `h[:k]`
  defp slice?(_, [%{"type" => "symbol_node"}], _, _), do: nil

  defp slice?(container, idx, ixs, l) do
    is = fn n, class ->
      %{"type" => "call_node", "receiver" => n, "name" => "is_a?", "block" => nil, "line" => l,
        "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [%{"type" => "constant_path_node", "parent" => nil, "name" => class, "line" => l}]}}
    end

    join = fn t, a, b -> %{"type" => t, "left" => a, "right" => b, "line" => l} end
    string = is.(container, "String")

    case {idx, ixs} do
      {[%{"type" => t}], _} when t in ~w(integer_node string_node) -> string
      {[_], [ix]} -> join.("or_node", string, join.("and_node", is.(ix, "Range"), is.(container, "Array")))
      _ -> join.("or_node", string, is.(container, "Array"))
    end
  end

  defp plain_args?(%{"arguments" => %{"arguments" => [_ | _] = a}}), do: Enum.all?(a, &(&1["type"] not in ["splat_node", "keyword_hash_node"]))
  defp plain_args?(_), do: false

  # methods whose result is a new value no one else holds
  @fresh ~w(keys values to_a entries map collect flat_map select filter reject sort sort_by min_by max_by uniq compact
            flatten reverse dup clone split chars bytes lines codepoints grapheme_clusters + - * & | zip each_slice
            each_cons group_by partition take drop take_while drop_while sample shuffle rotate
            transform_values transform_keys slice except merge invert to_s to_str inspect join downcase upcase
            capitalize swapcase strip lstrip rstrip gsub sub tr squeeze chomp chop center ljust rjust format sprintf)

  @with_arguments ~w(first last sub gsub tr slice except merge)

  @doc "Does the expression produce a fresh value (a call returning a new array/hash/string)?"
  # (`rows.first << x` changes the element, `rows.first(2) << x` a new array;
  # `part.sub`, with no arguments, is no String#sub)
  # (`Hash.new(0).compare_by_identity`)
  def fresh_value?(%{"type" => "parentheses_node", "body" => %{"body" => [e]}}), do: fresh_value?(e)
  # (`cart.entries << x`, where a class of the program has a reader of that name: what the object holds)
  def fresh_value?(n), do: new_value?(n) and not held_reader?(n)

  @doc "the same, whatever readers the program's classes have: for the interpreter, which writes nothing back through one"
  def new_value?(%{"type" => "call_node", "name" => "new", "receiver" => %{"type" => "constant_read_node", "name" => c}}) when c in ["Hash", "Array", "String"], do: true
  def new_value?(%{"type" => "call_node", "name" => n, "receiver" => r, "arguments" => args}) when r != nil and n in @with_arguments, do: args != nil
  def new_value?(%{"type" => "call_node", "name" => n, "receiver" => r}) when r != nil, do: n in @fresh
  def new_value?(%{"type" => "parentheses_node", "body" => %{"body" => [e]}}), do: new_value?(e)
  def new_value?(_), do: false

  defp held_reader?(%{"type" => "call_node", "name" => n, "arguments" => nil, "block" => nil} = c) when n not in @with_arguments, do: reader?(n) and reader_root(c) != nil
  defp held_reader?(_), do: false

  # (not a conversion or a copy: an object's `to_s` may give an ivar, but `x.to_s` is everywhere. Nor those that are only
  # a core method's with arguments: without, they're a reader of the program's like any other)
  for n <- @fresh -- (~w(to_s to_str inspect dup clone join) ++ @with_arguments), n =~ ~r/^[a-z]/, do: def(fresh_name?(unquote(n)), do: true)
  def fresh_name?(_), do: false

  defp reader?(n), do: MapSet.member?(Process.get(@bangs) || MapSet.new(), n)

  @doc "Variable at the root of an index chain (`@a` in `@a[i][j]`), or nil."
  def root(%{"type" => t} = n) when t in ["local_variable_read_node", "instance_variable_read_node"], do: n
  def root(%{"type" => "call_node", "name" => "[]", "receiver" => r}) when r != nil, do: root(r)
  def root(_), do: nil

  defp children(%{} = node) do
    Enum.flat_map(node, fn
      {_k, %{"type" => _} = c} -> [c]
      {_k, list} when is_list(list) -> Enum.filter(list, &match?(%{"type" => _}, &1))
      _ -> []
    end)
  end
end
