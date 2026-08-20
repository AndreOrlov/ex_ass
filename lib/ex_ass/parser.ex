defmodule ExAss.Parser do
  @moduledoc false
  alias ExAss.{Color, Event, Issue, ParseError, Script, Section, Style, Time}

  @ssa_styles_format ~w(Name Fontname Fontsize PrimaryColour SecondaryColour
    TertiaryColour BackColour Bold Italic BorderStyle Outline Shadow Alignment
    MarginL MarginR MarginV AlphaLevel Encoding)

  @event_prefixes %{
    "dialogue:" => :dialogue,
    "comment:" => :comment,
    "dialog:" => :dialogue,
    "picture:" => :picture,
    "sound:" => :sound,
    "movie:" => :movie,
    "command:" => :command
  }

  @known_info_keys Map.new(
                     ~w(ScriptType PlayResX PlayResY WrapStyle ScaledBorderAndShadow Title
       Timer Language Collisions Kerning LayoutResX LayoutResY) ++ ["YCbCr Matrix"],
                     fn k -> {String.downcase(k), k} end
                   )

  defmodule St do
    @moduledoc false
    defstruct section: :none,
              script: nil,
              issues: [],
              line_no: 0,
              track_type: nil,
              ssa: false,
              opts: [],
              styles_plan: nil,
              events_plan: nil,
              events: [],
              styles: [],
              sections: [],
              info: [],
              seen_events: false,
              current_unknown: nil
  end

  @spec parse(term, keyword) :: {:ok, Script.t()} | {:error, ParseError.t()}
  def parse(bin, opts \\ [])

  def parse(bin, opts) when not is_binary(bin),
    do: {:error, parse_error(opts, reason: :not_binary, message: "input is not a binary")}

  # B9a: opt-in, default nil = unlimited (backward-compatible). Checked
  # first — before even the UTF-16 BOM sniff — so an oversized input is
  # rejected without paying for any further inspection of its bytes.
  def parse(bin, opts) when is_binary(bin) do
    case Keyword.get(opts, :max_bytes) do
      n when is_integer(n) and byte_size(bin) > n ->
        {:error, parse_error(opts, reason: {:too_large, byte_size(bin)})}

      _ ->
        parse_within_limit(bin, opts)
    end
  end

  defp parse_within_limit(<<0xFF, 0xFE, _::binary>>, opts),
    do: {:error, parse_error(opts, reason: :utf16_bom)}

  defp parse_within_limit(<<0xFE, 0xFF, _::binary>>, opts),
    do: {:error, parse_error(opts, reason: :utf16_bom)}

  defp parse_within_limit(bin, opts) do
    {bom, bin} =
      case bin do
        <<0xEF, 0xBB, 0xBF, rest::binary>> -> {true, rest}
        _ -> {false, bin}
      end

    {eol, lines, mixed_eol?} = split_lines(bin)

    st = %St{script: %Script{bom: bom, eol: eol}, opts: opts}

    st =
      if mixed_eol?,
        do: %{st | issues: [%Issue{severity: :info, reason: :mixed_line_endings} | st.issues]},
        else: st

    st =
      Enum.reduce(lines, st, fn line, st ->
        handle_line(%{st | line_no: st.line_no + 1}, strip_line_bom(line))
      end)

    script = finalize(st)

    if Keyword.get(opts, :strict, false) and
         Enum.any?(script.issues, &(&1.severity in [:warning, :error])) do
      {:error,
       parse_error(opts,
         reason: {:strict, script.issues},
         message: "strict parse: #{length(script.issues)} issue(s)"
       )}
    else
      {:ok, script}
    end
  end

  # R12: opts[:filename], when a binary, prefixes the ParseError message so
  # errors surfaced through ExAss.parse_file/2 identify the offending file.
  defp parse_error(opts, fields) do
    reason = Keyword.get(fields, :reason)
    line = Keyword.get(fields, :line)
    base = Keyword.get(fields, :message) || Issue.format(%Issue{reason: reason, line: line})

    message =
      case Keyword.get(opts, :filename) do
        f when is_binary(f) -> f <> ": " <> base
        _ -> base
      end

    ParseError.exception(reason: reason, line: line, message: message)
  end

  defp strip_line_bom(<<0xEF, 0xBB, 0xBF, rest::binary>>), do: rest
  defp strip_line_bom(line), do: line

  defp split_lines(bin) do
    crlf = length(:binary.matches(bin, "\r\n"))
    lf = length(:binary.matches(bin, "\n")) - crlf
    cr = length(:binary.matches(bin, "\r")) - crlf

    eol =
      cond do
        crlf >= lf and crlf >= cr -> :crlf
        lf >= cr -> :lf
        true -> :cr
      end

    # E2: :preserve takes the dominant style (above); when more than one
    # style is actually present in the source, that's a lossy choice worth
    # surfacing as a diagnostic.
    mixed? = Enum.count([crlf, lf, cr], &(&1 > 0)) > 1

    lines =
      bin
      |> String.replace("\r\n", "\n")
      |> String.replace("\r", "\n")
      |> String.split("\n")

    {eol, lines, mixed?}
  end

  # --- line dispatcher ---------------------------------------------------------

  defp handle_line(st, ""), do: st

  defp handle_line(st, line) do
    down = String.downcase(line)

    cond do
      prefix?(down, "[script info]") ->
        %{st | section: :info, current_unknown: nil}

      prefix?(down, "[v4+ styles]") ->
        enter_styles(st, :ass)

      prefix?(down, "[v4 styles+]") ->
        unknown_section(st, line, invisible: true)

      prefix?(down, "[v4 styles]") ->
        enter_styles(st, :ssa)

      prefix?(down, "[events]") ->
        %{st | section: :events, seen_events: true, current_unknown: nil}

      String.starts_with?(down, "[") ->
        unknown_section(st, line, invisible: false)

      true ->
        content_line(st, line, down)
    end
  end

  defp prefix?(down, p), do: String.starts_with?(down, p)

  defp enter_styles(st, kind) do
    %{
      st
      | section: :styles,
        ssa: kind == :ssa,
        current_unknown: nil,
        track_type: st.track_type || if(kind == :ass, do: :ass, else: :ssa)
    }
  end

  defp unknown_section(st, line, invisible: invisible?) do
    name = line |> String.trim_leading("[") |> String.split("]") |> hd()

    st = %{
      st
      | section: :unknown,
        current_unknown: name,
        sections: [%Section{name: name, lines: []} | st.sections]
    }

    st =
      if invisible?,
        do: issue(st, :warning, {:invisible_section, "[" <> name <> "]"}),
        else: st

    if st.seen_events,
      do: issue(st, :error, {:unknown_section_after_events, "[" <> name <> "]"}),
      else: st
  end

  # --- section contents -------------------------------------------------------

  defp content_line(%St{section: :info} = st, line, _down) do
    case line do
      ";" <> _ ->
        %{st | info: [{:comment, line} | st.info], track_type: st.track_type}

      _ ->
        case :binary.split(line, ":") do
          [key, value] -> info_pair(st, String.trim(key), String.trim(value))
          _ -> st
        end
    end
  end

  # B5: prepend, not `cur.lines ++ [line]` — O(1) per line instead of O(n);
  # the accumulated order is reversed once in finalize/1, same pattern as
  # info/issues/events/styles below.
  defp content_line(%St{section: :unknown} = st, line, _down) do
    [%Section{} = cur | rest] = st.sections
    %{st | sections: [%{cur | lines: [line | cur.lines]} | rest]}
  end

  defp content_line(%St{section: :styles} = st, line, down) do
    cond do
      String.starts_with?(down, "format:") ->
        plan = parse_format(line)
        st = check_format_dups(st, plan)
        st = if st.styles_plan, do: issue(st, :warning, :format_redefined), else: st
        %{st | styles_plan: plan}

      String.starts_with?(down, "style:") ->
        plan = st.styles_plan || default_styles_plan(st)
        {style, st} = parse_style(st, after_colon(line), plan)
        %{st | styles: [style | st.styles]}

      true ->
        st
    end
  end

  defp content_line(%St{section: :events} = st, line, down) do
    cond do
      String.starts_with?(down, "format:") ->
        plan = parse_format(line)
        st = check_format_dups(st, plan)
        st = if st.events_plan, do: issue(st, :warning, :format_redefined), else: st
        %{st | events_plan: plan}

      prefix = Enum.find(Map.keys(@event_prefixes), &String.starts_with?(down, &1)) ->
        st =
          if prefix == "dialog:",
            do: issue(st, :warning, {:nonstandard_event_prefix, "Dialog:"}),
            else: st

        plan = st.events_plan || Script.canonical_events_format()

        {event, st} =
          parse_event(st, Map.fetch!(@event_prefixes, prefix), after_colon(line), plan)

        %{st | events: [event | st.events]}

      true ->
        st
    end
  end

  # Other sections — lines are skipped.
  defp content_line(st, _line, _down), do: st

  defp parse_event(st, type, rest, plan) do
    frac_mode = Keyword.get(st.opts, :timecode_fraction, :libass)

    {event, st, _rest} =
      Enum.reduce(plan, {%Event{type: type}, st, rest}, fn name, {ev, st, rest} ->
        down = String.downcase(name)

        if down == "text" do
          {%{ev | text: rest}, st, ""}
        else
          {token, rest} = split_field_token(rest)
          {ev, st} = set_event_field(ev, st, down, name, String.trim(token), frac_mode)
          {ev, st, rest}
        end
      end)

    st = check_event_braces(st, event)
    {event, st}
  end

  defp split_field_token(rest) do
    case :binary.split(rest, ",") do
      [t, r] -> {t, r}
      [t] -> {t, ""}
    end
  end

  defp set_event_field(ev, st, "layer", _, v, _), do: {%{ev | layer: to_int(v, 0)}, st}
  defp set_event_field(ev, st, "marked", _, _v, _), do: {ev, st}
  defp set_event_field(ev, st, "start", _, v, mode), do: set_time(ev, st, :start, v, mode)
  defp set_event_field(ev, st, "end", _, v, mode), do: set_time(ev, st, :end, v, mode)

  defp set_event_field(ev, st, "style", _, v, _),
    do: {%{ev | style: String.trim_leading(v, "*")}, st}

  defp set_event_field(ev, st, "name", _, v, _), do: {%{ev | name: v}, st}
  defp set_event_field(ev, st, "actor", _, v, _), do: {%{ev | name: v}, st}
  defp set_event_field(ev, st, "effect", _, v, _), do: {%{ev | effect: v}, st}
  defp set_event_field(ev, st, "marginl", _, v, _), do: {%{ev | margin_l: to_int(v, 0)}, st}
  defp set_event_field(ev, st, "marginr", _, v, _), do: {%{ev | margin_r: to_int(v, 0)}, st}
  defp set_event_field(ev, st, "marginv", _, v, _), do: {%{ev | margin_v: to_int(v, 0)}, st}

  defp set_event_field(ev, st, _down, orig, v, _),
    do: {%{ev | extra: Map.put(ev.extra, orig, v)}, st}

  defp set_time(ev, st, field, raw, mode) do
    st = check_fraction_digits(st, raw)

    case Time.parse(raw, mode) do
      {:ok, ms} -> {Map.put(ev, field, ms), st}
      :error -> {Map.put(ev, field, 0), issue(st, :warning, :bad_timecode)}
    end
  end

  defp check_fraction_digits(st, raw) do
    case Regex.run(~r/[.,](\d+)\s*$/, raw) do
      [_, digits] when byte_size(digits) != 2 ->
        issue(st, :warning, {:timecode_fraction_digits, byte_size(digits)})

      _ ->
        st
    end
  end

  defp check_event_braces(st, event) do
    open = length(String.split(event.text, "{")) - 1
    close = length(String.split(event.text, "}")) - 1
    if open > close, do: issue(st, :warning, :unclosed_brace), else: st
  end

  defp default_styles_plan(%St{ssa: true}), do: @ssa_styles_format
  defp default_styles_plan(_), do: Script.canonical_styles_format()

  # R11: the raw SSA Format plan (TertiaryColour/AlphaLevel/...) is used only
  # while parsing — normalize_ssa_style/2 already folds those into canonical
  # Style fields, so [V4 Styles] docs must write back with the canonical
  # v4.00+ Format:, never the legacy field list (which would round-trip as
  # empty columns for the fields normalization consumed).
  defp output_styles_format(%St{ssa: true}), do: Script.canonical_styles_format()
  defp output_styles_format(st), do: st.styles_plan || Script.canonical_styles_format()

  defp after_colon(line), do: line |> :binary.split(":") |> List.last() |> String.trim_leading()

  defp parse_format(line) do
    line |> after_colon() |> String.split(",") |> Enum.map(&String.trim/1)
  end

  defp check_format_dups(st, plan) do
    plan
    |> Enum.frequencies_by(&String.downcase/1)
    |> Enum.filter(fn {_, n} -> n > 1 end)
    |> Enum.reduce(st, fn {name, _}, st ->
      issue(st, :warning, {:duplicate_format_field, name})
    end)
  end

  defp parse_style(st, rest, plan) do
    parts = String.split(rest, ",")

    st =
      if length(parts) < length(plan),
        do: issue(st, :warning, {:style_arity, {length(parts), length(plan)}}),
        else: st

    style =
      plan
      |> Enum.zip(parts)
      |> Enum.reduce(%Style{}, fn {name, raw}, acc ->
        set_style_field(acc, String.downcase(name), name, String.trim(raw))
      end)

    if st.ssa, do: normalize_ssa_style(st, style), else: {style, st}
  end

  defp set_style_field(s, "name", _, v), do: %{s | name: String.trim_leading(v, "*")}
  defp set_style_field(s, "fontname", _, v), do: %{s | fontname: v}
  defp set_style_field(s, "fontsize", _, v), do: %{s | fontsize: to_float(v, s.fontsize)}

  defp set_style_field(s, "primarycolour", _, v),
    do: %{s | primary_colour: to_color(v, s.primary_colour)}

  defp set_style_field(s, "secondarycolour", _, v),
    do: %{s | secondary_colour: to_color(v, s.secondary_colour)}

  defp set_style_field(s, "outlinecolour", _, v),
    do: %{s | outline_colour: to_color(v, s.outline_colour)}

  defp set_style_field(s, "tertiarycolour", _, v),
    do: %{s | outline_colour: to_color(v, s.outline_colour)}

  defp set_style_field(s, "backcolour", _, v), do: %{s | back_colour: to_color(v, s.back_colour)}
  defp set_style_field(s, "bold", _, v), do: %{s | bold: to_int(v, s.bold)}
  defp set_style_field(s, "italic", _, v), do: %{s | italic: to_int(v, s.italic)}
  defp set_style_field(s, "underline", _, v), do: %{s | underline: to_int(v, s.underline)}
  defp set_style_field(s, "strikeout", _, v), do: %{s | strikeout: to_int(v, s.strikeout)}
  defp set_style_field(s, "scalex", _, v), do: %{s | scale_x: to_float(v, s.scale_x)}
  defp set_style_field(s, "scaley", _, v), do: %{s | scale_y: to_float(v, s.scale_y)}
  defp set_style_field(s, "spacing", _, v), do: %{s | spacing: to_float(v, s.spacing)}
  defp set_style_field(s, "angle", _, v), do: %{s | angle: to_float(v, s.angle)}
  defp set_style_field(s, "borderstyle", _, v), do: %{s | border_style: to_int(v, s.border_style)}
  defp set_style_field(s, "outline", _, v), do: %{s | outline: to_float(v, s.outline)}
  defp set_style_field(s, "shadow", _, v), do: %{s | shadow: to_float(v, s.shadow)}
  defp set_style_field(s, "alignment", _, v), do: %{s | alignment: to_int(v, s.alignment)}
  defp set_style_field(s, "marginl", _, v), do: %{s | margin_l: to_int(v, s.margin_l)}
  defp set_style_field(s, "marginr", _, v), do: %{s | margin_r: to_int(v, s.margin_r)}
  defp set_style_field(s, "marginv", _, v), do: %{s | margin_v: to_int(v, s.margin_v)}
  defp set_style_field(s, "encoding", _, v), do: %{s | encoding: to_int(v, s.encoding)}
  defp set_style_field(s, "alphalevel", orig, v), do: %{s | extra: Map.put(s.extra, orig, v)}
  defp set_style_field(s, _down, orig, v), do: %{s | extra: Map.put(s.extra, orig, v)}

  defp to_int(v, default) do
    case Integer.parse(String.trim(v)) do
      {n, _} -> n
      :error -> default
    end
  end

  defp to_float(v, default) do
    case Float.parse(String.trim(v)) do
      {f, _} -> f
      :error -> to_int(v, default) * 1.0
    end
  end

  defp to_color(v, default) do
    case Color.parse(v) do
      {c, _} -> c
      :error -> default
    end
  end

  # SSA → v4.00+ (spec, "SSA: upgrade on read")
  @ssa_align %{1 => 1, 2 => 2, 3 => 3, 5 => 7, 6 => 8, 7 => 9, 9 => 4, 10 => 5, 11 => 6}

  defp normalize_ssa_style(st, style) do
    align = Map.get(@ssa_align, style.alignment, style.alignment)

    {alpha_issues, style} =
      case Map.pop(style.extra, "AlphaLevel") do
        {nil, extra} ->
          {[], %{style | extra: extra}}

        {raw, extra} ->
          a = to_int(raw, 0)

          {["AlphaLevel #{raw} applied to colours"],
           %{
             style
             | extra: extra,
               primary_colour: %{style.primary_colour | a: a},
               secondary_colour: %{style.secondary_colour | a: a},
               outline_colour: %{style.outline_colour | a: a}
           }}
      end

    style = %{style | alignment: align, back_colour: %{style.back_colour | a: 0x80}}

    st =
      issue(st, :info, {:ssa_normalized, "alignment #{style.alignment}, BackColour alpha 0x80"})

    st = Enum.reduce(alpha_issues, st, &issue(&2, :info, {:ssa_normalized, &1}))
    {style, st}
  end

  defp info_pair(st, key, value) do
    down = String.downcase(key)
    known? = Map.has_key?(@known_info_keys, down)

    # B7: `key` is a sub-binary of the source line — these two issue reasons
    # are retained on `script.issues`, unlike the struct fields the parser
    # copies in finalize/1, so :binary.copy/1 here too (consistent with
    # copy_info/copy_style/copy_event/copy_section) keeps a long-lived
    # Script from pinning the whole source binary via an issue reason.
    st =
      case Map.get(@known_info_keys, down) do
        nil -> st
        ^key -> st
        _canonical -> issue(st, :warning, {:script_info_key_case, :binary.copy(key)})
      end

    st =
      if known? and
           Enum.any?(st.info, fn
             {k, _} when is_binary(k) -> String.downcase(k) == down
             _ -> false
           end),
         do: issue(st, :warning, {:duplicate_info_key, :binary.copy(key)}),
         else: st

    st = %{st | info: [{key, value} | st.info]}

    if down == "scripttype" and script_type_v4_plus?(value),
      do: %{st | track_type: :ass},
      else: st
  end

  # parse_script_type, ass.c:848: strip the '+', check for a "4.00" tail
  defp script_type_v4_plus?(value) do
    v = value |> String.trim() |> String.downcase()
    v = if String.ends_with?(v, "+"), do: binary_part(v, 0, byte_size(v) - 1), else: v
    String.ends_with?(v, "4.00")
  end

  defp issue(st, severity, reason) do
    %{st | issues: [%Issue{severity: severity, reason: reason, line: st.line_no} | st.issues]}
  end

  defp finalize(st) do
    st =
      if st.track_type == nil,
        do: issue(st, :error, :no_track_type),
        else: st

    formats = %{
      styles: output_styles_format(st),
      events: st.events_plan || Script.canonical_events_format()
    }

    %{
      st.script
      | info: st.info |> Enum.reverse() |> Enum.map(&copy_info/1),
        styles: st.styles |> Enum.reverse() |> Enum.map(&copy_style/1),
        events: st.events |> Enum.reverse() |> Enum.map(&copy_event/1),
        sections:
          st.sections
          |> Enum.reverse()
          |> Enum.map(&reverse_section_lines/1)
          |> Enum.map(&copy_section/1),
        issues: Enum.reverse(st.issues),
        formats: %{
          styles: Enum.map(formats.styles, &copy_bin/1),
          events: Enum.map(formats.events, &copy_bin/1)
        }
    }
  end

  defp reverse_section_lines(%Section{} = sec), do: %{sec | lines: Enum.reverse(sec.lines)}

  # B7: every string field surviving to the final Script is a sub-binary of
  # whatever binary split_lines/1 produced (the source file itself, or its
  # EOL-normalized copy) — an app that keeps a Script/Event around after
  # parsing would otherwise keep the WHOLE source alive via that reference.
  # :binary.copy/1 snaps each into its own small allocation exactly once,
  # here at the end, on the values that are actually retained — never on
  # the transient intermediates used only while parsing.
  defp copy_bin(b) when is_binary(b), do: :binary.copy(b)
  defp copy_bin(other), do: other

  defp copy_info({:comment, raw}), do: {:comment, copy_bin(raw)}
  defp copy_info({k, v}), do: {copy_bin(k), copy_bin(v)}

  defp copy_extra(extra), do: Map.new(extra, fn {k, v} -> {copy_bin(k), copy_bin(v)} end)

  defp copy_style(%Style{} = st) do
    %{st | name: copy_bin(st.name), fontname: copy_bin(st.fontname), extra: copy_extra(st.extra)}
  end

  defp copy_event(%Event{} = ev) do
    %{
      ev
      | style: copy_bin(ev.style),
        name: copy_bin(ev.name),
        effect: copy_bin(ev.effect),
        text: copy_bin(ev.text),
        extra: copy_extra(ev.extra)
    }
  end

  defp copy_section(%Section{} = sec),
    do: %{sec | name: copy_bin(sec.name), lines: Enum.map(sec.lines, &copy_bin/1)}
end
