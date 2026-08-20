defmodule ExAss.ParseError do
  @moduledoc "The document cannot be built (not a binary, UTF-16, etc.)."
  defexception [:message, :reason, :line]

  @type t :: %__MODULE__{message: binary, reason: term, line: pos_integer | nil}

  @impl true
  def exception(opts) do
    reason = Keyword.get(opts, :reason)
    line = Keyword.get(opts, :line)

    msg =
      Keyword.get(opts, :message) ||
        ExAss.Issue.format(%ExAss.Issue{reason: reason, line: line})

    %__MODULE__{message: msg, reason: reason, line: line}
  end
end

defmodule ExAss.WriteError do
  @moduledoc "strict write rejected: the document has diagnostics."
  defexception [:message, issues: []]

  @type t :: %__MODULE__{message: binary, issues: [ExAss.Issue.t()]}

  @impl true
  def exception(opts) do
    issues = Keyword.get(opts, :issues, [])

    %__MODULE__{
      message:
        "cannot write: #{length(issues)} issue(s). " <>
          Enum.map_join(Enum.take(issues, 3), "; ", &ExAss.Issue.format/1),
      issues: issues
    }
  end
end
