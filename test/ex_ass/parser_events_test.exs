defmodule ExAss.ParserEventsTest do
  use ExUnit.Case, async: true
  alias ExAss.Event

  @head "[Script Info]\nScriptType: v4.00+\n\n[V4+ Styles]\n\n[Events]\n" <>
          "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"

  defp ok!(bin, opts \\ []) do
    {:ok, s} = ExAss.parse(bin, opts)
    s
  end

  test "Dialogue: commas in the text — legal, Text = the whole tail" do
    s = ok!(@head <> "Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Привет, мир, и ещё\n")
    assert [%Event{text: "Привет, мир, и ещё", start: 1000, end: 3000}] = s.events
  end

  test "Comment and Dialogue preserve type and original order" do
    s =
      ok!(
        @head <>
          "Comment: 0,0:00:00.00,0:00:01.00,Default,,0,0,0,,note\n" <>
          "Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,say\n"
      )

    assert [%{type: :comment}, %{type: :dialogue}] = s.events
  end

  test "Dialog: accepted with a nonstandard_event_prefix warning" do
    s = ok!(@head <> "Dialog: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,x\n")
    assert [%{type: :dialogue}] = s.events
    assert Enum.any?(s.issues, &match?({:nonstandard_event_prefix, _}, &1.reason))
  end

  test "timecode fraction not exactly two digits — warning; value follows libass" do
    s = ok!(@head <> "Dialogue: 0,0:00:01.5,0:00:03.00,Default,,0,0,0,,x\n")
    assert [%{start: 1050}] = s.events
    assert Enum.any?(s.issues, &match?({:timecode_fraction_digits, 1}, &1.reason))
  end

  test "malformed timecode — 0 + warning (libass: 0 + WARN, event is not dropped)" do
    s = ok!(@head <> "Dialogue: 0,junk,0:00:03.00,Default,,0,0,0,,x\n")
    assert [%{start: 0}] = s.events
    assert Enum.any?(s.issues, &(&1.reason == :bad_timecode))
  end

  test "timecode_fraction: :normalized" do
    s =
      ok!(
        @head <> "Dialogue: 0,0:00:01.5,0:00:03.00,Default,,0,0,0,,x\n",
        timecode_fraction: :normalized
      )

    assert [%{start: 1500}] = s.events
  end

  test "alias Actor→name, Marked= in the first field" do
    head = String.replace(@head, "Layer, Start", "Marked, Start")
    head = String.replace(head, ", Name,", ", Actor,")
    s = ok!(head <> "Dialogue: Marked=0,0:00:01.00,0:00:02.00,Default,Голос,0,0,0,,x\n")
    assert [%{layer: 0, name: "Голос"}] = s.events
  end

  test "strict: true — a warning becomes a rejection" do
    src = @head <> "Dialogue: 0,junk,0:00:03.00,Default,,0,0,0,,x\n"
    assert {:error, %ExAss.ParseError{reason: {:strict, _}}} = ExAss.parse(src, strict: true)
  end

  test "parse! and parse_file" do
    assert %ExAss.Script{} = ExAss.parse!(@head)
    path = Path.join(System.tmp_dir!(), "ex_ass_test.ass")
    File.write!(path, @head)
    assert {:ok, %ExAss.Script{}} = ExAss.parse_file(path)
    assert {:error, %ExAss.ParseError{}} = ExAss.parse_file(path <> ".missing")
  end

  test "the :filename option adds a prefix to the ParseError message (R12)" do
    utf16 = <<0xFF, 0xFE>> <> "junk"

    assert {:error, %ExAss.ParseError{message: msg, reason: :utf16_bom}} =
             ExAss.parse(utf16, filename: "sub.ass")

    assert msg =~ "sub.ass"
    assert String.starts_with?(msg, "sub.ass: ")
  end

  test "without :filename the ParseError message has no prefix" do
    utf16 = <<0xFF, 0xFE>> <> "junk"
    assert {:error, %ExAss.ParseError{message: msg}} = ExAss.parse(utf16)
    refute String.starts_with?(msg, "sub.ass:")
  end

  test "parse_file forwards the file's basename into filename → ParseError message (R12)" do
    path = Path.join(System.tmp_dir!(), "ex_ass_utf16_test.ass")
    File.write!(path, <<0xFF, 0xFE>> <> "junk")

    assert {:error, %ExAss.ParseError{message: msg}} = ExAss.parse_file(path)
    assert msg =~ "ex_ass_utf16_test.ass"
  end

  test "unknown option on ExAss.parse/2 — ArgumentError (finding 6)" do
    assert_raise ArgumentError, fn -> ExAss.parse(@head, stric: true) end
  end

  test "unknown option on ExAss.parse_file/2 — ArgumentError (finding 6)" do
    path = Path.join(System.tmp_dir!(), "ex_ass_opt_test.ass")
    File.write!(path, @head)
    assert_raise ArgumentError, fn -> ExAss.parse_file(path, stric: true) end
  end

  test "Dialogue text with an unbalanced brace — :unclosed_brace from the parser itself" do
    s = ok!(@head <> "Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,oops {\\b1 no close\n")
    assert [%Event{}] = s.events
    assert Enum.any?(s.issues, &(&1.reason == :unclosed_brace))
  end
end
