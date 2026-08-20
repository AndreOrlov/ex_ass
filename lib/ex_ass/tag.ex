defmodule ExAss.Tag do
  @moduledoc """
  A parsed override tag. The `raw`/`args` contract:
  `raw` — the original spelling; when `raw != nil`, `render/1` outputs it
  as-is (exact round-trip). Changed `args`? You must reset `raw` (otherwise
  the change silently never reaches the output). The canonical constructor
  `new/2` gives `raw: nil`.

  `classes` — one semantic class per positional argument in `args`
  (`priv/tag_table.exs`), describing what kind of value each argument is
  for validation/escaping purposes rather than how to parse it:

    * `:absolute_pos_x` / `:absolute_pos_y` — an absolute pixel coordinate
    * `:absolute_size` — an absolute pixel size (border, shadow, blur, `\\fs`, …)
    * `:relative_size_x` / `:relative_size_y` — a percentage scale (`\\fscx`/`\\fscy`)
    * `:relative_time_start` / `:relative_time_end` — a millisecond offset
      into the event (`\\fad`/`\\move`/`\\fade` timing arguments)
    * `:color` — an inline color (`&HBBGGRR&` form, see `ExAss.Color.to_override/1`)
    * `:alpha` — an alpha-only value
    * `:drawing` — a `\\p`/`\\clip`/`\\iclip` drawing-command string
    * `:block` — a nested tag list, always paired with an
      `{:tags, [t | ExAss.Tag.Unknown.t()]}` arg (`\\t(...)`)
    * `:normal` — no special semantic (a plain flag/enum/number, e.g. `\\b`, `\\an`)

  `args` elements are one of: a `binary` (verbatim), an `integer`, a
  `float`, or `{:tags, [t | ExAss.Tag.Unknown.t()]}` — a nested `\\t(...)`
  override block, itself a list of `t` or `ExAss.Tag.Unknown.t()` (an
  unrecognized tag name inside the block is kept as `ExAss.Tag.Unknown.t()`
  rather than dropped).
  """
  defstruct name: nil, args: [], raw: nil, classes: []

  @type arg_class ::
          :absolute_size
          | :absolute_pos_x
          | :absolute_pos_y
          | :relative_size_x
          | :relative_size_y
          | :relative_time_start
          | :relative_time_end
          | :color
          | :alpha
          | :drawing
          | :block
          | :normal

  @type arg :: binary | integer | float | {:tags, [t | ExAss.Tag.Unknown.t()]}
  @type t :: %__MODULE__{name: atom, args: [arg], raw: binary | nil, classes: [arg_class]}

  @spec new(atom, list) :: t
  def new(name, args) when is_atom(name) and is_list(args),
    do: %__MODULE__{name: name, args: args}

  @spec render(t) :: iodata
  def render(%__MODULE__{raw: raw}) when is_binary(raw), do: raw
  def render(%__MODULE__{name: name, args: []}), do: ["\\", Atom.to_string(name)]

  def render(%__MODULE__{name: name, args: [single]}) when not is_list(single),
    do: ["\\", Atom.to_string(name), arg_to_string(single)]

  def render(%__MODULE__{name: name, args: args}),
    do: [
      "\\",
      Atom.to_string(name),
      "(",
      Enum.intersperse(Enum.map(args, &arg_to_string/1), ","),
      ")"
    ]

  defp arg_to_string({:tags, tags}), do: Enum.map(tags, &render/1)
  defp arg_to_string(v) when is_binary(v), do: v
  defp arg_to_string(v) when is_integer(v), do: Integer.to_string(v)
  defp arg_to_string(v) when is_float(v), do: ExAss.Writer.format_float(v)
end

defmodule ExAss.Tag.Unknown do
  @moduledoc """
  An unknown tag — serialized byte-for-byte, never lost.
  `raw` — the verbatim source fragment; does NOT always start with `\\` (for
  example, content before the first `\\` inside an override block is stored
  as-is, with no fabricated leading `\\`).
  """
  defstruct raw: ""
  @type t :: %__MODULE__{raw: binary}
end
