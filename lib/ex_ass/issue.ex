defmodule ExAss.Issue do
  @moduledoc """
  A parser/validator diagnostic. Machine-readable fields (`reason`,
  `target`) — for UI and pattern matching; prose — lazily, via `format/1`.
  Do not parse `message` — match on `reason`.
  """

  defstruct severity: :warning,
            category: :compat,
            reason: nil,
            target: nil,
            line: nil,
            column: nil,
            data: nil

  @type t :: %__MODULE__{
          severity: :info | :warning | :error,
          category: atom,
          reason: atom | {atom, term},
          target: {:event, non_neg_integer} | {:style, binary} | {:info, binary} | nil,
          line: pos_integer | nil,
          column: pos_integer | nil,
          data: term
        }

  @spec format(t) :: binary
  def format(%__MODULE__{} = i) do
    reason_text(i.reason) <> location(i)
  end

  defp location(%{line: nil}), do: ""
  defp location(%{line: l, column: nil}), do: " (line #{l})"
  defp location(%{line: l, column: c}), do: " (line #{l}, column #{c})"

  defp reason_text({:timecode_fraction_digits, n}),
    do: "timecode fraction has #{n} digit(s); libass reads exactly two as centiseconds ×10"

  defp reason_text(:bad_timecode), do: "malformed timecode; libass would read 0"
  defp reason_text(:missing_playres), do: "PlayResX/PlayResY missing; libass assumes 384x288"

  defp reason_text(:no_track_type),
    do: "neither [V4+ Styles] nor ScriptType: v4.00+ present; libass returns NULL for this file"

  defp reason_text({:comma_in_field, field}),
    do: "comma in #{field} replaced with ';' — libass would truncate the field"

  defp reason_text(:unclosed_brace), do: "unclosed '{' — libass renders the block as plain text"

  defp reason_text({:unknown_section_after_events, name}),
    do: "section #{name} after [Events] — libass parses its lines as events"

  defp reason_text({:script_info_key_case, key}),
    do: "Script Info key #{inspect(key)} in non-canonical case — libass matches case-sensitively"

  defp reason_text(:format_redefined), do: "Format: redefined mid-section; last one wins on write"

  defp reason_text({:extra_key_lost, key}),
    do: "extra field #{inspect(key)} not present in output Format: — value will be lost"

  defp reason_text({:duplicate_format_field, name}), do: "duplicate #{inspect(name)} in Format:"

  defp reason_text({:nonstandard_event_prefix, p}),
    do: "#{p} — libass ignores this event prefix"

  defp reason_text({:invisible_section, name}),
    do: "#{name} — libass does not match this section header; track type will not be set by it"

  defp reason_text(:utf16_bom),
    do: "file is UTF-16; re-encode to UTF-8 (libass cannot read it either)"

  defp reason_text({:ssa_normalized, what}), do: "SSA style normalized to v4.00+: #{what}"
  defp reason_text({:duplicate_info_key, key}), do: "duplicate Script Info key #{inspect(key)}"

  defp reason_text(:text_not_last),
    do: "Text is not the last field in Format: — libass swallows the rest of the line into Text"

  defp reason_text({:unknown_style, {name, suggestion}}) do
    base = "event references unknown style #{inspect(name)}"
    if suggestion, do: base <> ". Did you mean #{inspect(suggestion)}?", else: base
  end

  defp reason_text(:nil_timing), do: "event start/end is nil; assign times before writing a file"

  defp reason_text({:style_arity, {got, want}}),
    do: "style line has #{got} fields, Format: declares #{want}"

  defp reason_text({:chunk_incompatible_format, first_three}),
    do:
      "Format: #{inspect(first_three)} — first three names must be " <>
        "{Layer|Marked, Start, End} for event_to_chunk/2 to build a chunk"

  defp reason_text({:style_name_star, name}),
    do:
      "style name #{inspect(name)} starts with '*' — writer strips it on write; " <>
        "events must reference the stripped name"

  defp reason_text({:raw_newline, field}),
    do: "raw CR/LF in #{field} — libass truncates the line at the line break; use \\N instead"

  defp reason_text({:script_type, other}),
    do: "ScriptType is #{inspect(other)}, not \"v4.00+\""

  defp reason_text({:timing_clamped, ms}),
    do:
      "event time #{ms}ms exceeds the max representable ASS timecode " <>
        "(#{ExAss.Time.max_time()}ms); clamped on write"

  defp reason_text(:mixed_line_endings),
    do: "mixed line endings (CRLF/LF/CR); the dominant style is used, :preserve follows it"

  defp reason_text({:too_large, bytes}),
    do: "input is #{bytes} byte(s), over the configured :max_bytes limit"

  defp reason_text(other), do: inspect(other)

  @spec did_you_mean(binary, [binary]) :: binary | nil
  def did_you_mean(input, candidates) do
    {best, score} =
      candidates
      |> Enum.map(&{&1, String.jaro_distance(input, &1)})
      |> Enum.max_by(fn {_, s} -> s end, fn -> {nil, 0.0} end)

    if score >= 0.77, do: best, else: nil
  end
end
