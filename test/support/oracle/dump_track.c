// Oracle: reads ASS with real libass and dumps the parsed state.
// Usage: dump_track file <path>
//        dump_track chunk <header_path> <chunks_path>
// chunks_path: lines of the form  timecode|duration|chunk_line
//
// Output field delimiter is '|'; string fields (style Name/FontName, event
// Style/Name/Effect/Text) are escaped before printing so a literal '|',
// '\', or newline in the underlying value can't desync the reader on the
// Elixir side (test/support/oracle.ex): '\' -> "\\", '|' -> "\|",
// '\n' -> "\n", '\r' -> "\r". Keep that escaping in exact sync with
// oracle.ex's unescaping.
#include <ass/ass.h>
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void quiet(int level, const char *fmt, va_list va, void *data) {}

static char *read_all(const char *path, long *out_len) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        fprintf(stderr, "cannot open %s: %s\n", path, strerror(errno));
        exit(2);
    }

    if (fseek(f, 0, SEEK_END) != 0) {
        fprintf(stderr, "cannot seek to end of %s: %s\n", path, strerror(errno));
        fclose(f);
        exit(2);
    }

    long len = ftell(f);
    if (len < 0) {
        fprintf(stderr, "cannot determine size of %s: %s\n", path, strerror(errno));
        fclose(f);
        exit(2);
    }

    if (fseek(f, 0, SEEK_SET) != 0) {
        fprintf(stderr, "cannot rewind %s: %s\n", path, strerror(errno));
        fclose(f);
        exit(2);
    }

    char *buf = malloc((size_t)len + 1);
    if (!buf) {
        fprintf(stderr, "out of memory reading %s (%ld bytes)\n", path, len);
        fclose(f);
        exit(2);
    }

    size_t n = fread(buf, 1, (size_t)len, f);
    if (n != (size_t)len) {
        fprintf(stderr, "short read on %s: got %zu of %ld bytes\n", path, n, len);
        free(buf);
        fclose(f);
        exit(2);
    }

    buf[len] = 0;
    fclose(f);
    if (out_len) *out_len = len;
    return buf;
}

// Escapes a field value so it survives the '|'-delimited dump format
// unambiguously: '\' -> "\\", '|' -> "\|", '\n' -> "\n", '\r' -> "\r".
// Mirrored exactly by the unescaping in test/support/oracle.ex.
static void print_escaped(const char *s) {
    if (!s) return;

    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        switch (*p) {
            case '\\':
                fputs("\\\\", stdout);
                break;
            case '|':
                fputs("\\|", stdout);
                break;
            case '\n':
                fputs("\\n", stdout);
                break;
            case '\r':
                fputs("\\r", stdout);
                break;
            default:
                putchar(*p);
        }
    }
}

static void dump(ASS_Track *t) {
    if (!t) { printf("track_type=NULL\n"); return; }
    printf("track_type=%d\n", t->track_type);
    printf("play_res_x=%d\nplay_res_y=%d\n", t->PlayResX, t->PlayResY);
    printf("wrap_style=%d\nsbas=%d\nycbcr=%d\n",
           t->WrapStyle, t->ScaledBorderAndShadow, (int)t->YCbCrMatrix);
    printf("n_styles=%d\n", t->n_styles);
    for (int i = 0; i < t->n_styles; i++) {
        ASS_Style *s = t->styles + i;
        printf("style=");
        print_escaped(s->Name ? s->Name : "");
        putchar('|');
        print_escaped(s->FontName ? s->FontName : "");
        printf("|%g|%08X|%08X|%08X|%08X|%d|%d|%g|%g|%d|%d|%d|%d|%d\n",
               s->FontSize, s->PrimaryColour, s->SecondaryColour,
               s->OutlineColour, s->BackColour, s->Bold, s->Italic,
               s->Outline, s->Shadow, s->BorderStyle, s->Alignment,
               s->MarginL, s->MarginR, s->MarginV);
    }
    printf("n_events=%d\n", t->n_events);
    for (int i = 0; i < t->n_events; i++) {
        ASS_Event *e = t->events + i;
        const char *style = (e->Style >= 0 && e->Style < t->n_styles)
                                ? t->styles[e->Style].Name : "?";
        printf("event=%d|%d|%lld|%lld|", e->ReadOrder, e->Layer, e->Start, e->Duration);
        print_escaped(style);
        putchar('|');
        print_escaped(e->Name ? e->Name : "");
        putchar('|');
        print_escaped(e->Effect ? e->Effect : "");
        putchar('|');
        print_escaped(e->Text ? e->Text : "");
        putchar('\n');
    }
}

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "usage: dump_track file|chunk ...\n"); return 2; }

    ASS_Library *lib = ass_library_init();
    if (!lib) {
        fprintf(stderr, "ass_library_init failed\n");
        return 2;
    }
    ass_set_message_cb(lib, quiet, NULL);

    ASS_Track *track = NULL;
    if (!strcmp(argv[1], "file")) {
        long len; char *buf = read_all(argv[2], &len);
        track = ass_read_memory(lib, buf, len, NULL);
    } else if (!strcmp(argv[1], "chunk")) {
        long hlen; char *header = read_all(argv[2], &hlen);
        track = ass_new_track(lib);
        if (!track) {
            fprintf(stderr, "ass_new_track failed\n");
            ass_library_done(lib);
            return 2;
        }
        ass_process_codec_private(track, header, hlen);
        char *chunks = read_all(argv[3], NULL);
        char *save = NULL;
        for (char *line = strtok_r(chunks, "\n", &save); line;
             line = strtok_r(NULL, "\n", &save)) {
            if (!*line) continue;
            char *p1 = strchr(line, '|'); if (!p1) continue; *p1 = 0;
            char *p2 = strchr(p1 + 1, '|'); if (!p2) continue; *p2 = 0;
            long long tc = atoll(line), dur = atoll(p1 + 1);
            char *chunk = p2 + 1;
            ass_process_chunk(track, chunk, strlen(chunk), tc, dur);
        }
    }

    dump(track);
    if (track) ass_free_track(track);
    ass_library_done(lib);
    return 0;
}
