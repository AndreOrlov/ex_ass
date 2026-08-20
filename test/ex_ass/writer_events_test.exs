defmodule ExAss.WriterEventsTest do
  use ExUnit.Case, async: true
  alias ExAss.{Event, Script, Style, Writer}

  @fmt Script.canonical_events_format()

  defp line(e, fmt \\ @fmt), do: e |> Writer.event_to_iodata(fmt) |> IO.iodata_to_binary()

  test "a canonical Dialogue line, commas in the text are not escaped" do
    e = %Event{start: 1000, end: 3000, text: "Привет, мир"}
    assert line(e) == "Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Привет, мир"
  end

  test "all six event types keep their prefix" do
    assert line(%Event{type: :comment}) =~ ~r/^Comment: /
    assert line(%Event{type: :picture}) =~ ~r/^Picture: /
    assert line(%Event{type: :command}) =~ ~r/^Command: /
  end

  test "fixups: commas in Style/Name/Effect → ';', the style's leading star is stripped" do
    e = %Event{style: "*A,B", name: "N,1", effect: "E,2", text: "t"}
    assert line(e) =~ ",A;B,N;1,0,0,0,E;2,t"
  end

  test "nil in start/end — ArgumentError" do
    assert_raise ArgumentError, fn -> line(%Event{start: nil}) end
  end

  # B6: a raw CR/LF in Text/Name/extra would start a new "line" in the
  # single-line ASS record — smuggling a fake Format: field or a whole new
  # Dialogue line past a naive consumer. Neutralized to \N on write.
  test "B6: raw CR/LF in Text/Name/extra is neutralized to \\N, not left embedded" do
    fmt = [
      "Layer",
      "Start",
      "End",
      "Style",
      "Name",
      "MarginL",
      "MarginR",
      "MarginV",
      "Effect",
      "Custom",
      "Text"
    ]

    e = %Event{
      name: "x\r\ny",
      effect: "e1\r\ne2",
      text: "a\nFake: injected",
      extra: %{"Custom" => "c1\nc2"}
    }

    out = line(e, fmt)

    refute out =~ "\r"
    refute out =~ "\n"
    assert out =~ "x\\Ny"
    assert out =~ "e1\\Ne2"
    assert out =~ "a\\NFake: injected"
    assert out =~ "c1\\Nc2"
  end

  # conv2 eol-lone-cr-untested: neutralize_eol/1's regex has three
  # alternatives (\r\n | \r | \n) — only \r\n and \n were ever exercised.
  # This pins the middle, lone-\r alternative distinctly from the other two:
  # a bare \r (no \n) must still be neutralized, not left as a raw byte that
  # could start a second, spoofed record.
  test "B6: a lone \\r (no \\n) is neutralized to \\N, not left as a raw CR" do
    e = %Event{text: "a\rDialogue: 0,0:00:00.00,9:00:00.00,Evil,,0,0,0,,PWNED"}

    out = line(e)

    refute out =~ "\r"
    assert out =~ "a\\NDialogue: 0,0:00:00.00,9:00:00.00,Evil,,0,0,0,,PWNED"
  end

  test "non-standard Format: order is honored, Actor alias, extra is substituted" do
    fmt = [
      "Layer",
      "Start",
      "End",
      "Style",
      "Actor",
      "MarginL",
      "MarginR",
      "MarginV",
      "Effect",
      "Custom",
      "Text"
    ]

    e = %Event{name: "Голос", extra: %{"Custom" => "x1"}, text: "hi"}
    assert line(e, fmt) == "Dialogue: 0,0:00:00.00,0:00:00.00,Default,Голос,0,0,0,,x1,hi"
  end

  test "to_iodata — a whole file: header + [Events] + Format + lines, event order is preserved" do
    s = %{
      Script.new()
      | events: [%Event{text: "b", type: :comment}, %Event{text: "a", start: 10, end: 20}]
    }

    out = s |> Writer.to_iodata([]) |> IO.iodata_to_binary()

    assert out =~
             "[Events]\r\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\r\n"

    assert :binary.match(out, "Comment: ") < :binary.match(out, "Dialogue: ")
    assert length(String.split(out, "[Events]")) == 2
  end

  test "to_string — a wrapper around to_iodata" do
    assert Writer.to_string(Script.new(), []) ==
             IO.iodata_to_binary(Writer.to_iodata(Script.new(), []))
  end

  # A1: event_to_iodata/2 keeps raising (documented, unchanged); to_iodata/2
  # must not crash on the same input just because nothing asked for :strict.
  test "A1: non-strict to_iodata — a nil-timed event is {:error, WriteError}, not a crash" do
    s = %{Script.new() | events: [%Event{start: nil, text: "x"}]}

    assert {:error, %ExAss.WriteError{issues: [issue]}} = Writer.to_iodata(s, [])
    assert issue.reason == :nil_timing
    assert issue.severity == :error
    assert issue.target == {:event, 0}
  end

  test "A1: non-strict to_string mirrors to_iodata's {:error, WriteError}" do
    s = %{Script.new() | events: [%Event{end: nil, text: "x"}]}
    assert {:error, %ExAss.WriteError{}} = Writer.to_string(s, [])
  end

  test "A1: strict to_iodata still reports nil timing as {:error, WriteError}" do
    s = %{Script.new() | events: [%Event{start: nil, text: "x"}]}
    assert {:error, %ExAss.WriteError{}} = Writer.to_iodata(s, strict: true)
  end

  test "A1: no nil-timed events — normal iodata is returned unchanged" do
    s = %{Script.new() | events: [%Event{start: 0, end: 1000, text: "x"}]}
    assert is_list(Writer.to_iodata(s, []))
  end

  # conv2 strict-nil-timing-swallows-other-issues: strict mode must not let a
  # nil-timed event's :nil_timing short-circuit the full Validator.validate/1
  # issue list — a script with BOTH a nil-start event AND an unknown-style
  # reference must report both, not just nil_timing.
  test "strict to_iodata reports the full issue list, not just nil_timing, when both are present" do
    s = %{
      Script.new()
      | styles: [%Style{name: "Default"}],
        events: [
          %Event{start: nil, end: 1000, text: "x"},
          %Event{style: "Nope", start: 0, end: 1000, text: "y"}
        ]
    }

    assert {:error, %ExAss.WriteError{issues: issues}} = Writer.to_iodata(s, strict: true)

    reasons = Enum.map(issues, &normalize_reason/1)
    assert :nil_timing in reasons
    assert :unknown_style in reasons
  end

  defp normalize_reason(%{reason: {tag, _}}), do: tag
  defp normalize_reason(%{reason: tag}), do: tag
end
