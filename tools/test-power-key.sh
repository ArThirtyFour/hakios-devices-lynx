#!/usr/bin/env bash
# Exercise the same polling routine as the kernel with RAM standing in for ACPM.
set -euo pipefail
src=$(dirname "$0")/../drivers/input/hakios.lynx_touch.c
d=$(mktemp -d "${TMPDIR:-/tmp}/lynx-key.XXXXXXXX")
trap 'rm -rf -- "$d"' EXIT
{
cat <<'EOF'
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef uintptr_t vm_offset_t;
static uint32_t mem[0x48000 / 4], mbox[64];
static uint64_t now;
static unsigned events;
static bool wifi_rails_done;
#define HAKIOS_BUTTON_LOCK 42
#define tlog(...) ((void)0)
#define NSEC_PER_MSEC 1000000
static uint32_t rd(uintptr_t a) { return *(uint32_t *)a; }
static void wr(uintptr_t a, uint32_t x) { *(uint32_t *)a = x; }
static uint64_t mach_absolute_time(void) { return now; }
static void clock_interval_to_deadline(int n, int scale, uint64_t *at) { *at = now + n * scale; }
static void button_edge(const char *name, uint32_t record, bool down) {
    assert(!strcmp(name, "power") && record == HAKIOS_BUTTON_LOCK);
    assert(down == (events % 2 == 0));
    events++;
}
EOF
sed -n '/^#define KEY_SRAM_SIZE/,/^static void$/ { /^static void$/!p; }' "$src"
echo 'static void'
sed -n '/^power_poll(void)/,/^}/p' "$src"
cat <<'EOF'
static void init(void) {
    memset(&power, 0, sizeof power);
    memset(mem, 0, sizeof mem);
    power.sram = (uintptr_t)mem;
    power.mbox = (uintptr_t)mbox;
    mem[0xa018/4] = 3;
    mem[0xa008/4] = 0xc000;
    uint32_t desc[] = {2,0,0,1,0x100,0x104,0x200,0,0,0,0x108,0x10c,0x300,4,16};
    memcpy(&mem[(0xc000 + 2 * 0x48)/4], desc, sizeof desc);
}
static void sample(bool down) {
    power_poll();
    assert(power.pending);
    unsigned rear = power.rear;
    uint32_t req = rd(power.req_base + 16 * rear);
    assert((req & 65535) == 0x10a && !rd(power.req_base + 16 * rear + 4));
    wr(power.req_rear, rd(power.req_front));
    wr(power.rsp_base + 16 * rear, req);
    wr(power.rsp_base + 16 * rear + 4, down << 8);
    wr(power.rsp_front, (rear + 1) % power.len);
    power_poll();
    assert(!power.pending && power.sram);
}
int main(void) {
    init();
    power.wait_wifi = true;
    power_poll();
    assert(!power.pending && !power.len);
    wifi_rails_done = true;
    sample(true); sample(true); sample(false);
    assert(events == 0);
    for (unsigned i = 0; i < 70; i++) { sample(true); sample(true); sample(false); }
    assert(events == 140);
    power_poll(); now = power.deadline; power_poll();
    assert(!power.sram && events == 140);
    init(); mem[(0xc000 + 2 * 0x48 + 0x30)/4] = 0x200;
    power_poll();
    assert(!power.pending && !power.sram);
    puts("PASS: ACPM handoff, held key, 70 simulated presses, sequence wrap, timeout and invalid queue");
}
EOF
} >"$d/key.c"
"${CC:-cc}" -std=c11 -Wall -Wextra -Werror -fsanitize=undefined -fno-sanitize-recover=all "$d/key.c" -o "$d/key"
"$d/key"
