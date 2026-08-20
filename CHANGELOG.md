# Changelog

## Unreleased

Correctness fixes and hostile-input hardening across the parser, writer,
and validator.

### Changed (behavior)

- `ExAss.to_iodata/2`/`to_string/2` in non-strict mode (the default) no
  longer raise `ArgumentError` when an event has a nil `start`/`end`; they
  now return `{:error, %ExAss.WriteError{}}` (reason `:nil_timing`) like
  strict mode already did, checked unconditionally before the `:strict`
  branch. `event_to_iodata/2` is unchanged and still raises — it remains the
  documented single-event entry point that crashes on nil timing.
- The writer now neutralizes raw CR/LF to the ASS hard line break `\N` in
  every field it writes (`Text`, `Name`/`Actor`, `Effect`, `Style`
  name/fontname, `[Script Info]` values, `extra` columns) — both in file
  output and in `event_to_chunk/2` (the live-feed path). Previously only
  commas were neutralized; a raw CR/LF in caller-controlled text could
  inject a fake `Format:` field or a whole extra `Dialogue:` record into the
  output stream.
- `ExAss.parse/2`/`parse_file/2` accept a new opt-in `:max_bytes` option
  (default `nil` — unlimited, fully backward-compatible). Input over the
  limit is rejected with `{:error, %ExAss.ParseError{reason: {:too_large,
  byte_size}}}` before any parsing work is done.

### Fixed

- `strict: true` write with a nil-timed event now reports only the
  `:nil_timing` issue(s) for that event, not the rest of `ExAss.validate/1`'s
  diagnostic set — the nil-timing check is applied first and short-circuits
  strict validation, narrowing what the caller sees in `%WriteError{}`.
- `[Script Info]` values (e.g. `Title`) no longer have commas replaced with
  `;` on write — a comma is legal there (an Info value runs to end of line,
  it is not comma-delimited like a `Style:`/`Dialogue:` field). This was a
  regression introduced earlier in this same Unreleased cycle by reusing
  `sanitize/1` (comma + CR/LF) instead of `neutralize_eol/1` (CR/LF only)
  for Info values; `Title: Foo, Bar` was silently corrupted to
  `Title: Foo; Bar` on every write. A raw CR/LF in an Info value is still
  neutralized to `\N`, as are `[Script Info]` comment lines and unknown
  sections' name/lines (closing out the CR/LF-neutralization work started
  earlier).
- `script_type_v4_plus?/1` now strips a trailing `+` before checking for a
  `"4.00"` tail (matching `ass.c:848`), so a bare `ScriptType: v4.00` (no
  `+`) is recognized as a v4.00+ track-type signal, not just the literal
  `"v4.00+"`.
- Parsing a nested `\t(...)` override block no longer corrupts the inner
  block's own closing paren (`parse_args/2` previously stripped ALL
  trailing `)` via `String.trim_trailing/2` instead of exactly the one
  balancing the block it was parsing).
- `\t(...)` parsing now caps recursion depth at 64 nested levels — past the
  cap, the remaining text is kept as a single verbatim (lossless) raw tag
  instead of being parsed further, closing a stack/heap-exhaustion DoS via
  adversarial input with thousands of nested `\t(`.
- Unknown-section line accumulation in the parser is no longer O(n²)
  (`cur.lines ++ [line]` per line); lines are prepended and reversed once,
  same as info/events/styles.
- Parsed string fields (`Event.text`, style name/fontname, Script Info
  values, unknown-section lines, `extra` values) are copied with
  `:binary.copy/1` before being retained on the built structs, so a
  long-lived `Script`/`Event` no longer pins the entire (possibly much
  larger) source binary in memory via a sub-binary reference.
- The validator's per-event style-name reference check now uses a `MapSet`
  built once instead of an `Enum.any?`/list scan per event, removing an
  O(events × styles) blowup on documents with many styles and many events.
- `parse_file/2`'s `{:file, posix}` error message now includes only the
  file's basename, not the full path passed in — consistent with the
  `:filename` handling used elsewhere, and avoids leaking server-side
  directory structure to a caller that relays the message.
- `:preserve` EOL mode now emits an `:info` `:mixed_line_endings` diagnostic
  when the source actually mixes CRLF/LF/CR (it silently used the dominant
  style before, with no diagnostic).
- Removed a dead `import Kernel, except: [to_string: 1]` from the internal
  writer module (it only defines `to_string/2`, so nothing shadows
  `Kernel.to_string/1`).

## v0.1.0 — initial release

First release of `ExAss` — a model, parser, serializer, and live delivery
for ASS (Advanced SubStation Alpha) v4.00+, with two oracle compatibility
paths against `libass`.

- Document model: `ExAss.Script`, `ExAss.Style` (full defaults for
  1920×1080), `ExAss.Event`, `ExAss.Section` (unrecognized sections),
  `ExAss.Color` (`&HAABBGGRR`, alpha as in the file, no inversion),
  `ExAss.Time` (ms ↔ `H:MM:SS.CS`).
- `ExAss.Script.new/1` — a valid document out of the box: `play_res`,
  `ycbcr_matrix`.
- Parser: full `[Script Info]`, `[V4+ Styles]`, `[Events]` sections,
  unrecognized sections are preserved positionally; SSA headers are
  normalized to v4.00+; an arbitrary `Format:` order is honored on both read
  and write.
- Compatibility diagnostics: `ExAss.Issue` with machine-readable `reason`/
  `target` (not a string — for pattern matching), `format/1` — prose on
  request; `ExAss.ParseError`, `ExAss.WriteError` with `ExAss.Issue.format/1`;
  a `:strict` mode for the parser and writer.
- Writer: file output (`to_string/2`, `to_iodata/2`) and live delivery with
  no temp file — `header_to_iodata/2` (header for `codec_private`) +
  `event_to_chunk/2` (`ReadOrder,Layer,...` — the `Format:` tail from the
  fourth field on, no timecodes).
- `ExAss.Tags` — lazy parsing of override blocks (`{\pos(1,2)\b1}`):
  `{:plain, _}`/`{:override, [tag]}`/`{:drawing, _, scale}`/`{:comment, _}`,
  a `raw`/`args` contract, unknown tags are preserved byte-for-byte.
- `ExAss.Text.escape/1` — escaping of live operator input (`{`/`}`, a ZWSP
  strategy for `\` before `N`/`n`/`h`/`{`/`}`).
- Tests: 130 unit tests + a `parse ∘ write = identity` property
  (StreamData); oracle harmonization with `libass` in two modes — file
  (`ass_read_memory`) and stream (`ass_process_codec_private` +
  `ass_process_chunk`, the on-air production path); smoke render via
  `ffmpeg`.
- CI: a mandatory oracle job (`ORACLE=required`) — the absence of `libass`
  on the runner means failure, not a silent skip.
- Guides: [`guides/live_protocol.md`](guides/live_protocol.md) (chunk
  protocol and live delivery), [`guides/operator_input.md`](guides/operator_input.md)
  (safe live operator input).
- Zero runtime dependencies; `stream_data` — `:test` only, `ex_doc` —
  `:docs` only.
