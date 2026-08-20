defmodule ExAss.Oracle.SsaFixtureTest do
  use ExUnit.Case
  @moduletag :oracle
  alias ExAss.Oracle

  setup_all do
    Oracle.ensure!()
    :ok
  end

  # A legacy SSA v4.00 fixture: [V4 Styles] (not [V4+ Styles]), the legacy
  # 18-field Format (TertiaryColour/AlphaLevel instead of the v4.00+
  # OutlineColour/ScaleX/ScaleY/Spacing/Angle/StrikeOut set), a legacy
  # (VSFilter bitmask) alignment code (5 = 4+1 = top-left), and an
  # AlphaLevel column. Spec-mandated third oracle case (design doc line
  # 574-575): non-standard Format (chunk_mode_test.exs), duplicate
  # ReadOrder (chunk_mode_test.exs), SSA fixture (this file).
  @ssa_fixture """
  [Script Info]
  ScriptType: v4.00
  PlayResX: 1920
  PlayResY: 1080

  [V4 Styles]
  Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding
  Style: Default,Arial,20,16777215,255,0,0,0,0,1,2,2,5,10,10,10,64,1

  [Events]
  Format: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
  Dialogue: Marked=0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Hello SSA
  """

  test "SSA [V4 Styles] fixture round-tripped through ExAss reads as v4.00+ in libass" do
    script = ExAss.parse!(@ssa_fixture)

    # normalize_ssa_style/2 (parser.ex) already folded the legacy fields
    # into the canonical Style struct while parsing.
    assert [style] = script.styles
    # legacy (VSFilter bitmask) alignment 5 (top-left) -> v4.00+ numpad 7 (top-left)
    assert style.alignment == 7
    # AlphaLevel 64 (0x40) applied to Primary/Secondary/OutlineColour alpha
    assert style.primary_colour.a == 64
    assert style.outline_colour.a == 64
    refute Map.has_key?(style.extra, "AlphaLevel")
    # BackColour alpha is always normalized to 0x80 for an SSA style
    assert style.back_colour.a == 0x80

    # the writer always emits the canonical v4.00+ Format regardless of
    # the source dialect (R11) — assert that here, before even asking
    # libass to confirm it.
    assert script.formats.styles == ExAss.Script.canonical_styles_format()

    d = ExAss.to_string(script) |> Oracle.dump_file()

    # track_type == 1 (ASS): the written file always has a literal
    # "[V4+ Styles]" section header, so libass reads it as v4.00+ even
    # though the source was legacy SSA.
    assert d.track_type == "1"

    # libass always prepends its own built-in "Default" fallback style —
    # ours (post-SSA-normalization) is last (see file_mode_test.exs).
    [
      _name,
      _font,
      _size,
      primary,
      _sec,
      outline,
      back,
      _bold,
      _italic,
      _out,
      _shad,
      _bs,
      alignment | _
    ] = List.last(d.styles)

    # libass's ASS_Style.Alignment is stored internally in the legacy
    # VSFilter bitmask numbering, not the numpad-style v4.00+ numbering —
    # it runs numpad2align() on read regardless of dialect. So our numpad
    # 7 (top-left) round-trips back to legacy 5 (top-left) here, confirmed
    # directly against a real libass dump (`dump_track file ...`):
    # matching the original SSA-fixture value proves the whole
    # SSA -> v4.00+ -> libass chain preserves the actual alignment meaning.
    assert alignment == "5"
    # &H40FFFFFF (AABBGGRR) -> internal RRGGBBAA
    assert primary == "FFFFFF40"
    assert outline == "00000040"
    # &H80000000 (AABBGGRR) -> internal RRGGBBAA — same normalization the
    # non-SSA default-style test already confirms independently.
    assert back == "00000080"

    [[_ro, _layer, start, dur, ev_style | _]] = d.events
    assert start == "1000" and dur == "2000" and ev_style == "Default"
  end
end
