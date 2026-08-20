defmodule ExAss.Validator do
  @moduledoc false
  alias ExAss.{Issue, Script, Time, Writer}

  @spec validate(Script.t()) :: [Issue.t()]
  def validate(%Script{} = s) do
    []
    |> check_playres(s)
    |> check_script_type(s)
    |> check_text_last(s)
    |> check_chunk_format(s)
    |> check_info_key_case(s)
    |> check_styles(s)
    |> check_events(s)
    |> Enum.reverse()
  end

  defp check_playres(acc, s) do
    if Script.get_info(s, "PlayResX") && Script.get_info(s, "PlayResY"),
      do: acc,
      else: [%Issue{severity: :warning, reason: :missing_playres} | acc]
  end

  defp check_script_type(acc, s) do
    case Script.get_info(s, "ScriptType") do
      "v4.00+" -> acc
      other -> [%Issue{severity: :info, reason: {:script_type, other}} | acc]
    end
  end

  defp check_text_last(acc, s) do
    case List.last(s.formats.events) do
      last when is_binary(last) ->
        if String.downcase(last) == "text",
          do: acc,
          else: [%Issue{severity: :warning, reason: :text_not_last} | acc]

      _ ->
        acc
    end
  end

  # R2: the writer only takes the first three Format: names positionally — if
  # they aren't {Layer|Marked, Start, End}, event_to_chunk/2 raises
  # ArgumentError (Writer.check_chunk_format!/1). Same predicate here, so the
  # diagnostic is visible before a chunk build is even attempted.
  defp check_chunk_format(acc, s) do
    if Writer.chunk_compatible_format?(s.formats.events) do
      acc
    else
      first_three = Enum.take(s.formats.events, 3)
      [%Issue{severity: :error, reason: {:chunk_incompatible_format, first_three}} | acc]
    end
  end

  # R2: a known [Script Info] key in non-canonical case — the writer
  # canonicalizes it silently on write (Writer.canonical_key/1); same key.
  defp check_info_key_case(acc, s) do
    Enum.reduce(s.info, acc, fn
      {:comment, _}, acc ->
        acc

      {k, _}, acc ->
        case Writer.canonical_key(k) do
          ^k ->
            acc

          _ ->
            [
              %Issue{severity: :warning, reason: {:script_info_key_case, k}, target: {:info, k}}
              | acc
            ]
        end
    end)
  end

  defp check_styles(acc, s) do
    Enum.reduce(s.styles, acc, fn st, acc ->
      target = {:style, st.name}

      acc
      |> check_style_name_star(st, target)
      |> check_style_commas(st, target)
      |> check_extra_keys(st.extra, s.formats.styles, target)
    end)
  end

  # R2: Writer.strip_star silently strips the leading `*` when writing a style.
  defp check_style_name_star(acc, st, target) do
    if String.starts_with?(st.name, "*"),
      do: [%Issue{severity: :warning, reason: {:style_name_star, st.name}, target: target} | acc],
      else: acc
  end

  # R2: comma_in_field already covers Event.style/name/effect — Style.name/
  # fontname get the same ';' replacement from the writer (Writer.sanitize/1).
  defp check_style_commas(acc, st, target) do
    [{"Name", st.name}, {"Fontname", st.fontname}]
    |> Enum.reduce(acc, fn {field, val}, acc ->
      if is_binary(val) and String.contains?(val, ","),
        do: [%Issue{severity: :warning, reason: {:comma_in_field, field}, target: target} | acc],
        else: acc
    end)
  end

  defp check_events(acc, s) do
    # Writer.strip_star strips the leading `*` on write (style_line/2) — the written
    # file never has starred style names, so the comparison set must match that.
    style_names = Enum.map(s.styles, &Writer.strip_star(&1.name))
    # B8: a MapSet built once — O(styles) — turns the per-event membership
    # check into O(1) instead of an O(styles) list scan repeated per event
    # (O(events x styles) overall on the old `name in style_names`).
    style_name_set = MapSet.new(style_names)
    # SEC-1: hoisted out of the per-event loop for the same reason as
    # style_name_set above — check_style_ref's miss branch guards on this
    # count on EVERY unresolved event, so recomputing it there would
    # reintroduce an O(events x styles) cost on the miss path.
    styles_count = length(style_names)

    # Memoize the unknown-style hint per distinct missing style name: without
    # it, a document with many events that all miss (even at/under the
    # @max_styles_for_suggestion threshold) recomputes Issue.did_you_mean/2
    # once per event, i.e. O(events x styles). The cache bounds that to
    # O(distinct_missing_names x styles); the threshold above still bounds
    # the styles axis.
    {acc, _hint_cache} =
      s.events
      |> Enum.with_index()
      |> Enum.reduce({acc, %{}}, fn {ev, i}, {acc, hint_cache} ->
        target = {:event, i}

        acc =
          acc
          |> check_timing(ev, target)
          |> check_commas(ev, target)

        {acc, hint_cache} =
          check_style_ref(acc, hint_cache, ev, target, style_names, style_name_set, styles_count)

        acc =
          acc
          |> check_braces(ev, target)
          |> check_raw_newlines(ev, target)
          |> check_extra_keys(ev.extra, s.formats.events, target)

        {acc, hint_cache}
      end)

    acc
  end

  # R1: an extra key that does not occur (case-insensitively) among the
  # output format's names will never pass through the writer's
  # `extra_value/2` (Writer.event_field/2 / Writer.style_field/2 — the
  # fallback is by name from Format: only) — the value is silently lost.
  defp check_extra_keys(acc, extra, format, target) do
    known = format |> Enum.map(&String.downcase/1) |> MapSet.new()

    extra
    |> Map.keys()
    |> Enum.reduce(acc, fn key, acc ->
      if MapSet.member?(known, String.downcase(key)),
        do: acc,
        else: [%Issue{severity: :warning, reason: {:extra_key_lost, key}, target: target} | acc]
    end)
  end

  # R3 (controller ruling): a raw CR/LF in an event's string fields — libass
  # truncates the line at the break (Format: one line per event). The
  # operator needs `ExAss.Text.escape/1` (maps Enter to the functional \N).
  defp check_raw_newlines(acc, ev, target) do
    [{"Text", ev.text}, {"Name", ev.name}, {"Effect", ev.effect}, {"Style", ev.style}]
    |> Enum.reduce(acc, fn {field, val}, acc ->
      if is_binary(val) and String.contains?(val, ["\r", "\n"]),
        do: [%Issue{severity: :warning, reason: {:raw_newline, field}, target: target} | acc],
        else: acc
    end)
  end

  defp check_timing(acc, ev, target) do
    cond do
      is_nil(ev.start) or is_nil(ev.end) ->
        [%Issue{severity: :error, reason: :nil_timing, target: target} | acc]

      ev.start > Time.max_time() or ev.end > Time.max_time() ->
        [
          %Issue{
            severity: :warning,
            reason: {:timing_clamped, max(ev.start, ev.end)},
            target: target
          }
          | acc
        ]

      true ->
        acc
    end
  end

  defp check_commas(acc, ev, target) do
    [{"Style", ev.style}, {"Name", ev.name}, {"Effect", ev.effect}]
    |> Enum.reduce(acc, fn {field, val}, acc ->
      if is_binary(val) and String.contains?(val, ","),
        do: [%Issue{severity: :warning, reason: {:comma_in_field, field}, target: target} | acc],
        else: acc
    end)
  end

  # Above this many styles, computing a jaro-distance "did you mean" against
  # every candidate on EVERY missed event is O(events x styles) — a document
  # with many styles and many events that all miss (e.g. all events
  # reference a style name that doesn't exist) turns into a DoS. Past the
  # threshold, still report the unknown style, just without the suggestion.
  @max_styles_for_suggestion 500

  defp check_style_ref(acc, hint_cache, ev, target, style_names, style_name_set, styles_count) do
    name = Writer.strip_star(ev.style)

    cond do
      MapSet.size(style_name_set) == 0 or MapSet.member?(style_name_set, name) ->
        {acc, hint_cache}

      Map.has_key?(hint_cache, name) ->
        hint = Map.fetch!(hint_cache, name)

        {[
           %Issue{severity: :warning, reason: {:unknown_style, {name, hint}}, target: target}
           | acc
         ], hint_cache}

      true ->
        # Guard on the raw candidate-list length, not the deduplicated set size:
        # `did_you_mean/2` scans `style_names` (the non-deduplicated list), so a
        # document with thousands of same-named `Style:` lines would keep a tiny
        # set but a huge candidate list and bypass the guard otherwise.
        # SEC-1: `styles_count` is `length(style_names)` computed ONCE in
        # check_events/2 — recomputing it here, per event, on every miss would
        # be an O(events x styles) walk of the full style list.
        hint =
          if styles_count > @max_styles_for_suggestion,
            do: nil,
            else: Issue.did_you_mean(name, style_names)

        {[
           %Issue{severity: :warning, reason: {:unknown_style, {name, hint}}, target: target}
           | acc
         ], Map.put(hint_cache, name, hint)}
    end
  end

  defp check_braces(acc, ev, target) do
    open = length(String.split(ev.text, "{")) - 1
    close = length(String.split(ev.text, "}")) - 1

    if open > close,
      do: [%Issue{severity: :warning, reason: :unclosed_brace, target: target} | acc],
      else: acc
  end
end
