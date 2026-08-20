defmodule ExAss.Oracle.ChunkModeTest do
  use ExUnit.Case
  @moduletag :oracle
  alias ExAss.{Event, Oracle, Script, Style}

  setup_all do
    Oracle.ensure!()
    :ok
  end

  defp header(script), do: script |> ExAss.header_to_iodata(bom: false) |> IO.iodata_to_binary()

  test "header + chunk: the event is created, timings come from the call arguments" do
    s = %{Script.new() | styles: [%Style{name: "Broadcast"}]}

    chunk =
      ExAss.event_to_chunk(
        %Event{read_order: 1, style: "Broadcast", text: "В эфире"},
        s.formats.events
      )

    d = Oracle.dump_chunks(header(s), [{7000, 4000, chunk}])
    assert d.n_events == "1"
    [[ro, _layer, start, dur, style | _rest]] = d.events
    assert ro == "1" and start == "7000" and dur == "4000" and style == "Broadcast"
  end

  test "a duplicate ReadOrder is SILENTLY dropped — editing a caption requires a new number" do
    s = Script.new()
    fmt = s.formats.events
    c1 = ExAss.event_to_chunk(%Event{read_order: 5, text: "опечатка"}, fmt)
    c2 = ExAss.event_to_chunk(%Event{read_order: 5, text: "исправлено"}, fmt)
    c3 = ExAss.event_to_chunk(%Event{read_order: 6, text: "исправлено"}, fmt)
    d = Oracle.dump_chunks(header(s), [{0, 1000, c1}, {0, 1000, c2}, {0, 1000, c3}])
    assert d.n_events == "2"
    texts = Enum.map(d.events, &List.last/1)
    assert "опечатка" in texts and "исправлено" in texts
    assert Enum.count(texts, &(&1 == "исправлено")) == 1
  end

  test "a non-standard Format in the header drives the chunk layout" do
    s = Script.new()
    fmt = ["Layer", "Start", "End", "Style", "Effect", "Text"]
    s = %{s | formats: %{s.formats | events: fmt}}
    chunk = ExAss.event_to_chunk(%Event{read_order: 1, effect: "Banner;10", text: "крол"}, fmt)
    d = Oracle.dump_chunks(header(s), [{0, 60_000, chunk}])
    [[_ro, _l, _s, _d, _style, _name, effect, text]] = d.events
    assert effect == "Banner;10" and text == "крол"
  end
end
