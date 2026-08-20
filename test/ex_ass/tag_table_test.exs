defmodule ExAss.TagTableTest do
  use ExUnit.Case, async: true
  alias ExAss.Tag
  alias ExAss.Tags.Table

  test "longest-prefix: frx-like traps from the spec" do
    assert {{:fscx, "fscx", _}, "120"} = Table.match("fscx120")
    assert {{:fs, "fs", _}, "20"} = Table.match("fs20")
    assert {{:"1c", "1c", _}, "&HFF&"} = Table.match("1c&HFF&")
    assert {{:c, "c", _}, "&HFF&"} = Table.match("c&HFF&")
    assert Table.match("zzz9") == :unknown
  end

  test "render: raw wins; new/2 renders from name/args" do
    assert IO.iodata_to_binary(Tag.render(%Tag{name: :pos, args: [1, 2], raw: "\\pos( 1 , 2 )"})) ==
             "\\pos( 1 , 2 )"

    assert IO.iodata_to_binary(Tag.render(Tag.new(:pos, [320, 50]))) == "\\pos(320,50)"
    assert IO.iodata_to_binary(Tag.render(Tag.new(:b, [1]))) == "\\b1"
  end
end
