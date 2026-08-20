defmodule ExAss.ValidatorTest do
  use ExUnit.Case, async: true
  alias ExAss.{Event, Script, Style, Validator, Writer}

  defp reasons(script) do
    script |> Validator.validate() |> Enum.map(&normalize_reason(&1.reason))
  end

  defp normalize_reason({tag, _}), do: tag
  defp normalize_reason(tag), do: tag

  test "a clean Script.new + default style document — no diagnostics at all" do
    s = %{Script.new() | styles: [%Style{}], events: [%Event{start: 0, end: 1000, text: "hi"}]}
    assert Validator.validate(s) == []
  end

  test "nil timing — :error" do
    s = %{Script.new() | events: [%Event{start: nil, text: "x"}]}
    issues = Validator.validate(s)
    assert Enum.any?(issues, &(&1.reason == :nil_timing and &1.severity == :error))
    assert Enum.any?(issues, &(&1.target == {:event, 0}))
  end

  test "commas in fields, a leading star, an unknown style with a hint" do
    s = %{
      Script.new()
      | styles: [%Style{name: "Default"}],
        events: [%Event{style: "Defalt", name: "a,b", start: 0, end: 1, text: "x"}]
    }

    rs = reasons(s)
    assert :comma_in_field in rs
    assert :unknown_style in rs
  end

  test "PlayRes removed from info — :warning missing_playres" do
    assert :missing_playres in reasons(%Script{info: [{"ScriptType", "v4.00+"}]})
  end

  test "Text is not last in formats.events — :warning" do
    s = %{
      Script.new()
      | formats: %{Script.new().formats | events: ["Layer", "Start", "End", "Text", "Style"]}
    }

    assert :text_not_last in reasons(s)
  end

  test "an unclosed { in the text — :warning" do
    s = %{Script.new() | events: [%Event{start: 0, end: 1, text: "oops {\\b1 no close"}]}
    assert :unclosed_brace in reasons(s)
  end

  test "a star in the style name does not cause a false unknown_style (the writer strips it on write)" do
    s = %{
      Script.new()
      | styles: [%Style{name: "*Default"}],
        events: [%Event{style: "Default", start: 0, end: 1000, text: "x"}]
    }

    refute :unknown_style in reasons(s)
  end

  test "strict write: warning and above — {:error, WriteError}; without strict — it writes" do
    s = %{Script.new() | events: [%Event{style: "Def,alt", start: 0, end: 1, text: "x"}]}
    assert {:error, %ExAss.WriteError{issues: [_ | _]}} = Writer.to_string(s, strict: true)
    assert is_binary(Writer.to_string(s, []))
    assert {:ok, bin} = Writer.to_string(Script.new(), strict: true)
    assert is_binary(bin)
  end

  test "an event extra key outside formats.events — :warning extra_key_lost (finding 1)" do
    s = %{
      Script.new()
      | events: [%Event{start: 0, end: 1, text: "x", extra: %{"Custom" => "v"}}]
    }

    issues = Validator.validate(s)
    assert Enum.any?(issues, &match?({:extra_key_lost, "Custom"}, &1.reason))
    assert Enum.any?(issues, &(&1.target == {:event, 0}))
  end

  test "an event extra key present in formats.events (case-insensitively) — is not lost" do
    fmt = List.delete(Script.canonical_events_format(), "Text") ++ ["Custom", "Text"]

    s = %{
      Script.new()
      | formats: %{Script.new().formats | events: fmt},
        events: [%Event{start: 0, end: 1, text: "x", extra: %{"custom" => "v"}}]
    }

    refute :extra_key_lost in reasons(s)
  end

  test "a style extra key outside formats.styles — :warning extra_key_lost, target {:style, name}" do
    s = %{
      Script.new()
      | styles: [%Style{name: "Default", extra: %{"AlphaLevel" => "5"}}]
    }

    issues = Validator.validate(s)
    assert Enum.any?(issues, &match?({:extra_key_lost, "AlphaLevel"}, &1.reason))
    assert Enum.any?(issues, &(&1.target == {:style, "Default"}))
  end

  test "an event format with a chunk-incompatible layout — :error chunk_incompatible_format (finding 2)" do
    s = %{
      Script.new()
      | formats: %{Script.new().formats | events: ["Style", "Layer", "Start", "End", "Text"]}
    }

    issues = Validator.validate(s)

    assert Enum.any?(
             issues,
             &(&1.severity == :error and match?({:chunk_incompatible_format, _}, &1.reason))
           )
  end

  test "a leading * in the style name — :warning style_name_star (finding 2)" do
    s = %{Script.new() | styles: [%Style{name: "*Default"}]}
    issues = Validator.validate(s)
    assert Enum.any?(issues, &match?({:style_name_star, "*Default"}, &1.reason))
  end

  test "a comma in Style.name/fontname — :warning comma_in_field (finding 2)" do
    s = %{Script.new() | styles: [%Style{name: "A,B", fontname: "Font,X"}]}
    rs = reasons(s)
    assert Enum.count(rs, &(&1 == :comma_in_field)) == 2
  end

  test "a known Script Info key in non-canonical case — :warning script_info_key_case (finding 2)" do
    s = %{Script.new() | info: [{"scripttype", "v4.00+"}, {"playresx", "1920"}]}
    issues = Validator.validate(s)
    assert Enum.any?(issues, &match?({:script_info_key_case, "scripttype"}, &1.reason))
    assert Enum.any?(issues, &(&1.target == {:info, "scripttype"}))
  end

  test "a raw CR/LF in event text — :warning raw_newline (finding 3)" do
    s = %{Script.new() | events: [%Event{start: 0, end: 1, text: "строка1\r\nстрока2"}]}
    issues = Validator.validate(s)
    assert Enum.any?(issues, &match?({:raw_newline, "Text"}, &1.reason))
    assert Enum.any?(issues, &(&1.target == {:event, 0}))
  end

  test "event timing beyond Time.max_time/0 — :warning timing_clamped" do
    over = ExAss.Time.max_time() + 1_000
    s = %{Script.new() | events: [%Event{start: 0, end: over, text: "x"}]}
    issues = Validator.validate(s)
    assert Enum.any?(issues, &match?({:timing_clamped, ^over}, &1.reason))
    assert Enum.any?(issues, &(&1.severity == :warning and &1.target == {:event, 0}))
  end

  test "unknown-style suggestion is omitted above the 500-style threshold (DoS guard)" do
    styles = for i <- 1..501, do: %Style{name: "Style#{i}"}
    s = %{Script.new() | styles: styles, events: [%Event{style: "Nope", start: 0, end: 1}]}

    {time_us, issues} = :timer.tc(fn -> Validator.validate(s) end)
    assert time_us < 200_000

    assert [%{reason: {:unknown_style, {"Nope", nil}}}] =
             Enum.filter(issues, &match?({:unknown_style, _}, &1.reason))
  end

  test "unknown-style suggestion is omitted above the threshold even with duplicate style names (SEC-1/T1)" do
    # 501 identical entries: MapSet.size(style_name_set) == 1, but the raw
    # candidate list did_you_mean/2 would scan has length 501 — the only
    # input shape that distinguishes `length(style_names)` (correct) from a
    # reverted `MapSet.size(style_name_set)` (wrong) at the guard.
    styles = List.duplicate(%Style{name: "X"}, 501)
    s = %{Script.new() | styles: styles, events: [%Event{style: "Nope", start: 0, end: 1}]}

    {time_us, issues} = :timer.tc(fn -> Validator.validate(s) end)
    assert time_us < 200_000

    assert [%{reason: {:unknown_style, {"Nope", nil}}}] =
             Enum.filter(issues, &match?({:unknown_style, _}, &1.reason))
  end

  test "unknown-style suggestion is still offered at/under the 500-style threshold" do
    styles = for i <- 1..500, do: %Style{name: "Style#{i}"}
    s = %{Script.new() | styles: styles, events: [%Event{style: "Style1x", start: 0, end: 1}]}

    assert [%{reason: {:unknown_style, {"Style1x", "Style1"}}}] =
             Enum.filter(Validator.validate(s), &match?({:unknown_style, _}, &1.reason))
  end

  test "unknown-style hint is memoized per distinct missing name (bounds the events axis)" do
    # 500 styles (at the threshold, so the suggestion path is exercised) x
    # 2000 events all missing the SAME style name. Unmemoized, this is
    # 2000 x 500 = 1,000,000 jaro-distance calls (measured ~750ms on this
    # machine); memoized, the hint for "Style1x" is computed once and reused,
    # so this should complete in well under a second even generously bounded.
    styles = for i <- 1..500, do: %Style{name: "Style#{i}"}
    events = for _ <- 1..2000, do: %Event{style: "Style1x", start: 0, end: 1}
    s = %{Script.new() | styles: styles, events: events}

    {time_us, issues} = :timer.tc(fn -> Validator.validate(s) end)
    assert time_us < 250_000

    unknown = Enum.filter(issues, &match?({:unknown_style, _}, &1.reason))
    assert length(unknown) == 2000
    assert Enum.all?(unknown, &match?(%{reason: {:unknown_style, {"Style1x", "Style1"}}}, &1))
  end

  test "unknown-style hints stay correct per distinct missing name (memoization does not cross-contaminate)" do
    styles = [%Style{name: "Alpha"}, %Style{name: "Beta"}]

    events = [
      %Event{style: "Alphaa", start: 0, end: 1},
      %Event{style: "Betaa", start: 0, end: 1},
      %Event{style: "Alphaa", start: 0, end: 1},
      %Event{style: "Zzzzzz", start: 0, end: 1}
    ]

    s = %{Script.new() | styles: styles, events: events}

    unknown =
      Validator.validate(s)
      |> Enum.filter(&match?({:unknown_style, _}, &1.reason))
      |> Enum.map(& &1.reason)

    assert unknown == [
             {:unknown_style, {"Alphaa", "Alpha"}},
             {:unknown_style, {"Betaa", "Beta"}},
             {:unknown_style, {"Alphaa", "Alpha"}},
             {:unknown_style, {"Zzzzzz", nil}}
           ]
  end

  test "Script Info ScriptType other than v4.00+ — :info script_type" do
    s = %{
      Script.new()
      | info: [{"ScriptType", "v4.00"}, {"PlayResX", "1920"}, {"PlayResY", "1080"}]
    }

    issues = Validator.validate(s)
    assert Enum.any?(issues, &match?({:script_type, "v4.00"}, &1.reason))
    assert Enum.any?(issues, &(&1.severity == :info))
  end
end
