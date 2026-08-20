defmodule ExAss.Oracle.SmokeTest do
  use ExUnit.Case
  @moduletag :smoke

  test "the generated file renders via ffmpeg (the ass filter = libass)" do
    ffmpeg = System.find_executable("ffmpeg") || flunk("ffmpeg not found")
    dir = System.tmp_dir!()
    ass = Path.join(dir, "smoke.ass")
    png = Path.join(dir, "smoke.png")

    script = %{
      ExAss.Script.new()
      | styles: [%ExAss.Style{}],
        events: [%ExAss.Event{start: 0, end: 2000, text: "{\\pos(960,540)}SMOKE"}]
    }

    File.write!(ass, ExAss.to_string(script))

    {_, 0} =
      System.cmd(ffmpeg, ~w(-y -v error -f lavfi -i color=black:s=1920x1080
      -vf ass=#{ass} -frames:v 1 #{png}))

    assert File.exists?(png)
  end
end
