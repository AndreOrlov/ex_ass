defmodule ExAss.TextTest do
  use ExUnit.Case, async: true
  alias ExAss.Text

  test "escape: braces — via \\{ \\}" do
    assert Text.escape("смета {проект} готова") == "смета \\{проект\\} готова"
  end

  test "escape: dangerous backslash (before N n h { }) is neutralized by ZWSP" do
    assert Text.escape("путь c:\\New") == "путь c:\\\u200BNew"
    assert Text.escape("обычный \\ слэш") == "обычный \\ слэш"
  end

  test "escape: escaped text is parsed by the tag parser as a single plain block" do
    escaped = Text.escape("a {b} c\\Nd")
    assert [{:plain, _}] = ExAss.Tags.parse(escaped)
  end

  test "plain: a literal \\n tag (soft line break) becomes a space" do
    assert Text.plain("a\\nb") == "a b"
  end

  test "plain: strips blocks and expands \\N/\\h" do
    assert Text.plain("{\\b1}Привет\\Nмир{\\b0}\\hи всё") == "Привет\nмир\u00A0и всё"
  end

  test "escape: a raw line break (Enter) maps to the functional \\N (finding 3)" do
    assert Text.escape("строка1\r\nстрока2") == "строка1\\Nстрока2"
    assert Text.escape("строка1\nстрока2") == "строка1\\Nстрока2"
    assert Text.escape("строка1\rстрока2") == "строка1\\Nстрока2"
  end

  test "escape: a fresh \\N from Enter is not broken up by the hazard regex — a single plain block" do
    escaped = Text.escape("a\nb")
    assert escaped == "a\\Nb"
    assert [{:plain, _}] = ExAss.Tags.parse(escaped)
  end

  test "escape: the line-break replacement composes with brace escaping and hazard-ZWSP" do
    escaped = Text.escape("a {b}\nc\\Nd")
    assert escaped == "a \\{b\\}\\Nc\\" <> <<0x200B::utf8>> <> "Nd"
  end
end
