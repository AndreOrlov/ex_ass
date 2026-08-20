defmodule ExAss.ColorTest do
  use ExUnit.Case, async: true
  doctest ExAss.Color
  alias ExAss.Color

  # Alpha is stored AS IN THE FILE: 0 — opaque, 255 — transparent. Never inverted.
  test "parse — cases from GetSsaColor (SubtitleEdit) and libass parse_color_header" do
    assert {%Color{r: 255, g: 0, b: 0, a: 0}, ""} = Color.parse("&HFF&")
    assert {%Color{r: 255, g: 0, b: 0, a: 0}, ""} = Color.parse("&H0000FF")
    assert {%Color{r: 0, g: 0, b: 255, a: 0x80}, ""} = Color.parse("&H80FF0000")
    assert {%Color{r: 255, g: 255, b: 255, a: 0}, ""} = Color.parse("16777215")
    assert {%Color{r: 0, g: 255, b: 255, a: 255}, ""} = Color.parse("4294967040")
    assert {%Color{r: 255, g: 255, b: 255, a: 0}, ""} = Color.parse("&h00ffffff&")
  end

  test "parse — wraps modulo 2^32, like VSFilter" do
    assert {%Color{r: 255, g: 255, b: 255, a: 255}, ""} = Color.parse("-1")
  end

  test "parse — returns the remainder (reused by the tag parser)" do
    assert {%Color{r: 255, g: 255, b: 0}, "\\3c&H000000&"} = Color.parse("&H00FFFF&\\3c&H000000&")
  end

  test "parse — garbage input" do
    assert Color.parse("zzz") == :error
  end

  test "three output forms" do
    c = %Color{r: 0, g: 255, b: 255, a: 0x80}
    assert Color.to_style(c) == "&H80FFFF00"
    assert Color.to_override(c) == "&HFFFF00&"
    assert Color.to_ssa(%Color{r: 255, g: 255, b: 255, a: 0}) == "16777215"
  end

  test "parse! — strict form for style fields" do
    assert %Color{r: 255} = Color.parse!("&H0000FF")
    assert_raise ArgumentError, fn -> Color.parse!("zzz") end
  end
end
