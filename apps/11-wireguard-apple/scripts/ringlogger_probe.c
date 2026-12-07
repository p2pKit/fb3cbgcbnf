/* Harness-side functional probe for Sources/Shared/Logging/ringlogger.c.
 *
 * The application ships test_ringlogger.c, but at the pinned commit that file calls
 * view_lines_from_cursor() with three arguments while ringlogger.h declares four (the `ctx`
 * parameter was added later), so the repository's own harness does not compile. This probe is
 * harness code (not an application change) and exercises the current, declared API:
 *
 *   open_log / write_msg_to_log / view_lines_from_cursor(log, cursor, ctx, cb) / close_log
 *
 * It verifies that a message written by one process is read back by another, and that the ring
 * buffer survives a fork (two writers, both messages retained). Exit 0 on success.
 */
#include "ringlogger.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#define LOG_PATH "ringlogger-probe.log"

struct collect_ctx {
    int lines;
    int saw_alpha;
    int saw_beta;
};

static void collect(const char *line, uint64_t time_ns, void *ctx)
{
    struct collect_ctx *c = ctx;
    (void)time_ns;
    c->lines++;
    if (strstr(line, "probe-alpha"))
        c->saw_alpha = 1;
    if (strstr(line, "probe-beta"))
        c->saw_beta = 1;
}

static void write_line(const char *text)
{
    struct log *log = open_log(LOG_PATH);
    if (!log) {
        fprintf(stderr, "open_log failed\n");
        _exit(1);
    }
    write_msg_to_log(log, "PROBE", text);
    close_log(log);
}

int main(void)
{
    unlink(LOG_PATH);

    write_line("probe-alpha");

    pid_t pid = fork();
    if (pid == 0) {
        write_line("probe-beta");
        _exit(0);
    }
    waitpid(pid, NULL, 0);

    struct log *log = open_log(LOG_PATH);
    if (!log) {
        fprintf(stderr, "open_log (read) failed\n");
        return 1;
    }
    struct collect_ctx ctx = {0, 0, 0};
    (void)view_lines_from_cursor(log, (uint32_t)-1, &ctx, collect);
    close_log(log);

    printf("lines=%d alpha=%d beta=%d\n", ctx.lines, ctx.saw_alpha, ctx.saw_beta);
    if (!ctx.saw_alpha || !ctx.saw_beta) {
        fprintf(stderr, "FAIL: a message written across a fork was not readable back\n");
        return 1;
    }
    printf("PASS: ring buffer readable across processes (%d lines)\n", ctx.lines);
    return 0;
}
