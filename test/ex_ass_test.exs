defmodule ExAssTest do
  use ExUnit.Case, async: true
  doctest ExAss
  alias ExAss.{Event, Script}

  test "unknown option on ExAss.to_iodata/2 — ArgumentError (finding 6)" do
    assert_raise ArgumentError, fn -> ExAss.to_iodata(Script.new(), stric: true) end
  end

  test "unknown option on ExAss.to_string/2 — ArgumentError (finding 6)" do
    assert_raise ArgumentError, fn -> ExAss.to_string(Script.new(), stric: true) end
  end

  test "unknown option on ExAss.header_to_iodata/2 — ArgumentError (finding 6)" do
    assert_raise ArgumentError, fn -> ExAss.header_to_iodata(Script.new(), stric: true) end
  end

  test ":strict — valid option on to_iodata/to_string, but not on header_to_iodata (finding 4/6)" do
    assert is_list(ExAss.to_iodata(Script.new(), strict: false))
    assert is_binary(ExAss.to_string(Script.new(), strict: false))
    assert_raise ArgumentError, fn -> ExAss.header_to_iodata(Script.new(), strict: true) end
  end

  test "known options pass without errors" do
    assert %Script{} = ExAss.parse!(ExAss.to_string(Script.new()))
    assert is_binary(ExAss.to_string(Script.new(), bom: false, eol: :lf))
    assert is_list(ExAss.header_to_iodata(Script.new(), bom: false, eol: :lf))
  end

  test "A1: ExAss.to_iodata/2 non-strict — nil timing is {:error, WriteError}, not a crash" do
    s = %{Script.new() | events: [%Event{start: nil, text: "x"}]}
    assert {:error, %ExAss.WriteError{}} = ExAss.to_iodata(s)
  end

  test "B9a: max_bytes — oversized input is rejected without being parsed" do
    src = ExAss.to_string(Script.new())

    assert {:error, %ExAss.ParseError{reason: {:too_large, n}}} =
             ExAss.parse(src, max_bytes: byte_size(src) - 1)

    assert n == byte_size(src)
  end

  test "B9a: max_bytes — default nil is unlimited (backward-compatible)" do
    src = ExAss.to_string(Script.new())
    assert {:ok, %Script{}} = ExAss.parse(src)
  end

  test "B9a: max_bytes — input at or under the limit parses normally" do
    src = ExAss.to_string(Script.new())
    assert {:ok, %Script{}} = ExAss.parse(src, max_bytes: byte_size(src))
  end

  test "B9a: max_bytes is a valid parse_file/2 option too" do
    path = Path.join(System.tmp_dir!(), "ex_ass_max_bytes_test.ass")
    File.write!(path, ExAss.to_string(Script.new()))

    assert {:error, %ExAss.ParseError{reason: {:too_large, _}}} =
             ExAss.parse_file(path, max_bytes: 1)
  end

  # conv2 parse-file-max-bytes-boundary-untested: reject_if_too_large/3 uses
  # `size > max_bytes` — an exact-boundary file (size == max_bytes) must
  # parse normally through parse_file/2, mirroring the already-covered
  # boundary case on the binary path (ExAss.parse/2, above). This exercises
  # the bounded-read enforcement in read_and_parse/3 too, since a size ==
  # max_bytes file passes the stat pre-check and falls through to the actual
  # bounded read.
  test "conv2: parse_file/2 — input at exactly the max_bytes limit parses normally" do
    path = Path.join(System.tmp_dir!(), "ex_ass_max_bytes_boundary_test.ass")
    src = ExAss.to_string(Script.new())
    File.write!(path, src)

    try do
      assert {:ok, %Script{}} = ExAss.parse_file(path, max_bytes: byte_size(src))

      assert {:error, %ExAss.ParseError{reason: {:too_large, _}}} =
               ExAss.parse_file(path, max_bytes: byte_size(src) - 1)
    after
      File.rm(path)
    end
  end

  # conv2 S1: the bounded read in read_and_parse/3 is the authoritative
  # max_bytes enforcement (not just the File.stat/1 pre-check) — a plain
  # over-limit regular file still gets rejected end-to-end. /dev/zero and
  # other non-regular files (the actual device/FIFO/TOCTOU gap this closes)
  # aren't portably testable here, but they go through this same
  # read_and_parse/3 -> bounded_read_and_parse/4 code path.
  test "conv2 S1: parse_file/2 — an over-limit regular file is rejected via the bounded read" do
    path = Path.join(System.tmp_dir!(), "ex_ass_max_bytes_over_test.ass")
    src = ExAss.to_string(Script.new())
    File.write!(path, src)

    try do
      assert {:error, %ExAss.ParseError{reason: {:too_large, _}}} =
               ExAss.parse_file(path, max_bytes: byte_size(src) - 1)
    after
      File.rm(path)
    end
  end

  test "max_bytes: parse_file/2 rejects an oversized file via stat, without reading it fully" do
    path = Path.join(System.tmp_dir!(), "ex_ass_max_bytes_sparse_test.ass")
    size = 200_000_000

    # A sparse file: File.stat/1 reports its declared `size` without any of
    # its bytes actually being allocated on disk. If parse_file/2 read it
    # fully before checking max_bytes (the regression this guards against),
    # that read alone would take far longer than the assertion below allows.
    {:ok, io} = File.open(path, [:write, :binary])
    :file.position(io, size - 1)
    IO.binwrite(io, <<0>>)
    File.close(io)

    try do
      {time_us, result} =
        :timer.tc(fn -> ExAss.parse_file(path, max_bytes: size - 1) end)

      assert {:error, %ExAss.ParseError{reason: {:too_large, ^size}}} = result
      assert time_us < 1_000_000
    after
      File.rm(path)
    end
  end

  test "max_bytes: a non-integer value raises ArgumentError instead of parsing unlimited" do
    src = ExAss.to_string(Script.new())
    assert_raise ArgumentError, fn -> ExAss.parse(src, max_bytes: "10") end
  end

  test "max_bytes: a negative integer value raises ArgumentError" do
    src = ExAss.to_string(Script.new())
    assert_raise ArgumentError, fn -> ExAss.parse(src, max_bytes: -1) end
  end

  test "max_bytes: a non-integer value on parse_file/2 raises ArgumentError" do
    path = Path.join(System.tmp_dir!(), "ex_ass_max_bytes_bad_test.ass")
    File.write!(path, ExAss.to_string(Script.new()))
    assert_raise ArgumentError, fn -> ExAss.parse_file(path, max_bytes: "10") end
  end

  test "B9b: parse_file error message carries only the basename, not the full path" do
    path = "/some/deeply/nested/tenant-secret/uploads/missing.ass"

    assert {:error, %ExAss.ParseError{message: msg, reason: {:file, :enoent}}} =
             ExAss.parse_file(path)

    assert msg == "cannot read missing.ass: enoent"
    refute msg =~ "tenant-secret"
  end
end
