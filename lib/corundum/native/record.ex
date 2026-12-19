defmodule Corundum.Native.Record do
  @moduledoc """
  Records built from query results (`instantiate_instance_of`, the patch in
  shims/patches/active_record/persistence.after.rb). A record a query loads
  differs from any other of its class only in `@attributes`: everything
  `init_with_attributes` sets besides (`init_internals` of Core and of each
  module Base includes) comes from the class. So the first record of a class is
  built by Rails, its state is kept as the class's template, and the others are
  that template with their own attributes: one map write instead of eleven
  `init_internals` levels and two callback runs.

  The template is kept with a key the patch computes from what the state
  depends on (the primary key, strict loading); a different key makes a new
  template. It's shared by every process (`persistent_term`: written once per
  class, read without copying).
  """
  alias Corundum.{Holder, Obj}

  @doc "keeps `record`'s state as its class's template for `key`; returns the record"
  def keep(%Obj{class: c, ivars: %{__holder__: _} = iv} = record, key) do
    st = Map.delete(Holder.state(iv), :"@attributes")
    # (only plain values: the template is copied into other records, and read
    # by every process)
    if Corundum.Native.Memo.plain?(st), do: :persistent_term.put({__MODULE__, c}, {key, record, st})
    record
  end

  def keep(record, _key), do: record

  @doc "a record of class c with `attributes`, from its template for `key`; nil when there's none (or it was made for another key)"
  def build({:class, c}, key, attributes) do
    case :persistent_term.get({__MODULE__, c}, nil) do
      {^key, proto, st} -> %{proto | ivars: Holder.new(Map.put(st, :"@attributes", attributes))}
      _ -> nil
    end
  end
end
