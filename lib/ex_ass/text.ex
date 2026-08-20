defmodule ExAss.Text do
  @moduledoc """
  Live operator input -> safe `Event.text`.

  Without `escape/1`, text with `{...}` silently disappears from the
  render: a closed block with no `\\` is an ASS comment. Strategy for a
  literal backslash: `\\` is dangerous only before `N`, `n`, `h`, `{`, `}`
  -- U+200B (zero-width space) is inserted between them, changing nothing
  visually.

  A raw line break (Enter — `\\r\\n`/`\\n`/`\\r`) is mapped to `\\N`
  (the functional ASS line break) — this is the owner's decision (the spec
  is silent on it): `Event.text` is a single `Format:` field, libass
  truncates everything after a raw CR/LF in this field. Order matters: the
  line-break replacement happens LAST, after the hazard-ZWSP and brace
  escaping — otherwise a freshly created `\\N` would immediately fall under
  the hazard regex and be broken up into `\\<ZWSP>N` (non-functional text
  instead of a line break).
  """

  @zwsp <<0x200B::utf8>>
  @nbsp <<0x00A0::utf8>>

  @spec escape(binary) :: binary
  def escape(text) when is_binary(text) do
    text
    |> String.replace(~r/\\(?=[Nnh{}])/u, "\\" <> @zwsp)
    |> String.replace("{", "\\{")
    |> String.replace("}", "\\}")
    |> String.replace(~r/\r\n|\r|\n/, "\\N")
  end

  @spec plain(binary) :: binary
  def plain(text) when is_binary(text) do
    text
    |> ExAss.Tags.parse()
    |> Enum.map(fn
      {:plain, t} -> t
      _ -> ""
    end)
    |> IO.iodata_to_binary()
    |> String.replace("\\N", "\n")
    |> String.replace("\\n", " ")
    |> String.replace("\\h", @nbsp)
  end
end
