defmodule ExAss.Color do
  @moduledoc """
  An ASS color. **Alpha is stored as in the file: 0 — opaque, 255 —
  transparent. Never inverted anywhere** (inverting it at a boundary is a
  perennial source of confusion, see the "Domain types" spec).

  File format `&HAABBGGRR`; accepts everything libass accepts
  (`parse_color_header`): `&H…`, `0x…`, signed decimal, wraps modulo 2^32.
  """

  defstruct r: 0, g: 0, b: 0, a: 0
  @type t :: %__MODULE__{r: 0..255, g: 0..255, b: 0..255, a: 0..255}

  @doc """
  Parses a color from the head of `bin` — as libass's `parse_color_header`
  would: `&H…`, `0x…`, or a signed/unsigned decimal, wrapping modulo 2^32.
  Alpha lands in `t.a` exactly as encoded (0 opaque, 255 transparent — never
  inverted).

  Returns `{color, rest}` on success, where `rest` is everything after the
  color (including a trailing `&`, already stripped) — or `:error` if `bin`
  doesn't start with a parseable color.

      iex> ExAss.Color.parse("&H000000FF&")
      {%ExAss.Color{a: 0, b: 0, g: 0, r: 255}, ""}
  """
  @spec parse(binary) :: {t, binary} | :error
  def parse(bin) when is_binary(bin) do
    bin = String.trim_leading(bin)

    {sign, bin} =
      case bin do
        <<?-, r::binary>> -> {-1, r}
        <<?+, r::binary>> -> {1, r}
        _ -> {1, bin}
      end

    {hex?, bin} = strip_prefix(bin, false)

    case Integer.parse(bin, if(hex?, do: 16, else: 10)) do
      {v, rest} ->
        v = Integer.mod(sign * v, 0x100000000)

        rest =
          case rest do
            <<?&, r::binary>> -> r
            r -> r
          end

        {from_file_value(v), rest}

      :error ->
        :error
    end
  end

  # libass: skip any leading '&' and 'H'/'h'; their presence => hex; otherwise "0x" => hex
  defp strip_prefix(<<c, rest::binary>>, _) when c in [?&, ?H, ?h], do: strip_prefix(rest, true)
  defp strip_prefix(<<"0x", rest::binary>>, false), do: {true, rest}
  defp strip_prefix(<<"0X", rest::binary>>, false), do: {true, rest}
  defp strip_prefix(bin, hex?), do: {hex?, bin}

  @doc """
  Like `parse/1`, but requires the whole (trimmed) input to be the color —
  raises `ArgumentError` on trailing garbage or on an unparseable input.

      iex> ExAss.Color.parse!("&H000000FF&")
      %ExAss.Color{a: 0, b: 0, g: 0, r: 255}
  """
  @spec parse!(binary) :: t
  def parse!(bin) do
    case parse(bin) do
      {color, rest} ->
        if String.trim(rest) == "",
          do: color,
          else: raise(ArgumentError, "trailing garbage after color: #{inspect(rest)}")

      :error ->
        raise ArgumentError, "invalid ASS color: #{inspect(bin)}"
    end
  end

  # v — the integer from the file, in AABBGGRR order
  defp from_file_value(v) do
    %__MODULE__{
      a: Bitwise.band(Bitwise.bsr(v, 24), 0xFF),
      b: Bitwise.band(Bitwise.bsr(v, 16), 0xFF),
      g: Bitwise.band(Bitwise.bsr(v, 8), 0xFF),
      r: Bitwise.band(v, 0xFF)
    }
  end

  @doc """
  Style-line format `&HAABBGGRR` — for a `[V4+ Styles]` `Style:` line's
  color fields (`PrimaryColour`, `SecondaryColour`, `OutlineColour`,
  `BackColour`), where alpha is part of the field.

      iex> ExAss.Color.to_style(%ExAss.Color{r: 255, g: 0, b: 0, a: 0})
      "&H000000FF"
  """
  @spec to_style(t) :: binary
  def to_style(%__MODULE__{} = c),
    do: "&H" <> hex2(c.a) <> hex2(c.b) <> hex2(c.g) <> hex2(c.r)

  @doc """
  Inline override-tag format `&HBBGGRR&` — for tags like `\\1c`, `\\2c`,
  `\\3c`, `\\4c` (event text). Alpha is dropped; set it separately with
  `\\1a`/`\\2a`/`\\3a`/`\\4a`/`\\alpha`.

      iex> ExAss.Color.to_override(%ExAss.Color{r: 255, g: 0, b: 0, a: 0})
      "&H0000FF&"
  """
  @spec to_override(t) :: binary
  def to_override(%__MODULE__{} = c),
    do: "&H" <> hex2(c.b) <> hex2(c.g) <> hex2(c.r) <> "&"

  @doc """
  Signed-decimal SSA numeric form (legacy `[V4 Styles]` fields like
  `PrimaryColour`/`AlphaLevel`-adjacent colors) — same `AABBGGRR` bit layout
  as `to_style/1`, encoded as a plain decimal integer.

      iex> ExAss.Color.to_ssa(%ExAss.Color{r: 255, g: 0, b: 0, a: 0})
      "255"
  """
  @spec to_ssa(t) :: binary
  def to_ssa(%__MODULE__{} = c) do
    Integer.to_string(Bitwise.bsl(c.a, 24) + Bitwise.bsl(c.b, 16) + Bitwise.bsl(c.g, 8) + c.r)
  end

  defp hex2(n), do: n |> Integer.to_string(16) |> String.pad_leading(2, "0")
end
