defmodule ExAss.TimeTest do
  use ExUnit.Case, async: true
  doctest ExAss.Time
  alias ExAss.Time

  # libass semantics (string2timecode, ass.c:249): the fraction is centiseconds, ×10.
  test "parse :libass — the fraction is always centiseconds ×10, no normalization" do
    assert Time.parse("0:00:01.50") == {:ok, 1500}
    assert Time.parse("0:00:01.5") == {:ok, 1050}
    assert Time.parse("0:00:01.505") == {:ok, 6050}
    assert Time.parse("1:02:03.04") == {:ok, 3_723_040}
  end

  test "parse :libass — what libass would not accept yields :error" do
    # sscanf %d:%d:%d.%d: res < 4 → libass gets 0 + WARN; we get :error, the parser itself produces 0 + Issue
    assert Time.parse("45") == :error
    assert Time.parse("23:45.67") == :error
    assert Time.parse("1:23:45,67") == :error
    assert Time.parse("garbage") == :error
  end

  test "parse :normalized — the fraction is scaled by length, a comma is allowed" do
    assert Time.parse("0:00:01.5", :normalized) == {:ok, 1500}
    assert Time.parse("0:00:01.505", :normalized) == {:ok, 1505}
    assert Time.parse("0:00:01.5059", :normalized) == {:ok, 1505}
    assert Time.parse("1:23:45,67", :normalized) == {:ok, 5_025_670}
  end

  test "parse — clamp to [0, max]: negative → 0, beyond 596h → max" do
    assert Time.parse("-1:00:00.00") == {:ok, 0}
    assert Time.parse("600:00:00.00") == {:ok, 2_145_599_994}
  end

  test "format — two fraction digits, Aegisub rounding (t+5)-(t+5)%10" do
    assert Time.format(1500) == "0:00:01.50"
    assert Time.format(1505) == "0:00:01.51"
    assert Time.format(1998) == "0:00:02.00"
    assert Time.format(0) == "0:00:00.00"
    assert Time.format(3_723_040) == "1:02:03.04"
  end

  test "format — multiples of 10 pass through unchanged (round-trip identity)" do
    for ms <- [0, 10, 990, 1_000_000] do
      assert {:ok, ^ms} = Time.parse(Time.format(ms))
    end
  end
end
