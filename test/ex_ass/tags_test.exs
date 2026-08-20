defmodule ExAss.TagsTest do
  use ExUnit.Case, async: true
  alias ExAss.{Tag, Tags}

  test "plain + override + plain" do
    assert [{:plain, "До "}, {:override, [%Tag{name: :b, args: [1]}]}, {:plain, "после"}] =
             Tags.parse("До {\\b1}после")
  end

  test "unclosed { — the whole remainder is plain (VSFilter rule)" do
    assert [{:plain, "a"}, {:plain, "{\\b1 без конца"}] = Tags.parse("a{\\b1 без конца")
  end

  test "{...} without \\ — a comment, kept with its braces" do
    assert [{:comment, "{это заметка}"}, {:plain, "текст"}] = Tags.parse("{это заметка}текст")
  end

  test "an unknown tag — Unknown with raw, nothing is lost" do
    [{:override, [%Tag{name: :pos}, %ExAss.Tag.Unknown{raw: "\\zzz9"}]}] =
      Tags.parse("{\\pos(1,2)\\zzz9}")
  end

  test "\\t is recursive, brackets with nesting" do
    [{:override, [%Tag{name: :t, args: [0, 500, {:tags, [%Tag{name: :frz, args: _} | _]}]}]}] =
      Tags.parse("{\\t(0,500,\\frz360)}")
  end

  test "drawing: \\p1 switches mode until \\p0" do
    assert [
             {:override, [%Tag{name: :p, args: [1]}]},
             {:drawing, "m 0 0 l 100 0 100 100", 1},
             {:override, [%Tag{name: :p, args: [0]}]},
             {:plain, "текст"}
           ] = Tags.parse("{\\p1}m 0 0 l 100 0 100 100{\\p0}текст")
  end

  test "leading non-tag content before the first \\ — raw verbatim, no \\ fabricated (R15)" do
    assert [{:override, [%ExAss.Tag.Unknown{raw: " x "}, %Tag{name: :b}]}] =
             Tags.parse("{ x \\b1}")
  end

  test "byte-exact round-trip for leading non-tag content (R15)" do
    src = "{ x \\b1}"
    assert src |> Tags.parse() |> Tags.to_text() |> IO.iodata_to_binary() == src
  end

  test "escaped \\{ \\} do not open/close a block (R5)" do
    assert [{:plain, "a\\{не блок\\}b"}] = Tags.parse("a\\{не блок\\}b")
  end

  test "byte-exact round-trip for escaped \\{ \\} (R5)" do
    src = "a\\{не блок\\}b"
    assert src |> Tags.parse() |> Tags.to_text() |> IO.iodata_to_binary() == src
  end

  test "to_text — exact round-trip on unmodified blocks" do
    for src <- [
          "До {\\b1}после",
          "{\\pos( 1 , 2 )\\zzz9}x",
          "{коммент}",
          "a{\\b1 без конца",
          "{\\p1}m 0 0 l 1 1{\\p0}done",
          "{\\t(0,500,\\frz360)}спин"
        ] do
      assert src |> Tags.parse() |> Tags.to_text() |> IO.iodata_to_binary() == src
    end
  end

  test "double \\ before a tag — the inter-backslash empty segment is not lost (finding 7)" do
    assert [{:override, [%ExAss.Tag.Unknown{raw: "\\"}, %Tag{name: :b, args: [1]}]}] =
             Tags.parse("{\\\\b1}")
  end

  test "byte-exact round-trip for a double \\ before a tag (finding 7)" do
    src = "{\\\\b1}x"
    assert src |> Tags.parse() |> Tags.to_text() |> IO.iodata_to_binary() == src
  end

  # A3: parse_args used to strip trailing ')' with String.trim_trailing/2
  # (greedy — strips ALL consecutive trailing ')'), corrupting the INNER
  # \t(...)'s own closing paren when it sits right before the outer one.
  test "nested \\t(...) — the inner tag keeps its own closing paren (A3)" do
    [{:override, [%Tag{name: :t, args: [0, 500, {:tags, [inner]}]}]}] =
      Tags.parse("{\\t(0,500,\\t(\\frz90))}")

    assert %Tag{name: :t, raw: "\\t(\\frz90)"} = inner
  end

  test "byte-exact round-trip for nested \\t(...) (A3)" do
    src = "{\\t(0,500,\\t(\\frz90))}"
    assert src |> Tags.parse() |> Tags.to_text() |> IO.iodata_to_binary() == src
  end

  # B4: \t(...) args recurse into parsing their own nested override block —
  # non-tail recursion, so depth is capped (64) to bound the call stack
  # against adversarial input like thousands of nested "\t(".
  test "recursion cap: 5000 nested \\t( does not crash and round-trips losslessly (B4)" do
    src = "{" <> String.duplicate("\\t(", 5000) <> "\\b1" <> String.duplicate(")", 5000) <> "}"

    assert [{:override, _}] = Tags.parse(src)
    assert src |> Tags.parse() |> Tags.to_text() |> IO.iodata_to_binary() == src
  end

  # T2: the round-trip test above (5000 nested "\t(") holds identically
  # whether @max_t_depth is 64, 6000 (cap never engages), or the cap check
  # is removed entirely — round-trip equality alone can't tell them apart.
  # This test checks the actual cutover point instead: at exactly
  # @max_t_depth (64) nested "\t(", every level is still a real, decomposed
  # %Tag{}; one level deeper (65), the 64th tag's own content is no longer
  # parsed further — it's kept verbatim inside a %Tag.Unknown{} instead.
  # Verified empirically against tags.ex before writing this test.
  test "depth cap boundary: exactly @max_t_depth nested \\t( fully decomposes, one deeper does not (B4)" do
    nested = fn n -> String.duplicate("\\t(", n) <> "\\b1" <> String.duplicate(")", n) end

    descend = fn
      descend, %Tag{name: :t, args: [{:tags, [next]}]} -> descend.(descend, next)
      _descend, other -> other
    end

    assert [{:override, [at_cap]}] = Tags.parse("{" <> nested.(64) <> "}")
    assert %Tag{name: :b, args: [1]} = descend.(descend, at_cap)

    assert [{:override, [past_cap]}] = Tags.parse("{" <> nested.(65) <> "}")
    assert %ExAss.Tag.Unknown{raw: "\\b1"} = descend.(descend, past_cap)
  end

  # conv2 unbalanced-paren-fallback-untested: split_matching_paren/3's
  # `(<<>>, _d, acc)` fallback clause — an unclosed \t( with no matching ')'
  # keeps everything verbatim (VSFilter: don't drop bytes) instead of
  # crashing or truncating.
  test "unclosed \\t( — kept verbatim, byte-exact round-trip" do
    src = "{\\t(0,500,\\frz90}"
    assert src |> Tags.parse() |> Tags.to_text() |> IO.iodata_to_binary() == src
  end

  test "triple \\\\\\ — two inter-backslash empty segments are preserved" do
    src = "{\\\\\\pos(1,2)}"

    assert [
             {:override,
              [%ExAss.Tag.Unknown{raw: "\\"}, %ExAss.Tag.Unknown{raw: "\\"}, %Tag{name: :pos}]}
           ] =
             Tags.parse(src)

    assert src |> Tags.parse() |> Tags.to_text() |> IO.iodata_to_binary() == src
  end
end
