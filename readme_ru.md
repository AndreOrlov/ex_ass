English version: [README.md](README.md).

# ExAss

Elixir-библиотека формата субтитров ASS (Advanced SubStation Alpha) v4.00+:
модель документа (`Script`/`Style`/`Event`/`Section`), парсер, сериализатор
(`Writer`) — и живая подача чанками для эфирного пути наравне с файловым.
Override-теги разбираются лениво отдельным модулем (`ExAss.Tags`); ноль
runtime-зависимостей.

## Критерий приёмки

**libass на другой стороне корректно разбирает наш вывод — по обоим путям:**

1. **файловый** — `ass_read_memory`/`ass_read_file` читает сгенерированный
   `.ass` без потерь;
2. **потоковый** — `ass_process_codec_private` (заголовок) +
   `ass_process_chunk` (события) принимают живую подачу без потерь. Это
   продакшен-путь эфира — файловый режим его не покрывает, оба пути исполняют
   разный код libass.

Оба пути проверяются oracle-тестами (`test/oracle/file_mode_test.exs`,
`test/oracle/chunk_mode_test.exs`) — C-харнесс собирается против установленного
`libass` (`pkg-config`) и дампит трек так, как его увидел бы рендер. Локально
они выключены по умолчанию (нет жёсткой зависимости от `libass-dev` для
обычной разработки); включаются через `ORACLE=1 mix test --include smoke`.
В CI oracle-job обязателен для мержа: `libass` ставится явно, и его отсутствие
там — не тихий skip, а failure.

## Построение с нуля

Первоклассный путь — не только импорт чужих файлов:

```elixir
script = ExAss.Script.new(play_res: {1920, 1080})        # валидный документ из коробки
style  = %ExAss.Style{name: "Broadcast", fontsize: 56.0, border_style: 3}
event  = %ExAss.Event{style: "Broadcast", text: ExAss.Text.escape(user_input)}
script = %{script | styles: [style], events: [event]}

ExAss.to_string(script)
```

Гарантия: структура из defstruct-дефолтов, пропущенная через writer, — файл,
который libass открывает и осмысленно рендерит на 1080p.

## Живая подача

```elixir
# один раз в начале сессии — заголовок в codec_private демона
header = ExAss.header_to_iodata(script, eol: :lf)
Daemon.codec_private(IO.iodata_to_binary(header))

# на каждое событие — чанк без таймкодов в теле строки
event = %ExAss.Event{
  read_order: read_order,
  style: "Broadcast",
  text: ExAss.Text.escape(operator_input)
}

chunk = ExAss.event_to_chunk(event, script.formats.events)
Daemon.chunk(IO.iodata_to_binary(chunk), timecode_ms, duration_ms)
```

Подробности протокола (ReadOrder, дедупликация, показ/снятие титра, смена
оформления в эфире без остановки сессии) — в
[`guides/live_protocol.md`](guides/live_protocol.md).

Текст, приходящий от оператора в реальном времени, обязан пройти через
`ExAss.Text.escape/1` перед тем, как попасть в `Event.text` — иначе часть
ввода может молча пропасть из рендера. Подробности и пример обработчика
LiveView — в [`guides/operator_input.md`](guides/operator_input.md).

## Документация

`mix docs` (профиль `:docs`) собирает ExDoc: модуль `ExAss` — тонкий фасад
(`parse/2`, `to_string/2`, `to_iodata/2`, `validate/1`, `header_to_iodata/2`,
`event_to_iodata/2`, `event_to_chunk/2`), полная модель — в подмодулях
`ExAss.Script`, `ExAss.Style`, `ExAss.Event`, `ExAss.Color`, `ExAss.Time`,
`ExAss.Tags`, `ExAss.Text`, `ExAss.Issue`.

## Разработка

```
mix test                          # 130 тестов + 1 property; 9 oracle/smoke пропущены, libass не нужен
ORACLE=1 mix test --include smoke # те же 130 + property, включая oracle (нужен libass-dev) и smoke (нужен ffmpeg)
```

## License

MIT.
