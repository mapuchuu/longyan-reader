// Drives the bridge as the Windows app does, with the trace on, and exits once the cards go
// quiet: the trace's two files are then in FOLDER to read. An eye is shown and clicked before
// each lookup with a selection; a lookup with start equal to end is the shortcut on a pointed
// word. Usage: trace RESOURCES LOOKUPS FOLDER [MODEL]   (LOOKUPS as scripts/bridge-check.txt;
// a fifth column is the origin, as ly_lookup2 takes it, with its steps, tries and readMs)
#include <dispatch/dispatch.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void ly_start(const char *resources, const char *model, void (*cb)(const char *));
int64_t ly_lookup2(const char *passage, int32_t start, int32_t end, const char *origin);
void ly_trace_start(const char *folder);
void ly_trace_app(const char *exe);
void ly_count(const char *name);

#define MAX 64
static char *passages[MAX], *origins[MAX];
static int starts[MAX], ends[MAX], count, next;
static int64_t events, seen;
static const char *folder;

static void quiet(void *ctx);
static void later(double seconds, void (*f)(void *)) {
    dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), NULL, f);
}

// One lookup at a time, each after the last card went quiet, as a reader would.
static void one(void *ctx) {
    if (next == count) { later(1, quiet); return; }
    int i = next++;
    if (starts[i] != ends[i]) {
        ly_count(i % 3 == 2 ? "eyeShownUnreadable" : "eyeShown");
        ly_count("eyeClicked");
    }
    ly_lookup2(passages[i], starts[i], ends[i], origins[i]);
    later(1, quiet);
}

static void quiet(void *ctx) {
    if (events != seen) { seen = events; later(1.5, quiet); return; }
    if (next < count) { one(NULL); return; }
    // An eye that left without a click, and one that is gone at once.
    ly_count("eyeShown"); ly_count("eyeHidden");
    later(1, (void (*)(void *))exit);
}

static void callback(const char *json) {
    events++;
    if (strstr(json, "\"event\":\"failed\"")) { fprintf(stderr, "%s\n", json); exit(1); }
    if (!strstr(json, "\"event\":\"ready\"")) return;
    ly_trace_start(folder);
    ly_trace_app("msedge");
    dispatch_async_f(dispatch_get_main_queue(), NULL, one);
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: trace RESOURCES LOOKUPS FOLDER [MODEL]\n"); return 2; }
    FILE *f = fopen(argv[2], "r");
    if (!f) { perror(argv[2]); return 1; }
    static char line[8192];
    while (count < MAX && fgets(line, sizeof line, f)) {
        if (line[0] == '#' || line[0] == '\n') continue;
        char *a = strchr(line, '\t'); if (!a) continue; *a++ = 0;
        char *b = strchr(a, '\t'); if (!b) continue; *b++ = 0;
        char *c = strchr(b, '\t'); if (c) *c++ = 0;
        char *d = c ? strchr(c, '\t') : NULL; if (d) { *d++ = 0; d[strcspn(d, "\r\n")] = 0; }
        passages[count] = strdup(line); starts[count] = atoi(a); ends[count] = atoi(b);
        origins[count] = d ? strdup(d) : NULL; count++;
    }
    folder = argv[3];
    ly_start(argv[1], argc > 4 ? argv[4] : NULL, callback);
    dispatch_main();
}
