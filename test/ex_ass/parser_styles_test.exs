defmodule ExAss.ParserStylesTest do
  use ExUnit.Case, async: true
  alias ExAss.{Color, Parser, Script, Writer}

  defp ok!(bin) do
    {:ok, s} = Parser.parse(bin)
    s
  end

  @head "[Script Info]\nScriptType: v4.00+\n\n"

  test "a canonical style is read into typed fields" do
    src =
      @head <>
        "[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n" <>
        "Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,-1,0,0,0,100,100,0,0,3,2,1,2,20,20,20,1\n"

    s = ok!(src)
    [st] = s.styles
    assert st.name == "Default" and st.fontsize == 48.0
    assert st.bold == -1
    assert st.border_style == 3
    assert %Color{a: 0x80} = st.back_colour
    assert s.formats.styles == Script.canonical_styles_format()
  end

  test "non-standard Format: an unknown field goes into extra, order is preserved" do
    src = @head <> "[V4+ Styles]\nFormat: Name, Fontsize, MyField\nStyle: A,20,custom\n"
    s = ok!(src)
    [st] = s.styles
    assert st.fontsize == 20.0
    assert st.extra == %{"MyField" => "custom"}
    assert s.formats.styles == ["Name", "Fontsize", "MyField"]
  end

  test "too few fields — defaults + a style_arity diagnostic" do
    src = @head <> "[V4+ Styles]\nFormat: Name, Fontsize\nStyle: OnlyName\n"
    s = ok!(src)
    assert [%{name: "OnlyName", fontsize: 48.0}] = s.styles
    assert Enum.any?(s.issues, &match?({:style_arity, {_, _}}, &1.reason))
  end

  test "redefining Format: mid-section — warning, the last one wins" do
    src =
      @head <>
        "[V4+ Styles]\nFormat: Name, Fontsize\nStyle: A,10\n" <>
        "Format: Fontsize, Name\nStyle: 20,B\n"

    s = ok!(src)
    assert [%{name: "A", fontsize: 10.0}, %{name: "B", fontsize: 20.0}] = s.styles
    assert Enum.any?(s.issues, &(&1.reason == :format_redefined))
    assert s.formats.styles == ["Fontsize", "Name"]
  end

  test "SSA [V4 Styles]: alignment legacy→numpad, Tertiary→outline, BackColour alpha 0x80" do
    src =
      @head <>
        "[V4 Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding\n" <>
        "Style: S,Arial,20,16777215,255,0,0,0,0,1,2,1,6,10,10,10,0,1\n"

    s = ok!(src)
    [st] = s.styles
    assert st.alignment == 8
    assert %Color{r: 0, g: 0, b: 0} = st.outline_colour
    assert st.back_colour.a == 0x80
    assert Enum.any?(s.issues, &match?({:ssa_normalized, _}, &1.reason))
  end

  test "R11: an SSA document gets a canonical v4.00+ Format: on write, not the legacy plan" do
    src =
      @head <>
        "[V4 Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding\n" <>
        "Style: S,Arial,20,16777215,255,0,0,0,0,1,2,1,6,10,10,10,0,1\n"

    s = ok!(src)
    out = Writer.to_string(s, [])

    canonical_format_line = "Format: " <> Enum.join(Script.canonical_styles_format(), ", ")
    assert out =~ canonical_format_line
    refute out =~ ",,"

    {:ok, s2} = Parser.parse(out)
    refute Enum.any?(s2.issues, &match?({:style_arity, _}, &1.reason))
  end

  test "duplicate field name in Format: — warning" do
    src = @head <> "[V4+ Styles]\nFormat: Name, Name, Fontsize\n"
    s = ok!(src)
    assert Enum.any?(s.issues, &match?({:duplicate_format_field, _}, &1.reason))
  end
end
