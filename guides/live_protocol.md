# Live delivery protocol

`ExAss` feeds a document to a daemon (libass via `ass_process_codec_private` +
`ass_process_chunk`) without a temp file. The header and the events travel
separately: the header — rarely, chunks — on every on-air event. This guide is
the contract of the production path; `ExAss.header_to_iodata/2` and
`ExAss.event_to_chunk/2` are the only way to produce both halves from an
`ExAss.Script` model.

## Lifecycle

`codec_private` (the header: `[Script Info]` + `[V4+ Styles]` + the `Format:`
line for the `[Events]` section) is sent **once per logical session** —
`ass_process_data` is forbidden in chunk mode by the libass documentation
(`ass.h:718-724`), so pushing header changes without a reset is impossible.
After `ass_flush_events` (flush) the header is sent **again** — this is the
only way to change styles or the `Format:` line in an already-running
transmission.

```elixir
script = ExAss.Script.new(play_res: {1920, 1080})
script = %{script | styles: [%ExAss.Style{name: "Broadcast", fontsize: 56.0}]}

# once at the start of the session (and again after every flush)
header = ExAss.header_to_iodata(script, eol: :lf)
Daemon.codec_private(IO.iodata_to_binary(header))
```

A chunk is a derivative of the same `Format:` line that went into the
header: `script.formats.events` defines the layout of the chunk tail
positionally, starting from the fourth name. `Start`/`End` do not go into the
chunk — libass substitutes them from the call arguments (`event->Start =
timecode; event->Duration = duration`, `ass.c:1352-1353`), so with the
canonical `Format:` a chunk looks like this:

```
ReadOrder,Layer,Style,Name,MarginL,MarginR,MarginV,Effect,Text
```

```elixir
event = %ExAss.Event{
  read_order: read_order,
  style: "Broadcast",
  text: ExAss.Text.escape(operator_input)
}

chunk = ExAss.event_to_chunk(event, script.formats.events)
Daemon.chunk(IO.iodata_to_binary(chunk), timecode_ms, duration_ms)
```

## ReadOrder

`read_order` is assigned by the **caller** — `ExAss` does not generate
numbers. Deduplication is on by default (`check_readorder`, `ass.c:1789`): a
chunk with an already-seen `ReadOrder` is **silently dropped**
(`check_duplicate_event` → `test_and_set_read_order_bit`, `ass.c:189, 1344`).
Consequences the consumer must account for:

- **editing an already-sent caption requires a new `ReadOrder`** — otherwise
  the correction never makes it on air, and neither `ExAss` nor libass will
  report it;
- reusing a number is only valid as a byte-identical idempotent retransmit;
- the dedup bitmap grows with the number; past roughly `0x4FFFFFF`
  (83,886,079) dedup degrades into a linear scan over events — keep the
  `read_order` range compact;
- flush (`ass_flush_events`, `ass.c:1371-1382`) removes all events **and
  resets the bitmap** — numbers can be reused after it;
- the daemon can disable dedup entirely by calling
  `ass_set_check_readorder(track, 0)` — that workaround is on its side,
  outside `ExAss`.

`ExAss.event_to_chunk/2` itself only checks that `read_order != nil`
(raising `ArgumentError` with that same explanation on `nil`) — assigning the
number and its uniqueness within the session remain the caller's
responsibility.

## Showing and clearing

A caption "until told otherwise", with no duration known in advance (the
vssubfile contract — display/clear): the event is sent with a deliberately
large `duration`; clearing is done either by a flush or by an addressed
`clear` via the daemon. After a flush, all surviving events must be resent
through `event_to_chunk/2` — their `ReadOrder` is already free in the reset
bitmap, so the numbers can be reused.

```elixir
# show — a large duration instead of an unknown clear time
chunk = ExAss.event_to_chunk(event, format)
Daemon.chunk(IO.iodata_to_binary(chunk), timecode_ms, 24 * 60 * 60 * 1000)

# clear — flush; then whatever must stay on air is sent again
Daemon.flush()
Enum.each(surviving_events, fn ev ->
  Daemon.chunk(IO.iodata_to_binary(ExAss.event_to_chunk(ev, format)), tc, dur)
end)
```

Editing an on-air caption is the same event with a **new** `read_order` (the
old one is either cleared first or overridden by layer); libass will
silently drop a repeat of the old number.

## Changing styling

"Header once" means once **per logical session**; the recipe for changing
styling is two-tiered:

- **volatile settings** of a specific caption (color, size, position) —
  inline override tags in `event.text` (`ExAss.Tags`/the first-version tag
  table cover them), no need to touch the header;
- **a full restyle** (new/changed `Style:` lines) — flush → a fresh
  `header_to_iodata/2` with the new styles → resend the live events via
  `event_to_chunk/2`. Pushing the styles section without a reset
  (`styles_to_iodata`) is not provided: `ass_process_data` is forbidden in
  chunk mode by the libass documentation (`ass.h:718-724`).

The daemon's contract (which commands it accepts — `chunk(text, timecode,
duration)`, `flush`, `codec_private`; queueing strategy) is outside `ExAss`,
it is the consumer's responsibility.
