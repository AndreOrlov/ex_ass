defmodule ExAss.Tags do
  @moduledoc """
  Lazy parsing of override tags. The event text is the source of truth;
  these functions are called explicitly. Blocks: `{:plain, _} |
  {:override, [tag]} | {:comment, _} | {:drawing, text, scale}`.
  """
  alias ExAss.{Tag, Tags.Table}

  # B4: \t(...) args recurse into parse_tags/1 for their own nested override
  # blocks — non-tail recursion (Enum.map + list-building after the
  # recursive call returns), so depth is bounded to guard against
  # adversarial input like 5000 nested "\t(" exhausting the call stack.
  # Past the cap, the remaining nested text is kept verbatim as a single
  # Tag.Unknown instead of being parsed further — lossless, just not
  # decomposed past this point.
  @max_t_depth 64

  @type block ::
          {:plain, binary}
          | {:override, [Tag.t() | Tag.Unknown.t()]}
          | {:comment, binary}
          | {:drawing, binary, pos_integer}

  @spec parse(binary) :: [block]
  def parse(text) when is_binary(text) do
    text |> split_blocks([]) |> apply_drawing(0, [])
  end

  defp split_blocks("", acc), do: Enum.reverse(acc)

  defp split_blocks(text, acc) do
    case find_unescaped(text, "{", "") do
      # no unescaped { at all — the whole remainder is plain
      :not_found ->
        Enum.reverse(prepend_plain(acc, text))

      {plain, rest} ->
        split_brace_block(rest, prepend_plain(acc, plain))
    end
  end

  defp split_brace_block(rest, acc) do
    case find_unescaped(rest, "}", "") do
      # unclosed { — the whole remainder is treated as plain (VSFilter)
      :not_found ->
        Enum.reverse([{:plain, "{" <> rest} | acc])

      {inner, tail} ->
        block =
          if String.contains?(inner, "\\"),
            do: {:override, parse_tags(inner)},
            else: {:comment, "{" <> inner <> "}"}

        split_blocks(tail, [block | acc])
    end
  end

  defp prepend_plain(acc, ""), do: acc
  defp prepend_plain(acc, plain), do: [{:plain, plain} | acc]

  # finds the first UNescaped occurrence of char in text; \{ / \} (the last
  # byte of the accumulated prefix before char is a backslash) do not count
  # as opening/closing a block and stay part of the accumulating plain prefix
  defp find_unescaped(text, char, buf) do
    case :binary.split(text, char) do
      [_] ->
        :not_found

      [before, rest] ->
        if before != "" and :binary.last(before) == ?\\ do
          find_unescaped(rest, char, buf <> before <> char)
        else
          {buf <> before, rest}
        end
    end
  end

  # --- tags inside {} ---------------------------------------------------------

  defp parse_tags(inner), do: parse_tags(inner, 0)

  defp parse_tags(inner, depth) do
    case split_on_backslash(inner, 0, "", []) do
      [] ->
        []

      [leading | tail] ->
        # content before the first \ is not a tag; kept as-is, no \ fabricated.
        # Tail segments, conversely, ALWAYS carry the original \ (split cuts
        # exactly on it) — even an empty tail (two \ in a row) is not dropped:
        # parse_tag("") gives Unknown{raw: "\\"}, otherwise one of the \ would
        # be silently lost in to_text/1 (finding 7 — lossless round-trip).
        leading_tag = if leading == "", do: [], else: [%Tag.Unknown{raw: leading}]
        leading_tag ++ Enum.map(tail, &parse_tag(&1, depth))
    end
  end

  # cut on \ at bracket depth zero
  defp split_on_backslash(<<>>, _d, cur, acc), do: Enum.reverse([cur | acc])

  defp split_on_backslash(<<?\\, rest::binary>>, 0, cur, acc),
    do: split_on_backslash(rest, 0, "", [cur | acc])

  defp split_on_backslash(<<c, rest::binary>>, d, cur, acc) do
    d =
      case c do
        ?( -> d + 1
        ?) -> max(d - 1, 0)
        _ -> d
      end

    split_on_backslash(rest, d, cur <> <<c>>, acc)
  end

  defp parse_tag(body, depth) do
    case Table.match(body) do
      :unknown ->
        %Tag.Unknown{raw: "\\" <> body}

      {{name, _str, classes}, rest} ->
        %Tag{name: name, classes: classes, raw: "\\" <> body, args: parse_args(name, rest, depth)}
    end
  end

  defp parse_args(_name, "", _depth), do: []

  defp parse_args(name, <<?(, rest::binary>>, depth) do
    # A3: exactly one matching ')' is stripped here (paren-depth tracked),
    # not String.trim_trailing/2's greedy strip-all-consecutive-trailing —
    # a nested "\t(...)" ends in "))" and trim_trailing would eat both,
    # corrupting the inner tag's own closing paren.
    {inner, _trailing} = split_matching_paren(rest, 0, "")
    args = split_top_commas(inner, 0, "", [])

    case {name, List.last(args)} do
      {:t, last} when is_binary(last) ->
        if String.contains?(last, "\\") do
          coerce_all(Enum.drop(args, -1)) ++ [{:tags, nested_tags(last, depth)}]
        else
          coerce_all(args)
        end

      _ ->
        coerce_all(args)
    end
  end

  defp parse_args(_name, rest, _depth), do: [coerce(String.trim(rest))]

  # B4: past @max_t_depth, stop recursing into nested \t(...) blocks — keep
  # the remainder verbatim as a single raw Unknown tag (lossless, just not
  # decomposed further).
  defp nested_tags(last, depth) when depth >= @max_t_depth, do: [%Tag.Unknown{raw: last}]
  defp nested_tags(last, depth), do: parse_tags(last, depth + 1)

  # finds the ')' that balances the '(' already consumed by the caller;
  # `d` counts '(' opened inside `rest` since then. Anything after the
  # matching ')' is returned as the second element (unused today, since
  # split_on_backslash already cuts each tag segment at its own boundary —
  # kept explicit rather than silently discarded).
  defp split_matching_paren(<<?), rest::binary>>, 0, acc), do: {acc, rest}

  defp split_matching_paren(<<?), rest::binary>>, d, acc),
    do: split_matching_paren(rest, d - 1, acc <> ")")

  defp split_matching_paren(<<?(, rest::binary>>, d, acc),
    do: split_matching_paren(rest, d + 1, acc <> "(")

  defp split_matching_paren(<<c, rest::binary>>, d, acc),
    do: split_matching_paren(rest, d, acc <> <<c>>)

  # unbalanced '(' with no matching ')' — keep everything (VSFilter: don't drop bytes).
  defp split_matching_paren(<<>>, _d, acc), do: {acc, ""}

  defp split_top_commas(<<>>, _d, cur, acc), do: Enum.reverse([String.trim(cur) | acc])

  defp split_top_commas(<<?,, rest::binary>>, 0, cur, acc),
    do: split_top_commas(rest, 0, "", [String.trim(cur) | acc])

  defp split_top_commas(<<c, rest::binary>>, d, cur, acc) do
    d =
      case c do
        ?( -> d + 1
        ?) -> max(d - 1, 0)
        _ -> d
      end

    split_top_commas(rest, d, cur <> <<c>>, acc)
  end

  defp coerce_all(args), do: Enum.map(args, &coerce/1)

  defp coerce(v) do
    case Integer.parse(v) do
      {i, ""} ->
        i

      _ ->
        case Float.parse(v) do
          {f, ""} -> f
          _ -> v
        end
    end
  end

  # --- drawing mode ------------------------------------------------------------

  defp apply_drawing([], _scale, acc), do: Enum.reverse(acc)

  defp apply_drawing([{:override, tags} = block | rest], scale, acc) do
    new_scale =
      Enum.reduce(tags, scale, fn
        %Tag{name: :p, args: [n]}, _ when is_integer(n) -> n
        _, s -> s
      end)

    apply_drawing(rest, new_scale, [block | acc])
  end

  defp apply_drawing([{:plain, text} | rest], scale, acc) when scale > 0,
    do: apply_drawing(rest, scale, [{:drawing, text, scale} | acc])

  defp apply_drawing([block | rest], scale, acc), do: apply_drawing(rest, scale, [block | acc])

  # --- reassembly ---------------------------------------------------------------

  @spec to_text([block]) :: iodata
  def to_text(blocks) do
    Enum.map(blocks, fn
      {:plain, t} -> t
      {:comment, raw} -> raw
      {:drawing, t, _} -> t
      {:override, tags} -> ["{", Enum.map(tags, &render_tag/1), "}"]
    end)
  end

  defp render_tag(%Tag.Unknown{raw: raw}), do: raw
  defp render_tag(%Tag{} = t), do: Tag.render(t)
end
