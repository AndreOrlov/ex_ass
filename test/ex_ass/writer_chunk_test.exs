defmodule ExAss.WriterChunkTest do
  use ExUnit.Case, async: true
  alias ExAss.{Event, Script, Writer}

  @fmt Script.canonical_events_format()

  defp chunk(e, fmt \\ @fmt), do: e |> Writer.event_to_chunk(fmt) |> IO.iodata_to_binary()

  test "chunk: ReadOrder,Layer + the format tail from the 4th name; no timecodes" do
    e = %Event{read_order: 7, layer: 2, style: "Broadcast", text: "Привет, эфир"}
    assert chunk(e) == "7,2,Broadcast,,0,0,0,,Привет, эфир"
  end

  test "read_order: nil — ArgumentError (assigned by the caller)" do
    assert_raise ArgumentError, ~r/read_order/, fn -> chunk(%Event{}) end
  end

  test "a format with Marked in the first field is allowed" do
    fmt = [
      "Marked",
      "Start",
      "End",
      "Style",
      "Name",
      "MarginL",
      "MarginR",
      "MarginV",
      "Effect",
      "Text"
    ]

    assert chunk(%Event{read_order: 1, text: "t"}, fmt) == "1,0,Default,,0,0,0,,t"
  end

  test "a format whose first three names are not {Layer|Marked, Start, End} — ArgumentError" do
    bad = ["Style", "Layer", "Start", "End", "Text"]
    assert_raise ArgumentError, ~r/chunk/, fn -> chunk(%Event{read_order: 1}, bad) end
  end

  # B6: the live-feed path is the injection sink the original finding is
  # about — text built from untrusted operator input must not be able to
  # smuggle a fake record via a raw CR/LF.
  test "B6: raw CR/LF in Text/Name is neutralized to \\N in a chunk" do
    e = %Event{
      read_order: 1,
      name: "x\r\ny",
      text: "line1\nDialogue: 0,0:00:00.00,9:00:00.00,Evil,,0,0,0,,PWNED"
    }

    out = chunk(e)

    refute out =~ "\r"
    refute out =~ "\n"
    assert out =~ "line1\\NDialogue:"
  end
end
