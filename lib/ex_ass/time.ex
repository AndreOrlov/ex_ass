defmodule ExAss.Time do
  @moduledoc """
  Event time — integer milliseconds.

  The default reading mode reproduces libass (`string2timecode`, ass.c:249):
  the fractional part of a timecode is always centiseconds, multiplied by
  10 with no normalization by length. `0:00:01.5` is 1050 ms, not 1500.
  The `:normalized` mode is the human interpretation (pysubs2): scaled by
  the length of the fraction.
  """

  @max_time 596 * 3600 * 1000 - 6

  @doc "Maximum representable time, in ms — libass's timecode range (`596:00:00.00`, minus one tick)."
  @spec max_time() :: pos_integer()
  def max_time, do: @max_time

  @doc """
  Clamps `ms` into `0..max_time/0` — never errors, negative values become
  `0` and values above `max_time/0` are capped.
  """
  @spec clamp(integer) :: integer
  def clamp(ms) when is_integer(ms), do: ms |> max(0) |> min(@max_time)

  @doc """
  Parses a `H:MM:SS.fraction` timecode. `mode` picks how the fractional
  part is read (see the moduledoc):

    * `:libass` (default) — always centiseconds × 10, regardless of digit
      count: `"0:00:01.5"` → `1050` ms.
    * `:normalized` — scaled by the number of digits (max 3, human/pysubs2
      reading): `"0:00:01.5"` → `1500` ms.

  Returns `{:ok, ms}` (already clamped via `clamp/1`) on success, `:error`
  on a malformed timecode.

      iex> ExAss.Time.parse("0:00:01.5")
      {:ok, 1050}
      iex> ExAss.Time.parse("0:00:01.5", :normalized)
      {:ok, 1500}
  """
  @spec parse(binary, :libass | :normalized) :: {:ok, non_neg_integer} | :error
  def parse(bin, mode \\ :libass) when is_binary(bin) do
    with {h, <<?:, r1::binary>>} <- Integer.parse(String.trim_leading(bin)),
         {m, <<?:, r2::binary>>} <- Integer.parse(r1),
         {s, rest} <- Integer.parse(r2),
         {:ok, frac_ms} <- parse_frac(rest, mode) do
      {:ok, clamp(((h * 60 + m) * 60 + s) * 1000 + frac_ms)}
    else
      _ -> :error
    end
  end

  defp parse_frac(<<?., rest::binary>>, :libass) do
    case Integer.parse(rest) do
      {frac, _} -> {:ok, frac * 10}
      :error -> :error
    end
  end

  defp parse_frac(<<sep, rest::binary>>, :normalized) when sep in [?., ?,] do
    case take_digits(rest, <<>>) do
      "" -> :error
      digits -> {:ok, scale_frac(binary_part(digits, 0, min(3, byte_size(digits))))}
    end
  end

  defp parse_frac(_, _), do: :error

  defp take_digits(<<c, rest::binary>>, acc) when c in ?0..?9, do: take_digits(rest, acc <> <<c>>)
  defp take_digits(_, acc), do: acc

  defp scale_frac(d) when byte_size(d) == 1, do: String.to_integer(d) * 100
  defp scale_frac(d) when byte_size(d) == 2, do: String.to_integer(d) * 10
  defp scale_frac(d), do: String.to_integer(d)

  @doc """
  Formats `ms` as an ASS timecode `H:MM:SS.CC`. Clamps to `0..max_time/0`
  and rounds to the nearest centisecond first.

      iex> ExAss.Time.format(1050)
      "0:00:01.05"
  """
  @spec format(integer) :: binary
  def format(ms) when is_integer(ms) do
    t = clamp(ms)
    t = t + 5 - rem(t + 5, 10)
    t = min(t, @max_time + 5 - rem(@max_time + 5, 10))
    cs = div(rem(t, 1000), 10)
    s = rem(div(t, 1000), 60)
    m = rem(div(t, 60_000), 60)
    h = div(t, 3_600_000)
    "#{h}:#{pad2(m)}:#{pad2(s)}.#{pad2(cs)}"
  end

  defp pad2(n) when n < 10, do: "0#{n}"
  defp pad2(n), do: "#{n}"
end
