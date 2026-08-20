defmodule ExAss.Oracle.FileModeTest do
  use ExUnit.Case
  @moduletag :oracle
  alias ExAss.{Event, Oracle, Script, Style}

  setup_all do
    Oracle.ensure!()
    :ok
  end

  defp roundtrip(script), do: Oracle.dump_file(ExAss.to_string(script))

  test "the default document is read by libass: track_type ASS, our PlayRes, not 384x288" do
    d =
      roundtrip(%{
        Script.new()
        | styles: [%Style{}],
          events: [%Event{start: 1500, end: 3000, text: "Привет, мир"}]
      })

    # TRACK_TYPE_ASS == 1 in ass_types.h (UNKNOWN=0, ASS=1, SSA=2); confirmed
    # by an actual libass 0.17.3 dump.
    assert d.track_type == "1"
    assert d.play_res_x == "1920" and d.play_res_y == "1080"
    assert d.sbas == "1"
  end

  test "timecode 0:00:01.50 → Start 1500, End→Duration 1500" do
    d = roundtrip(%{Script.new() | events: [%Event{start: 1500, end: 3000, text: "x"}]})
    [[_ro, _layer, start, dur | _]] = d.events
    assert start == "1500" and dur == "1500"
  end

  test "text with commas arrives byte-for-byte" do
    d = roundtrip(%{Script.new() | events: [%Event{start: 0, end: 1000, text: "а, б, в"}]})
    [ev] = d.events
    assert List.last(ev) == "а, б, в"
  end

  test "Comment: libass creates no event for it; neighboring Dialogue lines don't shift" do
    d =
      roundtrip(%{
        Script.new()
        | events: [
            %Event{start: 0, end: 1, text: "первый"},
            %Event{type: :comment, start: 0, end: 1, text: "note"},
            %Event{start: 1, end: 2, text: "второй"}
          ]
      })

    assert d.n_events == "2"
    assert [first, second] = d.events
    assert List.last(first) == "первый" and List.last(second) == "второй"
  end

  test "a literal '|' and backslash in event text survive the dump harness's escaped delimiter" do
    d =
      roundtrip(%{
        Script.new()
        | events: [%Event{start: 0, end: 1000, text: "a|b\\c"}]
      })

    [ev] = d.events
    assert List.last(ev) == "a|b\\c"
  end

  test "adjacent escape-worthy bytes survive the compiled dump harness round-trip" do
    payload = "a\\|b||c\\\\d"

    d =
      roundtrip(%{
        Script.new()
        | events: [%Event{start: 0, end: 1000, text: payload}]
      })

    [ev] = d.events
    assert List.last(ev) == payload
  end

  test "color and alpha are not inverted: a style with a=0x80 shows in the dump with an 80 BackColour prefix" do
    d = roundtrip(%{Script.new() | styles: [%Style{}]})

    # Deviation from the brief: libass ALWAYS adds a built-in fallback style
    # "Default" at position 0 (see ASS_Track.default_style in ass_types.h) —
    # even when the file itself defines a "Default" style. Confirmed by an
    # actual libass 0.17.3 dump: d.styles here has 2 entries, ours is last.
    assert length(d.styles) == 2
    [_name, _font, _size, _prim, _sec, _outl, back | _] = List.last(d.styles)
    # file &H80000000 (AABBGGRR) → internal RRGGBBAA 0x00000080
    assert back == "00000080"
  end
end
