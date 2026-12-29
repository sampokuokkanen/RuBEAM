defmodule RuBEAM.KeptTest do
  use ExUnit.Case
  import ExUnit.CaptureIO
  alias RuBEAM.Kept

  @source """
  require "rubeam/holder"
  require "concurrent/map"
  class Row
    include RuBEAM::Holder
    include RuBEAM::Kept
    attr_accessor :a, :other
    def initialize(a) = @a = a
  end
  class Job
    include RuBEAM::Holder
    attr_accessor :a
    def initialize(a) = @a = a
  end
  class Table
    class << self; attr_accessor :row, :rows, :job; end
  end
  def t = p(Thread.new { begin; yield; rescue NotImplementedError => e; e.message[/another thread|every thread/]; end }.value)
  t { Table.row = Row.new(1); Table.row.other = Row.new(2); nil }
  t { Table.row = Row.new(1); nil }
  Table.row.other = Row.new(2)
  Table.row.a += 10
  Table.row.other.a += 10
  t { [Table.row.a, Table.row.other.a] }
  t { Table.row.a = 3 }
  t { Table.rows = [Table.row, Row.new(3)]; Table.row = Row.new(4); nil }
  t { [Table.rows.map(&:a), Table.rows[0].other.a, Table.row.a] }
  t { Table.job = Job.new(5); nil }
  t { Table.job.a }
  Table.rows = Table.rows.take(1)
  Table.row = nil
  KEYS = Concurrent::Map.new
  t { KEYS[Row.new(6)] = 1 }
  t { KEYS.keys.map(&:a) }
  t { [Table.rows.map(&:a), Table.rows[0].other.a] }
  """

  defp kept, do: for({{:rubeam_holder, id}, %{__kept__: _}} <- :persistent_term.get(), do: id)

  # (what a class replaced and nothing else keeps goes; what another refers to stays)
  test "an object a class keeps is read by every process, and is freed once nothing keeps it" do
    before = kept()
    file = Path.join(System.tmp_dir!(), "kept_#{System.unique_integer([:positive])}.rb")
    File.write!(file, @source)
    on_exit(fn -> File.rm(file) end)
    out = capture_io(fn -> RuBEAM.CLI.run_file(file, %{mode: :compile, load_path: []}) end)

    assert out == """
           "every thread"
           nil
           [11, 12]
           "every thread"
           nil
           [[11, 3], 12, 4]
           nil
           "another thread"
           1
           [6]
           [[11], 12]
           """

    mine = kept() -- before
    assert length(mine) == 6
    gone = Kept.nobodys() -- before
    assert length(gone) == 3
    Kept.free(mine)
    assert Enum.sort(kept() -- before) == Enum.sort(mine -- gone)
    for id <- gone, do: assert(:persistent_term.get({:rubeam_holder, id}, nil) == nil)
  end
end
