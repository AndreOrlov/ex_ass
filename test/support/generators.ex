defmodule ExAss.Generators do
  @moduledoc """
  StreamData generators for CANONICAL models: what the writer outputs with no
  fixups (names with no commas or stars, times are multiples of 10 ms and in
  range, text with no CR/LF). On such models `parse(write(s))` is an identity.
  """
  import StreamData

  def name_gen do
    string([?a..?z, ?A..?Z, ?0..?9], min_length: 1, max_length: 12)
  end

  # A word of letters/digits, an internal space is allowed (no leading/trailing —
  # the writer does not trim them, the parser trims the token before assignment,
  # a leading/trailing space would break reversibility). May be empty.
  defp word_gen do
    [?a..?z, ?A..?Z, ?0..?9, ?\s]
    |> string(max_length: 16)
    |> map(&String.trim/1)
  end

  # Values with a 0.5 step in [0, max * 0.5] — exercises the fractional branch of
  # format_float/1, while staying canonical (Float.to_string/1 gives a clean ".5"
  # with no trailing digits at this step).
  defp half_step_gen(max) do
    map(integer(0..max), &(&1 * 0.5))
  end

  def text_gen do
    frequency([
      {6, string(:printable, max_length: 40)},
      {2, constant("{\\b1}жирный{\\b0} и {\\pos(10,20)} текст")},
      {1, constant("{\\xyz42}неизвестный тег выживает")}
    ])
    |> map(&String.replace(&1, ~r/[\r\n]/u, ""))
  end

  def color_gen do
    map(
      {integer(0..255), integer(0..255), integer(0..255), integer(0..255)},
      fn {r, g, b, a} -> %ExAss.Color{r: r, g: g, b: b, a: a} end
    )
  end

  def style_gen do
    fixed_map(%{
      name: name_gen(),
      fontname: word_gen(),
      fontsize: half_step_gen(400),
      primary_colour: color_gen(),
      secondary_colour: color_gen(),
      outline_colour: color_gen(),
      back_colour: color_gen(),
      alignment: integer(1..9),
      bold: member_of([-1, 0]),
      italic: member_of([0, 1]),
      underline: member_of([0, 1]),
      strikeout: member_of([0, 1]),
      scale_x: half_step_gen(400),
      scale_y: half_step_gen(400),
      spacing: half_step_gen(40),
      angle: half_step_gen(720),
      border_style: member_of([1, 3]),
      outline: half_step_gen(20),
      shadow: half_step_gen(20),
      margin_l: integer(0..100),
      margin_r: integer(0..100),
      margin_v: integer(0..100),
      encoding: member_of([0, 1])
    })
    |> map(&struct(ExAss.Style, &1))
  end

  def event_gen do
    fixed_map(%{
      t0: integer(0..359_999),
      dur: integer(1..3000),
      text: text_gen(),
      type: member_of([:dialogue, :comment]),
      layer: integer(0..5),
      name: word_gen(),
      effect: word_gen(),
      margin_l: integer(0..100),
      margin_r: integer(0..100),
      margin_v: integer(0..100)
    })
    |> map(fn m ->
      %ExAss.Event{
        type: m.type,
        start: m.t0 * 10,
        end: (m.t0 + m.dur) * 10,
        text: m.text,
        layer: m.layer,
        name: m.name,
        effect: m.effect,
        margin_l: m.margin_l,
        margin_r: m.margin_r,
        margin_v: m.margin_v
      }
    end)
  end

  def script_gen do
    map(
      {list_of(style_gen(), max_length: 3), list_of(event_gen(), max_length: 8)},
      fn {styles, events} ->
        styles = Enum.uniq_by(styles, & &1.name)
        events = Enum.map(events, &%{&1 | style: (List.first(styles) || %ExAss.Style{}).name})
        %{ExAss.Script.new() | styles: styles, events: events}
      end
    )
  end
end
