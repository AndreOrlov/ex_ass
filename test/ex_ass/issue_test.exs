defmodule ExAss.IssueTest do
  use ExUnit.Case, async: true
  alias ExAss.Issue

  test "structure: machine-readable reason and target — matched by the consumer" do
    i = %Issue{
      severity: :warning,
      category: :compat,
      reason: {:timecode_fraction_digits, 1},
      target: {:event, 3},
      line: 42
    }

    assert {:timecode_fraction_digits, 1} = i.reason
    assert {:event, 3} = i.target
  end

  test "format/1 — human-readable prose lazily, from reason" do
    assert Issue.format(%Issue{reason: {:timecode_fraction_digits, 1}, line: 42}) =~ "line 42"
    assert Issue.format(%Issue{reason: :missing_playres}) =~ "384x288"
    assert Issue.format(%Issue{reason: {:unknown_reason_xyz, 1}}) =~ "unknown_reason_xyz"
  end

  test "format/1 — reason_text for the final-review findings (extra_key_lost, chunk/style/newline/script_type/timing_clamped)" do
    assert Issue.format(%Issue{reason: {:extra_key_lost, "Custom"}}) =~ "Custom"

    assert Issue.format(%Issue{reason: {:chunk_incompatible_format, ["Style", "Layer", "Start"]}}) =~
             "Layer|Marked, Start, End"

    assert Issue.format(%Issue{reason: {:style_name_star, "*Default"}}) =~ "*Default"
    assert Issue.format(%Issue{reason: {:raw_newline, "Text"}}) =~ "Text"
    assert Issue.format(%Issue{reason: {:script_type, nil}}) =~ "v4.00+"
    assert Issue.format(%Issue{reason: {:timing_clamped, 9_999_999_999}}) =~ "9999999999"
  end

  test "did_you_mean — jaro hint" do
    assert Issue.did_you_mean("Defalt", ["Default", "Title"]) == "Default"
    assert Issue.did_you_mean("zzzzzz", ["Default"]) == nil
  end

  test "exceptions" do
    assert %ExAss.ParseError{} = ExAss.ParseError.exception(reason: :utf16_bom)
    e = ExAss.WriteError.exception(issues: [%Issue{reason: :missing_playres}])
    assert Exception.message(e) =~ "1 issue"
  end
end
