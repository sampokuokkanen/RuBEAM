defmodule Corundum.Native.View do
  require Corundum.PD, as: PD
  @moduledoc """
  Output of compiled ERB templates (Corundum.Views): the output buffer's
  content is iodata, kept as the `@raw_buffer` of an ActionView::OutputBuffer
  (a Corundum::Holder, so every copy of the buffer is the same one). Appending
  nests the old content in a new two-element list (a proper list: Ruby code
  may hold it), and the page is joined once, when it's read as a string.
  """
  alias Corundum.Obj

  @raw :"@raw_buffer"

  @doc "template text, as is"
  def text(%Obj{ivars: %{__holder__: id}}, bin) do
    k = {:corundum_holder, id}
    st = PD.get(k)
    PD.put(k, %{st | @raw => [st[@raw], bin]})
    nil
  end

  @doc """
  `<%= v %>`: v escaped unless it's html safe; true when written. An object
  whose to_s is its own (anything but strings, numbers, symbols, nil and
  booleans) is left to the buffer's `<<`: false.
  """
  def out(_buf, nil), do: true
  def out(buf, v) when is_binary(v), do: put(buf, escape(v))
  def out(buf, v) when is_integer(v), do: put(buf, Integer.to_string(v))
  def out(buf, {:sym, s}), do: put(buf, escape(s))
  def out(buf, true), do: put(buf, "true")
  def out(buf, false), do: put(buf, "false")
  def out(buf, %Obj{class: "ActiveSupport::SafeBuffer", ivars: %{__value__: v} = iv}) when is_binary(v) and not is_map_key(iv, :"@html_unsafe"), do: put(buf, v)

  # another buffer (`<%= capture { } %>` returning one): its content as it is
  def out(buf, %Obj{class: "ActionView::OutputBuffer", ivars: %{__holder__: id}}), do: put(buf, PD.get({:corundum_holder, id})[@raw])
  def out(_buf, _), do: false

  defp put(%Obj{ivars: %{__holder__: id}}, io) do
    k = {:corundum_holder, id}
    st = PD.get(k)
    PD.put(k, %{st | @raw => [st[@raw], io]})
    true
  end

  @doc "a buffer's content as one string"
  def join(io) when is_binary(io), do: io
  def join(io), do: IO.iodata_to_binary(io)

  @doc "is the content empty"
  def empty(io), do: IO.iodata_length(io) == 0

  @doc "a string with & < > \" ' escaped (ERB::Util.html_escape)"
  def escape(s) when is_binary(s) do
    case :binary.match(s, ["&", "<", ">", "\"", "'"]) do
      :nomatch -> s
      _ -> IO.iodata_to_binary(for <<c <- s>>, do: esc(c))
    end
  end

  @doc """
  Whether an attribute or tag name is plainly safe: ASCII letters, `@ : _`
  first, then also digits, `-` and `.` (the ASCII part of ERB::Util's
  SAFE_XML_TAG_NAME_REGEXP). false sends anything else to the regexp.
  """
  def xml_name_safe(<<c, rest::binary>>) when c in ?a..?z or c in ?A..?Z or c in [?@, ?:, ?_], do: xml_follow(rest)
  def xml_name_safe(_), do: false

  defp xml_follow(<<c, rest::binary>>) when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?@, ?:, ?_, ?-, ?.], do: xml_follow(rest)
  defp xml_follow(<<>>), do: true
  defp xml_follow(_), do: false

  @doc "CGI.escapeHTML of a string or a String subclass's value (a SafeBuffer); nil for anything else"
  def escape_html(s) when is_binary(s), do: escape(s)
  def escape_html(%Corundum.Obj{ivars: %{__value__: s}}) when is_binary(s), do: escape(s)
  def escape_html(_), do: nil

  defp esc(?&), do: "&amp;"
  defp esc(?<), do: "&lt;"
  defp esc(?>), do: "&gt;"
  defp esc(?"), do: "&quot;"
  defp esc(?'), do: "&#39;"
  defp esc(c), do: c
end
