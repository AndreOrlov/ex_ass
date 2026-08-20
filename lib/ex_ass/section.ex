defmodule ExAss.Section do
  @moduledoc "An unrecognized section — name and raw lines, position is preserved."
  defstruct name: "", lines: []
  @type t :: %__MODULE__{name: binary, lines: [binary]}
end
