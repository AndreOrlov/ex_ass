defmodule ExAss.Oracle do
  @moduledoc false

  @src Path.expand("oracle/dump_track.c", __DIR__)
  @bin Path.expand("oracle/dump_track", __DIR__)

  @doc """
  Builds the C harness if needed, and fails with a clear message if it
  didn't work. ExUnit `setup_all` doesn't support `{:skip, reason}` — tests
  are tagged `:oracle` and run only with ORACLE=1, so failing here (not a
  silent skip) is the right failure mode.
  """
  @spec ensure! :: :ok
  def ensure! do
    case build() do
      :ok ->
        :ok

      {:error, reason} ->
        raise "oracle harness failed to build: #{reason}"
    end
  end

  @spec available? :: boolean
  def available?, do: build() == :ok

  def build do
    if File.exists?(@bin) and newer?(@bin, @src) do
      :ok
    else
      with {flags, 0} <- System.cmd("pkg-config", ["--cflags", "--libs", "libass"]),
           args = ["-O2", @src, "-o", @bin] ++ arch_flags(flags) ++ String.split(flags),
           {_, 0} <- System.cmd("cc", args, stderr_to_stdout: true) do
        :ok
      else
        {out, _} -> {:error, inspect(out)}
      end
    end
  rescue
    e in ErlangError -> {:error, Exception.message(e)}
  end

  defp newer?(a, b), do: File.stat!(a).mtime >= File.stat!(b).mtime

  # On some Mac machines Homebrew lives under /usr/local (an x86_64 prefix via
  # Rosetta) on an arm64 host — cc links against the host architecture by
  # default, and we get a mismatch with libass.dylib. We look at the library's
  # actual architecture (`file`) and ask cc to build for it explicitly; on
  # Linux and on machines where the architectures already match, this has no
  # effect (and does no harm).
  defp arch_flags(flags) do
    case :os.type() do
      {:unix, :darwin} ->
        with [_, dir] <- Regex.run(~r/-L(\S+)/, flags),
             arch when is_binary(arch) <- lib_arch(Path.join(dir, "libass.dylib")) do
          ["-arch", arch]
        else
          _ -> []
        end

      _ ->
        []
    end
  end

  defp lib_arch(path) do
    with true <- File.exists?(path),
         {out, 0} <- System.cmd("file", [path]),
         [_, arch] <- Regex.run(~r/\b(x86_64|arm64)\b/, out) do
      arch
    else
      _ -> nil
    end
  end

  # The temp file is written, read once by the C harness, and no longer
  # needed — try/after removes it immediately after run/1 returns (or
  # raises), rather than deferring cleanup to ExUnit's on_exit (which would
  # need the caller to be running inside a registered test process; this
  # runs unconditionally regardless of caller). The path itself carries a
  # monotonic unique_integer + a random component, so it's neither
  # predictable nor reused across concurrent calls; File.open with
  # [:exclusive] (O_EXCL) additionally refuses to write through an existing
  # file at that path instead of silently overwriting it.
  def dump_file(ass_binary) do
    path = tmp_path("oracle_in.ass")

    try do
      write_exclusive!(path, ass_binary)
      run(["file", path])
    after
      File.rm(path)
    end
  end

  def dump_chunks(header_binary, chunks) do
    hpath = tmp_path("oracle_header.txt")
    cpath = tmp_path("oracle_chunks.txt")

    try do
      write_exclusive!(hpath, header_binary)

      body =
        Enum.map_join(chunks, "\n", fn {tc, dur, line} ->
          "#{tc}|#{dur}|#{IO.iodata_to_binary(line)}"
        end)

      write_exclusive!(cpath, body)
      run(["chunk", hpath, cpath])
    after
      File.rm(hpath)
      File.rm(cpath)
    end
  end

  defp tmp_path(name) do
    uniq = System.unique_integer([:positive, :monotonic])
    rand = :rand.uniform(1_000_000_000)
    Path.join(System.tmp_dir!(), "ex_ass_oracle_#{uniq}_#{rand}_#{name}")
  end

  defp write_exclusive!(path, content) do
    case File.open(path, [:write, :exclusive, :binary]) do
      {:ok, io} ->
        IO.binwrite(io, content)
        File.close(io)

      {:error, reason} ->
        raise "oracle: cannot create temp file #{path}: #{inspect(reason)}"
    end
  end

  defp run(args) do
    {out, 0} = System.cmd(@bin, args)
    parse_dump(out)
  end

  # dump_track.c escapes '\', '|', '\n', '\r' in string fields (style
  # Name/FontName; event Style/Name/Effect/Text) before printing, so a
  # literal '|' or newline in the underlying value can't desync this parser.
  # Kept in exact sync with dump_track.c's print_escaped/1.
  defp parse_dump(out) do
    lines = String.split(out, "\n", trim: true)

    # B5-style: prepend + reverse once instead of `list ++ [x]` per line
    # (which is O(n) per append, O(n^2) overall on a large dump).
    acc =
      Enum.reduce(lines, %{styles: [], events: []}, fn line, acc ->
        case :binary.split(line, "=") do
          ["style", v] -> Map.update!(acc, :styles, &[split_escaped_fields(v) | &1])
          ["event", v] -> Map.update!(acc, :events, &[split_escaped_fields(v) | &1])
          [k, v] -> Map.put(acc, String.to_atom(k), v)
          _ -> acc
        end
      end)

    %{acc | styles: Enum.reverse(acc.styles), events: Enum.reverse(acc.events)}
  end

  defp split_escaped_fields(v), do: v |> split_unescaped_pipes() |> Enum.map(&unescape/1)

  # Splits on '|' bytes only when they are not part of a "\|" escape
  # sequence — an escaped "\X" pair is copied through atomically so its
  # second byte is never mistaken for a delimiter. Byte-level scanning is
  # UTF-8 safe here because every UTF-8 continuation/lead byte is >= 0x80,
  # so it can never collide with the ASCII '\\' (0x5C) or '|' (0x7C) used
  # as escape/delimiter markers.
  defp split_unescaped_pipes(bin), do: split_unescaped_pipes(bin, <<>>, [])

  defp split_unescaped_pipes(<<>>, cur, acc), do: Enum.reverse([cur | acc])

  defp split_unescaped_pipes(<<?\\, c, rest::binary>>, cur, acc),
    do: split_unescaped_pipes(rest, <<cur::binary, ?\\, c>>, acc)

  defp split_unescaped_pipes(<<?|, rest::binary>>, cur, acc),
    do: split_unescaped_pipes(rest, <<>>, [cur | acc])

  defp split_unescaped_pipes(<<c, rest::binary>>, cur, acc),
    do: split_unescaped_pipes(rest, <<cur::binary, c>>, acc)

  # T4: public (not private) so a unit test can drive it directly with
  # hand-crafted escaped strings, independent of the C harness — kept in
  # exact sync with dump_track.c's print_escaped/1 (see the module comment
  # on parse_dump/1 above).
  @doc false
  @spec unescape(binary) :: binary
  def unescape(field) do
    Regex.replace(~r/\\(.)/s, field, fn _, c ->
      case c do
        "\\" -> "\\"
        "|" -> "|"
        "n" -> "\n"
        "r" -> "\r"
        other -> other
      end
    end)
  end
end
