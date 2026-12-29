defmodule RuBEAM.HolderThreadTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  @source """
  require "rubeam/holder"
  class Box
    include RuBEAM::Holder
    attr_accessor :a
    def initialize(a) = @a = a
    def unset = @never
    def keep(x) = @a = x
  end
  box = Box.new([1])
  tries = [
    -> { box.a }, -> { box.unset }, -> { box.a = 2 }, -> { box.keep(3) }, -> { box.dup.a },
    -> { box.instance_variable_get(:@a) }, -> { [box].size }, -> { box == box }, -> { Box.new(4).a },
    -> { Marshal.dump([box]) }
  ]
  tries.each do |t|
    puts Thread.new {
      begin
        t.call.inspect
      rescue NotImplementedError => e
        e.message[/can't .* that another thread made/]
      end
    }.value
  end
  p box.a, box.unset
  Thread.new(box.a) { |a| p a }.join
  """

  # (nil was the answer for each, and a change was lost)
  test "an object another thread made says so when it's used" do
    file = Path.join(System.tmp_dir!(), "holder_thread_#{System.unique_integer([:positive])}.rb")
    File.write!(file, @source)
    on_exit(fn -> File.rm(file) end)
    out = capture_io(fn -> RuBEAM.CLI.run_file(file, %{mode: :compile, load_path: []}) end)

    assert out == """
           can't read @a of an object that another thread made
           can't read @never of an object that another thread made
           can't use an object that another thread made
           can't use an object that another thread made
           can't use an object that another thread made
           can't read @a of an object that another thread made
           1
           true
           4
           can't use an object that another thread made
           [1]
           nil
           [1]
           """
  end
end
