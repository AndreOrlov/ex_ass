defmodule ExAss.Writer do
  @moduledoc false
  alias ExAss.{Color, Event, Script, Style, Time}

  @canonical_info_case Map.new(
                         ~w(ScriptType PlayResX PlayResY WrapStyle ScaledBorderAndShadow Title
       Timer Language Collisions Kerning LayoutResX LayoutResY) ++ ["YCbCr Matrix"],
                         fn k -> {String.downcase(k), k} end
                       )

  @required_info [
    {"ScriptType", "v4.00+"},
    {"PlayResX", "1920"},
    {"PlayResY", "1080"}
  ]

  @spec header_to_iodata(Script.t(), keyword) :: iodata
  def header_to_iodata(%Script{} = s, opts \\ []) do
    eol = eol_bin(Keyword.get(opts, :eol, :crlf), s)
    bom = if Keyword.get(opts, :bom, s.bom), do: "﻿", else: ""

    # B6: an Info value is a caller-controlled binary too — neutralize a raw
    # CR/LF in it (it could otherwise inject a fake header/section line into
    # [Script Info]). Unlike Name/Style/Effect fields, an Info value is NOT
    # comma-delimited (it runs to end of line, no field splitting) — commas
    # are legal there, so `sanitize/1` (which also maps `,` -> `;`) must NOT
    # be used here, only `neutralize_eol/1`. Regression: an earlier revision
    # used `sanitize/1` and silently corrupted `Title: Foo, Bar` into
    # `Title: Foo; Bar` on every write.
    #
    # C2: the KEY of a hand-built {k, v} entry is caller-controlled too —
    # `canonical_key/1` is a pure lookup that returns an unrecognized key
    # verbatim, with zero sanitization. A key containing a raw CR/LF could
    # inject a fake record just as easily as a raw value could, so it gets
    # the same `neutralize_eol/1` treatment.
    info_lines =
      s.info
      |> info_with_required()
      |> Enum.map(fn
        {:comment, raw} -> [neutralize_eol(raw), eol]
        {k, v} -> [neutralize_eol(canonical_key(k)), ": ", neutralize_eol(v), eol]
      end)

    # B6: an unknown section's name and lines are caller-controlled binaries
    # too (e.g. hand-built via %Section{}, or round-tripped from a hostile
    # source) — neutralize a raw CR/LF in both, or a value like
    # "X]\nDialogue: fake" could inject a spoofed section header or event
    # line into the output stream. Parsed content never has an embedded
    # CR/LF (split_lines/1 in the parser breaks on it), so this only affects
    # hand-built structs, not the parse -> write round trip.
    section_lines =
      Enum.map(s.sections, fn sec ->
        [
          eol,
          "[",
          neutralize_eol(sec.name),
          "]",
          eol,
          Enum.map(sec.lines, &[neutralize_eol(&1), eol])
        ]
      end)

    style_lines = Enum.map(s.styles, &[style_line(&1, s.formats.styles), eol])

    # C1: a Format: field name is a caller-controlled binary too (formats
    # are hand-buildable, or round-tripped from a hostile source) — a name
    # ending in "Text\r\nDialogue: ..." could inject a fake record into the
    # Format: line itself, the same attack class B6 already closed for
    # Section.name/.lines. Field names are comma-delimited (like Style/Event
    # fields), so `sanitize/1` — comma -> ';' plus EOL neutralization — is
    # the consistent choice, not the value-only `neutralize_eol/1` used for
    # Info values above.
    [
      bom,
      "[Script Info]",
      eol,
      info_lines,
      section_lines,
      eol,
      "[V4+ Styles]",
      eol,
      "Format: ",
      s.formats.styles |> Enum.map(&sanitize/1) |> Enum.intersperse(", "),
      eol,
      style_lines,
      eol,
      "[Events]",
      eol,
      "Format: ",
      s.formats.events |> Enum.map(&sanitize/1) |> Enum.intersperse(", "),
      eol
    ]
  end

  @doc false
  def info_with_required(info) do
    have = for {k, _} <- info, is_binary(k), into: MapSet.new(), do: String.downcase(k)

    missing =
      Enum.reject(@required_info, fn {k, _} -> MapSet.member?(have, String.downcase(k)) end)

    missing ++ info
  end

  @doc false
  def canonical_key(k), do: Map.get(@canonical_info_case, String.downcase(k), k)

  @doc false
  def style_line(%Style{} = st, format) do
    ["Style: ", format |> Enum.map(&style_field(st, &1)) |> Enum.intersperse(",")]
  end

  @doc false
  def extra_value(extra, down_name) do
    Enum.find_value(extra, "", fn {k, v} ->
      if String.downcase(k) == down_name, do: sanitize(v)
    end)
  end

  # B6: a raw CR/LF in a single-line ASS record is never representable — it
  # would start a new "line" that a naive consumer (or a hostile one) could
  # spoof into a fake Format: field or a whole new Dialogue record. Mapped to
  # the ASS hard line break \N instead of being dropped, so the value stays
  # visible rather than silently truncated.
  @doc false
  def neutralize_eol(v), do: String.replace(v, ~r/\r\n|\r|\n/, "\\N")

  @doc false
  def sanitize(v), do: v |> neutralize_eol() |> String.replace(",", ";")

  @doc false
  def strip_star(v), do: String.trim_leading(v, "*")

  @doc false
  def format_float(f) when is_float(f) do
    t = trunc(f)
    if t == f, do: Integer.to_string(t), else: Float.to_string(f)
  end

  def format_float(i) when is_integer(i), do: Integer.to_string(i)

  # Star-stripped, comma-sanitized name — shared by Style.name and Event.style.
  @doc false
  def format_name(v), do: v |> strip_star() |> sanitize()

  # Flat name -> {struct key, formatter capture} table (data, not branching),
  # so dispatch stays a single map lookup instead of one long case with a
  # clause per field. Module attributes only accept literal &Mod.fun/arity
  # captures (no inline closures), hence the two-step {field, formatter} shape.
  @style_field_table %{
    "name" => {:name, &__MODULE__.format_name/1},
    "fontname" => {:fontname, &__MODULE__.sanitize/1},
    "fontsize" => {:fontsize, &__MODULE__.format_float/1},
    "primarycolour" => {:primary_colour, &Color.to_style/1},
    "secondarycolour" => {:secondary_colour, &Color.to_style/1},
    "outlinecolour" => {:outline_colour, &Color.to_style/1},
    "backcolour" => {:back_colour, &Color.to_style/1},
    "bold" => {:bold, &Integer.to_string/1},
    "italic" => {:italic, &Integer.to_string/1},
    "underline" => {:underline, &Integer.to_string/1},
    "strikeout" => {:strikeout, &Integer.to_string/1},
    "scalex" => {:scale_x, &__MODULE__.format_float/1},
    "scaley" => {:scale_y, &__MODULE__.format_float/1},
    "spacing" => {:spacing, &__MODULE__.format_float/1},
    "angle" => {:angle, &__MODULE__.format_float/1},
    "borderstyle" => {:border_style, &Integer.to_string/1},
    "outline" => {:outline, &__MODULE__.format_float/1},
    "shadow" => {:shadow, &__MODULE__.format_float/1},
    "alignment" => {:alignment, &Integer.to_string/1},
    "marginl" => {:margin_l, &Integer.to_string/1},
    "marginr" => {:margin_r, &Integer.to_string/1},
    "marginv" => {:margin_v, &Integer.to_string/1},
    "encoding" => {:encoding, &Integer.to_string/1}
  }

  defp style_field(st, name) do
    down = String.downcase(name)

    case Map.fetch(@style_field_table, down) do
      {:ok, {field, formatter}} -> formatter.(Map.fetch!(st, field))
      :error -> extra_value(st.extra, down)
    end
  end

  @doc false
  def eol_bin(:crlf, _), do: "\r\n"
  def eol_bin(:lf, _), do: "\n"
  def eol_bin(:cr, _), do: "\r"
  def eol_bin(:preserve, %Script{eol: e}), do: eol_bin(e, nil)

  @spec event_to_iodata(Event.t(), [binary]) :: iodata
  def event_to_iodata(%Event{start: s, end: e}, _fmt) when is_nil(s) or is_nil(e) do
    raise ArgumentError,
          "event start/end is nil; assign times (ms) before writing a Dialogue line"
  end

  def event_to_iodata(%Event{} = ev, format) when is_list(format) do
    [
      type_prefix(ev.type),
      ": ",
      format |> Enum.map(&event_field(ev, &1)) |> Enum.intersperse(",")
    ]
  end

  defp type_prefix(:dialogue), do: "Dialogue"
  defp type_prefix(:comment), do: "Comment"
  defp type_prefix(:picture), do: "Picture"
  defp type_prefix(:sound), do: "Sound"
  defp type_prefix(:movie), do: "Movie"
  defp type_prefix(:command), do: "Command"

  # "Marked" ignores the event entirely — Marked=N never round-trips (R1),
  # the writer always emits the literal libass expects. :layer is an
  # arbitrary already-present field; marked_value/1 discards it.
  @doc false
  def marked_value(_), do: "Marked=0"

  # Same {field, formatter} table approach as @style_field_table above.
  @event_field_table %{
    "layer" => {:layer, &Integer.to_string/1},
    "marked" => {:layer, &__MODULE__.marked_value/1},
    "start" => {:start, &Time.format/1},
    "end" => {:end, &Time.format/1},
    "style" => {:style, &__MODULE__.format_name/1},
    "name" => {:name, &__MODULE__.sanitize/1},
    "actor" => {:name, &__MODULE__.sanitize/1},
    "marginl" => {:margin_l, &Integer.to_string/1},
    "marginr" => {:margin_r, &Integer.to_string/1},
    "marginv" => {:margin_v, &Integer.to_string/1},
    "effect" => {:effect, &__MODULE__.sanitize/1},
    # Text keeps commas verbatim (it's the last field — carrier of truth) but
    # a raw CR/LF still can't survive a single-line record: B6 neutralizes it
    # to \N here, in the write path only; the stored Event.text is untouched.
    "text" => {:text, &__MODULE__.neutralize_eol/1}
  }

  @doc false
  def event_field(ev, name) do
    down = String.downcase(name)

    case Map.fetch(@event_field_table, down) do
      {:ok, {field, formatter}} -> formatter.(Map.fetch!(ev, field))
      :error -> extra_value(ev.extra, down)
    end
  end

  @spec to_iodata(Script.t(), keyword) ::
          iodata | {:ok, iodata} | {:error, ExAss.WriteError.t()}
  def to_iodata(%Script{} = s, opts \\ []) do
    if Keyword.get(opts, :strict, false) do
      to_iodata_strict(s, opts)
    else
      to_iodata_lenient(s, opts)
    end
  end

  # conv2 strict-nil-timing-swallows-other-issues: strict mode must return the
  # FULL validate/1 issue list, not just nil timing — so it goes straight to
  # Validator.validate/1 instead of checking nil_timing_issues/1 first.
  # check_timing/3 emits the identical :nil_timing issue validate/1 would, so
  # nothing is lost by skipping the nil_timing-only fast path here.
  defp to_iodata_strict(%Script{} = s, opts) do
    case Enum.filter(ExAss.Validator.validate(s), &(&1.severity in [:warning, :error])) do
      [] -> {:ok, do_to_iodata(s, opts)}
      issues -> {:error, ExAss.WriteError.exception(issues: issues)}
    end
  end

  # Non-strict mode intentionally reports nothing except the always-fatal
  # nil-timing case (A1) — the fast path here is deliberate, not an oversight.
  defp to_iodata_lenient(%Script{} = s, opts) do
    case nil_timing_issues(s) do
      [] -> do_to_iodata(s, opts)
      issues -> {:error, ExAss.WriteError.exception(issues: issues)}
    end
  end

  # A1: event_to_iodata/2 raises ArgumentError on nil start/end (its
  # documented raising behavior, unchanged) — but to_iodata/2 must not crash
  # in non-strict mode either, so nil timing is checked unconditionally,
  # before the :strict branch, and reported the same way strict validation
  # would (Validator.check_timing/3 emits the identical :nil_timing issue).
  defp nil_timing_issues(%Script{events: events}) do
    events
    |> Enum.with_index()
    |> Enum.filter(fn {ev, _i} -> is_nil(ev.start) or is_nil(ev.end) end)
    |> Enum.map(fn {_ev, i} ->
      %ExAss.Issue{severity: :error, reason: :nil_timing, target: {:event, i}}
    end)
  end

  defp do_to_iodata(%Script{} = s, opts) do
    eol = eol_bin(Keyword.get(opts, :eol, :crlf), s)

    [
      header_to_iodata(s, opts),
      Enum.map(s.events, &[event_to_iodata(&1, s.formats.events), eol])
    ]
  end

  @spec to_string(Script.t(), keyword) :: binary | {:ok, binary} | {:error, ExAss.WriteError.t()}
  def to_string(%Script{} = s, opts) do
    case to_iodata(s, opts) do
      {:ok, io} -> {:ok, IO.iodata_to_binary(io)}
      {:error, _} = err -> err
      io -> IO.iodata_to_binary(io)
    end
  end

  @spec event_to_chunk(Event.t(), [binary]) :: iodata
  def event_to_chunk(%Event{read_order: nil}, _format) do
    raise ArgumentError,
          "event.read_order is nil: ReadOrder is assigned by the caller. " <>
            "libass silently drops a chunk with a repeated ReadOrder — an edited " <>
            "event needs a fresh number (see spec, \"Chunk Protocol\")"
  end

  def event_to_chunk(%Event{} = ev, format) when is_list(format) do
    check_chunk_format!(format)

    tail = format |> Enum.drop(3) |> Enum.map(&event_field(ev, &1))

    Enum.intersperse(
      [Integer.to_string(ev.read_order), Integer.to_string(ev.layer) | tail],
      ","
    )
  end

  # R2: shared with ExAss.Validator (check_chunk_format/2) — the "same thing
  # the writer would do" rule, except validate/1 reports an issue, while
  # here it's a raise on the actual attempt to build a chunk.
  @doc false
  @spec chunk_compatible_format?([binary]) :: boolean
  def chunk_compatible_format?(format) do
    case Enum.map(Enum.take(format, 3), &String.downcase/1) do
      [first, "start", "end"] when first in ["layer", "marked"] -> true
      _ -> false
    end
  end

  defp check_chunk_format!(format) do
    if chunk_compatible_format?(format) do
      :ok
    else
      other = Enum.map(Enum.take(format, 3), &String.downcase/1)

      raise ArgumentError,
            "cannot build a chunk from Format: #{inspect(other)} — libass " <>
              "positionally skips the first three names (Layer|Marked, Start, End); " <>
              "ass.c:1350"
    end
  end
end
