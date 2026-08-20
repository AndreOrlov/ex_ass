# ExAss

Russian documentation: [readme_ru.md](readme_ru.md).

Elixir library for the ASS (Advanced SubStation Alpha) v4.00+ subtitle
format: a document model (`Script`/`Style`/`Event`/`Section`), a parser, a
serializer (`Writer`) — and live chunked delivery for the on-air path
alongside the file path. Override tags are parsed lazily by a separate
module (`ExAss.Tags`); zero runtime dependencies.

## Acceptance criterion

**libass on the other side correctly parses our output — via both paths:**

1. **file** — `ass_read_memory`/`ass_read_file` reads the generated `.ass`
   without loss;
2. **stream** — `ass_process_codec_private` (header) + `ass_process_chunk`
   (events) accept live delivery without loss. This is the on-air production
   path — the file mode does not cover it, and both paths exercise different
   libass code.

Both paths are checked by oracle tests (`test/oracle/file_mode_test.exs`,
`test/oracle/chunk_mode_test.exs`) — a C harness is built against an
installed `libass` (`pkg-config`) and dumps the track the way a renderer
would see it. Locally they are disabled by default (no hard dependency on
`libass-dev` for regular development); enable them via
`ORACLE=1 mix test --include smoke`. In CI the oracle job is mandatory for
merge: `libass` is installed explicitly, and its absence there is not a
silent skip but a failure.

## Building from scratch

A first-class path — not just importing someone else's files:

```elixir
script = ExAss.Script.new(play_res: {1920, 1080})        # valid document out of the box
style  = %ExAss.Style{name: "Broadcast", fontsize: 56.0, border_style: 3}
event  = %ExAss.Event{style: "Broadcast", text: ExAss.Text.escape(user_input)}
script = %{script | styles: [style], events: [event]}

ExAss.to_string(script)
```

Guarantee: a struct built from defstruct defaults, passed through the
writer, is a file that libass opens and renders meaningfully at 1080p.

## Live delivery

```elixir
# once at the start of the session — header into the daemon's codec_private
header = ExAss.header_to_iodata(script, eol: :lf)
Daemon.codec_private(IO.iodata_to_binary(header))

# per event — a chunk with no timecodes in the line body
event = %ExAss.Event{
  read_order: read_order,
  style: "Broadcast",
  text: ExAss.Text.escape(operator_input)
}

chunk = ExAss.event_to_chunk(event, script.formats.events)
Daemon.chunk(IO.iodata_to_binary(chunk), timecode_ms, duration_ms)
```

Protocol details (ReadOrder, deduplication, showing/hiding a caption,
changing styling on air without stopping the session) — in
[`guides/live_protocol.md`](guides/live_protocol.md).

Text coming from the operator in real time must pass through
`ExAss.Text.escape/1` before it lands in `Event.text` — otherwise part of
the input may silently disappear from the render. Details and a LiveView
handler example — in [`guides/operator_input.md`](guides/operator_input.md).

## Documentation

`mix docs` (the `:docs` profile) builds ExDoc: the `ExAss` module is a thin
facade (`parse/2`, `to_string/2`, `to_iodata/2`, `validate/1`,
`header_to_iodata/2`, `event_to_iodata/2`, `event_to_chunk/2`), the full
model lives in the submodules `ExAss.Script`, `ExAss.Style`, `ExAss.Event`,
`ExAss.Color`, `ExAss.Time`, `ExAss.Tags`, `ExAss.Text`, `ExAss.Issue`.

## Development

```
mix test                          # 130 tests + 1 property; 9 oracle/smoke tests skipped, libass not needed
ORACLE=1 mix test --include smoke # same 130 + property, plus oracle (needs libass-dev) and smoke (needs ffmpeg)
```

## License

MIT.
