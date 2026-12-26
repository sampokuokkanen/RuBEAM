defmodule RuBEAM.VipsTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureIO

  # (Debian: libvips-tools; macOS: brew install vips)
  @moduletag skip: if(System.find_executable("vipsheader") == nil, do: "libvips' tools aren't installed")

  test "images are resized, converted and refused as the ruby-vips gem does it" do
    out = capture_io(fn -> RuBEAM.CLI.run_file("test/vips/images.rb", %{mode: :compile, load_path: []}) end)
    assert out == File.read!("test/vips/images.out")
  end
end
