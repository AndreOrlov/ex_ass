defmodule ExAss do
  @moduledoc """
  ASS (Advanced SubStation Alpha) v4.00+: document model, parser,
  serializer — file output and live delivery in chunks.

  Compatibility criterion — libass: the file path (`ass_read_memory`) and
  the streaming path (`ass_process_codec_private` + `ass_process_chunk`).

  ## Options (parse/2, parse_file/2)

    * `:strict` (boolean, default `false`) — `:warning` and above → `{:error, ParseError}`
    * `:timecode_fraction` (`:libass` | `:normalized`, default `:libass`)
    * `:filename` (binary) — for error messages
    * `:max_bytes` (non_neg_integer, default `nil` — unlimited) — input over
      this size → `{:error, %ParseError{reason: {:too_large, byte_size}}}`
      without parsing it

  ## Options (to_iodata/2, to_string/2)

    * `:strict` (boolean, default `false`) — `:warning` and above → `{:error, WriteError}`
    * `:bom` (boolean, default — `script.bom`)
    * `:eol` (`:crlf` | `:lf` | `:cr` | `:preserve`, default `:crlf`)

  ## Options (header_to_iodata/2)

    * `:bom` (boolean, default — `script.bom`)
    * `:eol` (`:crlf` | `:lf` | `:cr` | `:preserve`, default `:crlf`)

  An unknown key in any of the places listed above — `ArgumentError`
  (`Keyword.validate!/2` at the facade boundary). A recognized key with an
  invalid value also raises `ArgumentError`, independently of
  `Keyword.validate!/2` — currently `:max_bytes` with a value that is neither
  `nil` nor a non-negative integer.
  """

  import Kernel, except: [to_string: 1]

  alias ExAss.{Event, Issue, ParseError, Parser, Script, Validator, WriteError, Writer}

  @parse_opts [:strict, :timecode_fraction, :filename, :max_bytes]
  @write_opts [:strict, :bom, :eol]
  @header_opts [:bom, :eol]

  @doc """
  Parses an ASS document. Options — see "Options (parse/2, parse_file/2)"
  above, including `:max_bytes` to reject oversized input up front (before
  it is parsed) with `{:error, %ParseError{reason: {:too_large, byte_size}}}`.

      iex> {:ok, %ExAss.Script{}} = ExAss.parse("[Script Info]\\nScriptType: v4.00+\\n")
  """
  @spec parse(binary, keyword) :: {:ok, Script.t()} | {:error, ParseError.t()}
  def parse(binary, opts \\ []),
    do: Parser.parse(binary, opts |> Keyword.validate!(@parse_opts) |> validate_max_bytes!())

  @doc """
  Compatibility diagnostics for a document (without writing it) — a list of `ExAss.Issue`.
  """
  @spec validate(Script.t()) :: [Issue.t()]
  defdelegate validate(script), to: Validator

  @doc """
  Serializes a document into a `.ass` file (iodata). Options — see "Options
  (to_iodata/2, to_string/2)" above.

  The return shape depends on both `:strict` and on the document's event
  timing:

    * `strict: false` (default) — returns bare iodata, *except* when any
      event has a `nil` `start` or `end`: that always fails, even outside
      strict mode, with `{:error, %WriteError{}}` (a `:nil_timing` issue) —
      it never crashes.
    * `strict: true` — always returns `{:ok, iodata} | {:error, %WriteError{}}`;
      the error case covers both nil-timed events and any `:warning`/`:error`
      diagnostic from `ExAss.validate/1`.

      iex> iodata = ExAss.to_iodata(ExAss.Script.new())
      iex> is_list(iodata) or is_binary(iodata)
      true

      iex> {:ok, _iodata} = ExAss.to_iodata(ExAss.Script.new(), strict: true)
  """
  @spec to_iodata(Script.t(), keyword) :: iodata | {:ok, iodata} | {:error, WriteError.t()}
  def to_iodata(script, opts \\ []),
    do: Writer.to_iodata(script, Keyword.validate!(opts, @write_opts))

  @doc """
  Like `to_iodata/2`, but returns a ready-made binary. Same dual return
  shape as `to_iodata/2` — see its `@doc` for the `:strict` / nil-timing
  breakdown.

      iex> bin = ExAss.to_string(ExAss.Script.new())
      iex> is_binary(bin)
      true
  """
  @spec to_string(Script.t(), keyword) :: binary | {:ok, binary} | {:error, WriteError.t()}
  def to_string(script, opts \\ []),
    do: Writer.to_string(script, Keyword.validate!(opts, @write_opts))

  @doc """
  A document header (`[Script Info]` + `[V4+ Styles]` + the `Format:` line
  for the `[Events]` section) without events — for
  `ass_process_codec_private` in live delivery. Sent once per logical
  session, again after `flush` (see `guides/live_protocol.md`).
  """
  @spec header_to_iodata(Script.t(), keyword) :: iodata
  def header_to_iodata(script, opts \\ []),
    do: Writer.header_to_iodata(script, Keyword.validate!(opts, @header_opts))

  @doc """
  A `Dialogue:`/`Comment:`/... line for the file output of a single event.

  Raises `ArgumentError` if `event.start` or `event.end` is `nil` — assign
  both (ms) before calling. Use `ExAss.validate/1` (the `:nil_timing` issue)
  to check ahead of time instead of catching the raise.
  """
  @spec event_to_iodata(Event.t(), [binary]) :: iodata
  defdelegate event_to_iodata(event, format), to: Writer

  @doc """
  An event as a live-delivery chunk — `ReadOrder,Layer,...` (the `format`
  tail starting from the fourth name, no `Start`/`End`) for
  `ass_process_chunk`. `event.read_order` is assigned by the caller and must
  be unique within the session — see `guides/live_protocol.md`.

  Raises `ArgumentError` if `event.read_order` is `nil`, or if `format`'s
  first three names are not `{"Layer" | "Marked", "Start", "End"}`
  (case-insensitive) — libass positionally skips exactly those three names
  when building `ass_process_chunk`'s expected tail. Use `ExAss.validate/1`
  (the `{:chunk_incompatible_format, _}` issue) to check the format ahead of
  time instead of catching the raise.
  """
  @spec event_to_chunk(Event.t(), [binary]) :: iodata
  defdelegate event_to_chunk(event, format), to: Writer

  @doc """
  Like `parse/2`, but raises the underlying `ParseError` on failure and
  returns the `Script.t()` directly on success.

      iex> %ExAss.Script{} = ExAss.parse!("[Script Info]\\nScriptType: v4.00+\\n")
  """
  @spec parse!(binary, keyword) :: Script.t()
  def parse!(binary, opts \\ []) do
    case parse(binary, opts) do
      {:ok, script} -> script
      {:error, err} -> raise err
    end
  end

  @doc """
  Reads `path` and parses it — see `parse/2` for the options.

  Two distinct error shapes can come back in `{:error, %ParseError{}}`:

    * the file could not be read — `reason: {:file, posix_reason}` (from
      `File.read/1`'s error); the message includes only the file's
      *basename*, not the full `path`, so relaying it to an untrusted
      caller doesn't leak server-side directory layout
    * the file was read but is malformed ASS — the normal `Parser.parse/2`
      error reasons (`:utf16_bom`, `{:strict, issues}`, `{:too_large, _}`, etc.)

      iex> {:error, %ExAss.ParseError{}} = ExAss.parse_file("/no/such/file.ass")
  """
  @spec parse_file(Path.t(), keyword) :: {:ok, Script.t()} | {:error, ParseError.t()}
  def parse_file(path, opts \\ []) do
    opts =
      opts
      |> Keyword.validate!(@parse_opts)
      |> validate_max_bytes!()
      |> Keyword.put_new(:filename, Path.basename(path))

    max_bytes = Keyword.get(opts, :max_bytes)

    case reject_if_too_large(path, max_bytes, opts) do
      :ok -> read_and_parse(path, max_bytes, opts)
      {:error, _} = err -> err
    end
  end

  # max-bytes-parse-file-reads-before-check: check the file's size via
  # File.stat/1 BEFORE File.read/1, so an oversized file is rejected without
  # first being read fully into memory — mirrors the in-parser check in
  # Parser.parse/2 (kept there too, as defense in depth for the binary
  # parse/2 path where no file stat is possible). If File.stat/1 itself
  # fails (missing file, special file, permissions, ...), that's not this
  # guard's job to diagnose — fall through to the normal File.read/1 path
  # below, which produces the existing {:file, posix} error.
  defp reject_if_too_large(_path, nil, _opts), do: :ok

  defp reject_if_too_large(path, max_bytes, opts) do
    case File.stat(path) do
      {:ok, %File.Stat{size: size}} when size > max_bytes ->
        {:error, too_large_error(opts, size)}

      _ ->
        :ok
    end
  end

  defp too_large_error(opts, size) do
    base = Issue.format(%Issue{reason: {:too_large, size}})

    message =
      case Keyword.get(opts, :filename) do
        f when is_binary(f) -> f <> ": " <> base
        _ -> base
      end

    ParseError.exception(reason: {:too_large, size}, message: message)
  end

  # S1: File.stat/1's size (used above, in reject_if_too_large/3) is only a
  # cheap early exit for the common regular-file case. It is NOT authoritative:
  # a device or FIFO can report a stat size (e.g. 0 for /dev/zero) that has
  # nothing to do with how many bytes a read actually produces, and a plain
  # `File.read/1` reads to EOF regardless — on such a path it would block
  # indefinitely while growing without bound, exactly the unbounded-memory
  # read this option exists to prevent. It's also TOCTOU-racy: nothing pins
  # an fd between the stat call and the read, so a symlink retargeted in that
  # window would defeat the size check even for an ordinary file. So when
  # max_bytes is set, enforcement happens on the actual bytes read from the
  # SAME open fd, bounded at max_bytes + 1 — this closes both gaps (device/
  # FIFO/socket content size and the stat-to-read race) and, incidentally, is
  # the only path exercised by non-regular files, which can't be portably
  # unit-tested here but are covered by this same code.
  defp read_and_parse(path, nil, opts) do
    case File.read(path) do
      {:ok, bin} -> Parser.parse(bin, opts)
      {:error, posix} -> file_error(path, posix)
    end
  end

  defp read_and_parse(path, max_bytes, opts) do
    case File.open(path, [:read, :binary]) do
      {:ok, fd} ->
        try do
          bounded_read_and_parse(fd, max_bytes, path, opts)
        after
          File.close(fd)
        end

      {:error, posix} ->
        file_error(path, posix)
    end
  end

  defp bounded_read_and_parse(fd, max_bytes, path, opts) do
    case IO.binread(fd, max_bytes + 1) do
      :eof ->
        Parser.parse("", opts)

      {:error, posix} ->
        file_error(path, posix)

      bin when is_binary(bin) and byte_size(bin) > max_bytes ->
        {:error, too_large_error(opts, byte_size(bin))}

      bin when is_binary(bin) ->
        Parser.parse(bin, opts)
    end
  end

  # B9b: only the basename in the message — a caller relaying this message to
  # an untrusted client shouldn't leak the full server-side directory layout.
  # `reason: {:file, posix}` still carries the original posix reason
  # unchanged for programmatic handling.
  defp file_error(path, posix) do
    {:error,
     ParseError.exception(
       reason: {:file, posix},
       message: "cannot read #{Path.basename(path)}: #{posix}"
     )}
  end

  @doc """
  Like `parse_file/2`, but raises the underlying `ParseError` on failure
  (including the `{:file, posix_reason}` unreadable-file case) and returns
  the `Script.t()` directly on success.

      iex> ExAss.parse_file!("/no/such/file.ass")
      ** (ExAss.ParseError) cannot read file.ass: enoent
  """
  @spec parse_file!(Path.t(), keyword) :: Script.t()
  def parse_file!(path, opts \\ []) do
    case parse_file(path, opts) do
      {:ok, script} -> script
      {:error, err} -> raise err
    end
  end

  # `Keyword.validate!/2` only checks that the *keys* are known — it does not
  # check a value's type, so `max_bytes: "10"` (a binary, not an integer)
  # would silently fail the `is_integer(n)` guard in `Parser.parse/2` and
  # parse as if unlimited, defeating the option's whole purpose. Guarded
  # explicitly here, at the facade boundary, so a bad value raises instead.
  defp validate_max_bytes!(opts) do
    case Keyword.get(opts, :max_bytes) do
      nil ->
        opts

      n when is_integer(n) and n >= 0 ->
        opts

      other ->
        raise ArgumentError,
              "max_bytes must be a non_neg_integer or nil, got: #{inspect(other)}"
    end
  end
end
