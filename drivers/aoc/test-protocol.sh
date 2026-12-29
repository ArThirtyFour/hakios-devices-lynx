#!/usr/bin/env bash
# Host-only: exercise the driver's real queue, reply and stream code against RAM.
set -euo pipefail
src=${1:-$(dirname "$0")/hakios.lynx_aoc.c}
export TMPDIR=${TMPDIR:-/tmp}
out=$(mktemp -d "$TMPDIR/lynx-aoc-test.XXXXXXXX")
trap 'rm -f "$out/test.c" "$out/test"; rmdir "$out"' EXIT
{
cat <<'EOF'
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <assert.h>
typedef uintptr_t vm_offset_t;
#define __builtin_arm_dsb(x) ((void)0)
#define PE_parse_boot_argn(...) ((void)0)
static void lynx_tlog(const char *fmt, ...) { (void)fmt; }
static void delay(int us) { (void)us; }
static void aoc_signal(vm_offset_t svc);
EOF
sed -n '/^rd(vm_offset_t base, uint32_t off)/,/^}/p' "$src" | sed '1i static inline uint32_t'
sed -n '/^wr(vm_offset_t base, uint32_t off, uint32_t v)/,/^}/p' "$src" | sed '1i static inline void'
sed -n '/^static vm_offset_t ipc_base;/,/^\/\* the AoC rung for/{ /aoc_mbox\[/d; /the AoC rung for/d; p; }
        /^\/\* a message onto SVC/,/^\/\* ---- a sound through/{ /---- a sound through/d; p; }
        /^static uint32_t aocsink =/p; /^static uint32_t aocep =/p
        /^\/\* the entry point.s volume/,/^\/\* a 257-entry/{ /a 257-entry/d; p; }
        /^#define BLOCK_/p
        /^\/\* BYTES of SRC/,/^aoc_stream(/p
        /^aoc_stream(/,/^}/{ /^aoc_stream(/d; p; }' "$src"
cat <<'EOF'
/* Two queues of 160-byte slots; a separate playback service and ring. */
enum { SLOT = 160, SLOTS = 4, UP = 512, DOWN = UP + SLOT*SLOTS, PCM = 2048, BYTES = 15360 };
static uint32_t memory[(PCM + BYTES)/4];
static vm_offset_t control, playback;
static int response, length, status, counter, calls, failures;
static unsigned ids[32];
#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #expr); failures++; } } while (0)

static void push(unsigned id, unsigned len, int rc, unsigned seq)
{
    vm_offset_t r = region(control, AOC_UP);
    uint32_t tx = rd(r, 12);
    vm_offset_t slot = ipc_base + UP + SLOT * (tx % SLOTS);
    wr(slot, 0, len);
    wr(slot, 8, (len << 16) | (seq << 8));
    wr(slot, 12, id | ((uint32_t)(uint16_t)rc << 16));
    wr(r, 12, tx + 1);
}

static void aoc_signal(vm_offset_t svc)
{
    if (svc == playback) return;
    assert(svc == control);
    vm_offset_t r = region(control, AOC_DOWN);
    uint32_t rx = rd(r, 16);
    vm_offset_t slot = ipc_base + DOWN + SLOT * (rx % SLOTS);
    unsigned id = rd(slot, 12) & 0xffff, n = rd(slot, 0);
    assert(calls < 32 && (rd(slot, 8) >> 16) == n);
    ids[calls++] = id;
    if (response == -2 && id == 298) {
        uint32_t buf, period;
        memcpy(&buf, (void *)(slot + 8 + 9), 4);
        memcpy(&period, (void *)(slot + 8 + 13), 4);
        CHECK(buf == BYTES && period == BLOCK_BYTES);
    }
    wr(r, 16, rx + 1);
    if (response == -1 || (response == -3 && id == 201)) return; /* timeout */
    if (response == -3) { push(id, n, 0, counter); return; }
    if (response == -2) {
        if (id == 206) CHECK(((rd(slot, 8) >> 8) & 255) == (counter == 4 ? 1u : 8u));
        push(id == 206 ? 301 : id, n, 0, counter);
    } else {
        push(response, length, status, counter);
    }
}

static bool send_cmd(unsigned id, unsigned n, int reply_id, int bytes, int rc)
{
    uint8_t cmd[32] = {0};
    response = reply_id; length = bytes; status = rc;
    return aoc_out_cmd("test", cmd, n, id);
}

int main(void)
{
    ipc_base = (uintptr_t)memory; ipc_room = sizeof(memory);
    wr(ipc_base, 24, 2); wr(ipc_base, 28, 92); wr(ipc_base, 32, 192);
    control = ipc_base + 192; playback = control + 92;
    strcpy((char *)control, "audio_output_control");
    for (int d = 0; d < 2; d++) {
        vm_offset_t r = region(control, d);
        wr(r, 0, d == AOC_UP ? UP : DOWN); wr(r, 4, SLOT); wr(r, 8, SLOTS);
    }
    /* tone301 and test-gen4b: GET_DSP_STATE then two starts, counters 4/1 and 8/8. */
    CHECK(send_cmd(233, 9, 233, 9, 0));
    for (counter = 4; counter <= 8; counter += 4) {
        static const unsigned expected[] = {206,298,271,209,201,201,271};
        vm_offset_t r = region(playback, AOC_DOWN);
        response = -2; calls = 0;
        CHECK(aoc_stream(true, playback, r, ipc_base + PCM, BYTES, BYTES));
        CHECK(aoc_stream(false, playback, r, ipc_base + PCM, BYTES, BYTES));
        CHECK(calls == 7 && memcmp(ids, expected, sizeof(expected)) == 0);
    }
    response = -3; calls = 0;
    CHECK(!aoc_stream(false, playback, region(playback, AOC_DOWN), ipc_base + PCM, BYTES, BYTES));
    CHECK(calls == 2 && ids[0] == 201 && ids[1] == 271);
    calls = 0;
    CHECK(send_cmd(206, 28, 206, 28, 0));
    CHECK(!send_cmd(206, 28, 301, 27, 0));
    CHECK(!send_cmd(206, 28, 301, 29, 0));
    CHECK(!send_cmd(206, 27, 301, 28, 0));
    CHECK(!send_cmd(298, 18, 301, 28, 0));
    CHECK(!send_cmd(206, 28, 302, 28, 0));
    CHECK(!send_cmd(206, 28, 301, 28, -1));
    CHECK(!send_cmd(271, 11, 271, 11, -1));
    CHECK(!send_cmd(201, 10, 201, 4, 0));
    CHECK(!send_cmd(201, 10, 201, 7, 0));
    CHECK(!send_cmd(201, 10, 201, 129, 0));
    CHECK(!send_cmd(201, 10, -1, 0, 0));
    push(201, 10, 0, 0); /* stale success cannot mask a new error */
    CHECK(!send_cmd(201, 10, 201, 10, -1));
    CHECK(!send_cmd(233, 9, 233, 8, 0)); /* no DSP mode byte */
    CHECK(!send_cmd(201, 10, 201, SLOT, 0)); /* exceeds slot payload */
    CHECK(send_cmd(201, 10, 201, 10, 0)); /* next command must recover */
    vm_offset_t down = region(control, AOC_DOWN);
    wr(down, 12, rd(down, 16) + SLOTS);
    CHECK(!send_cmd(201, 10, 201, 10, 0));
    if (failures) return 1;
    puts("PASS: two playback cycles, 206/301 counters 4/1 and 8/8, error replies and queue recovery");
    return 0;
}
EOF
} > "$out/test.c"
"${CC:-cc}" -std=c11 -O1 -Wall -Wextra -Werror -fsanitize=undefined "$out/test.c" -o "$out/test"
UBSAN_OPTIONS=${UBSAN_OPTIONS:-halt_on_error=1} "$out/test"
