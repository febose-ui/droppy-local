/*
 * Post the debug island-open trigger from a separate process with no mouse or
 * keyboard input. This is the only thing the Python probe sends into the app.
 *
 * Build:  clang -O2 scripts/probe-open-latency-post.c -o /tmp/probe-open-latency-post
 * Run:    /tmp/probe-open-latency-post [name]
 *
 * The app only listens when it was launched with DROPPY_OPEN_PROBE=1 and a
 * DROPPY_VALIDATION_LOG, and never in an isolated/review run. A normal launch
 * ignores this notification entirely. notify_post needs no privilege; the
 * default name matches OpenLatencyProbe.notificationName in AppDelegate.swift.
 */
#include <notify.h>
#include <stdio.h>

int main(int argc, char **argv) {
    const char *name = (argc > 1) ? argv[1] : "droppy.probeOpenIsland";
    int status = notify_post(name);
    if (status != NOTIFY_STATUS_OK) {
        fprintf(stderr, "notify_post(\"%s\") failed with status %d\n", name, status);
        return 1;
    }
    return 0;
}
