defmodule ExAss.RoundTripTest do
  use ExUnit.Case, async: true
  use ExUnitProperties
  alias ExAss.Script

  property "parse ∘ write = identity on canonical models" do
    check all(script <- ExAss.Generators.script_gen(), max_runs: 60) do
      bin = ExAss.to_string(script)
      parsed = ExAss.parse!(bin)
      assert Script.strip_issues(parsed) == Script.strip_issues(script)
    end
  end

  test "byte-exact canonical form: write ∘ parse ∘ write == write" do
    script = %{
      Script.new()
      | styles: [%ExAss.Style{}],
        events: [
          %ExAss.Event{start: 0, end: 5000, text: "Первый, с запятой"},
          %ExAss.Event{type: :comment, start: 0, end: 0, text: "заметка"},
          %ExAss.Event{start: 5000, end: 9990, text: "{\\pos(960,540)\\fad(200,200)}Второй"}
        ],
        sections: [
          %ExAss.Section{name: "Aegisub Project Garbage", lines: ["Scroll Position: 15"]}
        ]
    }

    bin = ExAss.to_string(script)
    assert bin == ExAss.to_string(Script.strip_issues(ExAss.parse!(bin)))
  end

  test "non-standard Format order survives a round trip" do
    src =
      "[Script Info]\r\nScriptType: v4.00+\r\nPlayResX: 1920\r\nPlayResY: 1080\r\n\r\n[V4+ Styles]\r\n" <>
        "Format: Fontsize, Name\r\nStyle: 20,A\r\n\r\n[Events]\r\n" <>
        "Format: Layer, Start, End, Style, Custom, Text\r\n" <>
        "Dialogue: 0,0:00:01.00,0:00:02.00,A,extra-val,Привет, мир\r\n"

    parsed = ExAss.parse!(src)
    out = ExAss.to_string(ExAss.Script.strip_issues(parsed), bom: false)
    assert out =~ "Format: Fontsize, Name\r\n"
    assert out =~ "Format: Layer, Start, End, Style, Custom, Text\r\n"
    assert out =~ "Dialogue: 0,0:00:01.00,0:00:02.00,A,extra-val,Привет, мир\r\n"
  end
end
