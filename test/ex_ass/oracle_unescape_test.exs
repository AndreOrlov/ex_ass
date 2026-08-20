defmodule ExAss.OracleUnescapeTest do
  use ExUnit.Case, async: true
  alias ExAss.Oracle

  # T4: the C harness (test/support/oracle/dump_track.c, print_escaped/1)
  # escapes '\' -> "\\", '|' -> "\|", '\n' -> "\n", '\r' -> "\r" before
  # printing a string field, and Oracle.unescape/1 decodes that. No
  # round-trip test exercises the 'n'/'r' branches, because
  # ExAss.Writer.neutralize_eol/1 always maps a raw CR/LF to the ASS \N
  # escape before a field ever reaches the writer or the C harness — so a
  # literal newline byte never appears in a real dump. This is a direct
  # unit test of the decode side instead: `c_escape/1` is a small,
  # independent mirror of print_escaped/1 (byte-for-byte, written from the
  # dump_track.c comment, not from oracle.ex's own table), so a mutated
  # branch in Oracle.unescape/1 (e.g. "n" -> something other than "\n")
  # fails here without needing the C harness or ORACLE=1 at all.
  defp c_escape(bin) do
    for <<c <- bin>>, into: "" do
      case c do
        ?\\ -> "\\\\"
        ?| -> "\\|"
        ?\n -> "\\n"
        ?\r -> "\\r"
        _ -> <<c>>
      end
    end
  end

  test "decodes a lone backslash escape" do
    assert Oracle.unescape(c_escape("a\\b")) == "a\\b"
  end

  test "decodes a lone pipe escape" do
    assert Oracle.unescape(c_escape("a|b")) == "a|b"
  end

  test "decodes a newline escape" do
    assert Oracle.unescape(c_escape("a\nb")) == "a\nb"
  end

  test "decodes a carriage-return escape" do
    assert Oracle.unescape(c_escape("a\rb")) == "a\rb"
  end

  test "decodes a backslash immediately followed by a pipe (adjacency)" do
    # Each byte is escaped independently by print_escaped/1: '\' becomes its
    # own 2-byte "\\" sequence, then '|' becomes its own 2-byte "\|"
    # sequence — this checks unescape/1's sequential regex scan resolves
    # that 4-byte run back into the original 2 bytes, not something else.
    original = "a\\|b"
    assert Oracle.unescape(c_escape(original)) == original
  end

  test "decodes a run of consecutive backslashes" do
    original = "a\\\\\\b"
    assert Oracle.unescape(c_escape(original)) == original
  end

  test "decodes a mix of all four escapes plus plain text in one field" do
    original = "line1\nline2\r\ttab|pipe\\back"
    assert Oracle.unescape(c_escape(original)) == original
  end
end
