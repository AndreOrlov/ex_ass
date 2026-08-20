defmodule ExAss.Event do
  @moduledoc """
  An `[Events]` event. `text` — raw binary, the source of truth (tags are
  parsed lazily, `ExAss.Tags`). `start`/`end` — milliseconds, default `0`:
  there is no silent zero timecode coming from `nil` — a `nil` `start`/`end`
  at write time is an `ArgumentError` (`ExAss.event_to_iodata/2`). In
  practice `start`/`end` are the fields you must always set explicitly;
  everything else has a workable default.

  `read_order` (live delivery) defaults to `nil` — it is assigned by the
  caller, not by this library; libass silently drops a chunk with a
  repeated ReadOrder, so editing an already-sent event requires a fresh
  number (`ExAss.event_to_chunk/2` raises if `read_order` is still `nil`).
  Stable event identity across edits is the consumer's concern.

  ## `extra`

  `extra` holds columns from a non-canonical `[Events]` `Format:` line that
  don't map to one of the typed fields above (a custom field in a
  hand-edited or third-party-produced file). Keys are the column's
  original-case name (trimmed); values are the raw, unparsed field content.
  `extra` round-trips on write: the writer looks a key up
  case-insensitively against the *output* `Format:` line, so a key only
  survives the round trip if it's still present there (the validator's
  `{:extra_key_lost, key}` warns otherwise).

  ## Binary references

  Parsed string fields (`text`, `style`, `name`, `effect`, `extra` values,
  …) are freshly-copied binaries (`:binary.copy/1`, applied once by the
  parser at the end of parsing) — they do NOT reference, and so do not pin
  in memory, the whole source binary that was parsed. A long-lived
  `Event`/`Script` held after parsing only retains the bytes it actually
  uses.
  """

  defstruct type: :dialogue,
            layer: 0,
            start: 0,
            end: 0,
            style: "Default",
            name: "",
            effect: "",
            margin_l: 0,
            margin_r: 0,
            margin_v: 0,
            text: "",
            read_order: nil,
            extra: %{}

  @type event_type :: :dialogue | :comment | :picture | :sound | :movie | :command
  @type t :: %__MODULE__{
          type: event_type,
          layer: integer,
          start: integer | nil,
          end: integer | nil,
          style: binary,
          name: binary,
          effect: binary,
          margin_l: integer,
          margin_r: integer,
          margin_v: integer,
          text: binary,
          read_order: non_neg_integer | nil,
          extra: %{optional(binary) => binary}
        }
end
