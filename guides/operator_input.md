# Live operator input

Text that an operator types and that goes on air immediately (as opposed to
text already written into a finished `.ass` file) cannot be fed into
`ExAss.Event.text` as-is. ASS is not plain text: some characters have a
special meaning for the override-tag parser, and without escaping the
operator's input can silently disappear from the render.

## Why `{…}` disappears from the render

In ASS, `{` opens an override block, `}` closes it. A block that does
**not** start with `\` right inside the braces is not a tag but a
**comment**: libass parses it and simply does not render it. An operator who
typed "budget {project}" gets "budget " on air — the fragment inside the
curly braces disappears silently, with no error and no diagnostic: from the
parser's point of view this is valid ASS.

The asymmetry matters in the other direction too: a `{` with no matching `}`
is not treated as a block at all and is rendered as plain text (VSFilter
behavior, as in Aegisub) — so the risk is not "breaking the document" but
specifically "silently losing a piece of the caption".

## `ExAss.Text.escape/1`

```elixir
ExAss.Text.escape(text)
```

Escapes exactly what the operator did not mean as a tag: `{` → `\{`,
`}` → `\}`. After escaping, the operator's block is guaranteed not to be
interpreted as an override and does not fall into a comment.

## The ZWSP strategy for `\`

A literal backslash in operator input is only dangerous before `N`, `n`,
`h`, `{`, `}` — these are the only characters before which `\` has a special
meaning in event text (`\N`/`\n` — line breaks, `\h` — a non-breaking space,
`\{`/`\}` — escaped braces). `escape/1` inserts **U+200B** (zero-width
space) between `\` and one of these characters — an invisible character that
changes nothing visually but strips the following character of its status
as part of a control sequence:

```elixir
iex> ExAss.Text.escape("path: C:\\New") == "path: C:\\" <> <<0x200B::utf8>> <> "New"
true
```

`\N` (in the form "backslash + N") in operator input thereby stops being a
line break and remains visible text — exactly what the operator typed (the
ZWSP between `\` and `N` is not rendered).

## Line break (Enter) → `\N`

The operator presses Enter — the field receives a raw `\r\n`/`\n`/`\r`.
`Event.text` is a single `Format:` field; a raw line break in this field
makes libass silently truncate the tail (see `ExAss.validate/1`, the
`{:raw_newline, field}` diagnostic). `escape/1` therefore maps **any** raw
line break to `\N` — the functional ASS line break, exactly what the
operator meant by pressing Enter:

```elixir
iex> ExAss.Text.escape("line 1\nline 2")
"line 1\\Nline 2"
```

The line-break replacement is done **last**, after the ZWSP and brace
protection — otherwise a freshly created `\N` would immediately fall under
the hazard regex (the guard against a literal `\` before `N`/`n`/`h`/`{`/`}`)
and would be broken up into invisible, non-functional text instead of a line
break.

## LiveView handler example

```elixir
def handle_event("submit_ticker", %{"text" => raw}, socket) do
  event = %ExAss.Event{
    read_order: next_read_order(socket),
    style: "Ticker",
    text: ExAss.Text.escape(raw)
  }

  chunk = ExAss.event_to_chunk(event, socket.assigns.format)
  Daemon.chunk(IO.iodata_to_binary(chunk), timecode_ms(), duration_ms())

  {:noreply, assign(socket, :read_order, event.read_order)}
end
```

The rule is simple and has no exceptions: **any text coming from the
operator, and not deliberately going through `ExAss.Tags`/manual override-tag
input, must pass through `escape/1` before it lands in `Event.text`.** Text
assembled by the library itself (e.g. the output of `ExAss.Tag.render/1`) is
already correct by construction and does not need re-escaping.

See also "[Live delivery protocol](live_protocol.md)" — escaped text goes on
air through `ExAss.event_to_chunk/2`.
