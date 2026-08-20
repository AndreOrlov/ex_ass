defmodule ExAss.Style do
  @moduledoc """
  A `[V4+ Styles]` style. `italic`/`underline`/`strikeout` are boolean
  flags (`-1` = on, `0` = off), NOT `true`/`false`. `bold` carries the same
  boolean convention (`-1` = bold) but is special: an inline `\\b` tag with
  a value `>= 100` sets a numeric font weight instead, so `bold` is not
  purely boolean at the tag level even though the style field is.

  All fields have a default (see `defstruct` below) — a bare `%Style{}` is
  already a valid, readable style at 1920×1080 (libass's own fallback —
  Arial 18 — is unreadable at 1080p). Nothing is required to be set; the
  only fields worth overriding for a specific look are typically `name`
  (referenced by `Event.style`), `fontname`/`fontsize`, and the four
  `*_colour` fields.

  ## `extra`

  `extra` holds columns from a non-canonical `[V4+ Styles]` `Format:` line
  that don't map to one of the typed fields above (for example, a
  hand-edited file with a custom column, or a legacy `AlphaLevel` column
  left over from `[V4 Styles]` normalization). Keys are the column's
  original-case name (trimmed); values are the raw, unparsed field content.
  `extra` round-trips on write: the writer looks a key up
  case-insensitively against the *output* `Format:` line, so a key only
  survives the round trip if it's still present there (the validator's
  `{:extra_key_lost, key}` warns otherwise).
  """
  alias ExAss.Color

  defstruct name: "Default",
            fontname: "Arial",
            fontsize: 48.0,
            primary_colour: %Color{r: 255, g: 255, b: 255, a: 0},
            secondary_colour: %Color{r: 255, g: 0, b: 0, a: 0},
            outline_colour: %Color{r: 0, g: 0, b: 0, a: 0},
            back_colour: %Color{r: 0, g: 0, b: 0, a: 128},
            bold: 0,
            italic: 0,
            underline: 0,
            strikeout: 0,
            scale_x: 100.0,
            scale_y: 100.0,
            spacing: 0.0,
            angle: 0.0,
            border_style: 1,
            outline: 2.0,
            shadow: 1.0,
            alignment: 2,
            margin_l: 20,
            margin_r: 20,
            margin_v: 20,
            encoding: 1,
            extra: %{}

  @type t :: %__MODULE__{
          name: binary,
          fontname: binary,
          fontsize: float,
          primary_colour: Color.t(),
          secondary_colour: Color.t(),
          outline_colour: Color.t(),
          back_colour: Color.t(),
          bold: integer,
          italic: integer,
          underline: integer,
          strikeout: integer,
          scale_x: float,
          scale_y: float,
          spacing: float,
          angle: float,
          border_style: integer,
          outline: float,
          shadow: float,
          alignment: integer,
          margin_l: integer,
          margin_r: integer,
          margin_v: integer,
          encoding: integer,
          extra: %{optional(binary) => binary}
        }
end
