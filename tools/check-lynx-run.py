#!/usr/bin/env python3
"""Check selected hardware diagnostics in a single Pixel 7a ramoops capture."""
import argparse
import re
from pathlib import Path

checks = {
    'display': ([r'decon_trig=0x[0-9a-f]*[13579bdf]\b'], []),
    'gpu': (['3 of 3 submissions through HakiosGPU ran the shader', 'blits WORK', 'compute WORKS',
             'textures WORK', 'threadgroup memory and spills WORK', 'the first Metal draws WORK'],
            [r'(?:mali_draw_test|metal_test): .*FAILED', r'mali_test: .*not done']),
    'bluetooth': ([r'lynx_bt: scan: [1-9]\d* advertising reports', 'control connected by bluetoothd'],
                  ['bluetoothd-why: fatal:', 'lynx_bt: the chip does not answer']),
    'bt-link': ([r'lynx_bt: HCI (?:LE )?connection complete status=0x00'], ['bluetoothd-why: fatal:']),
    'bt-pair': (['lynx_bt: HCI simple pairing complete status=0x00'], ['bluetoothd-why: fatal:']),
    'touch': ([r'\(0 bad\), [1-9]\d* finger positions'], [r'\([1-9]\d* bad\)', r'SPI timeouts [1-9]']),
    'charging': ([r' [1-9]\d* mA, .*external 1 status 1; 0 failed transfers'],
                 [r'[1-9]\d* failed transfers', 'the fuel gauge did not answer']),
    'audio': (['THE AOC IS UP', 'BOTH SPEAKER AMPLIFIERS ANSWER', '48000 of 48000 frames handed over',
               r'; [1-9]\d* fed to the AoC', r'the stream started [1-9]\d* times'],
              ['DID NOT START', 'an amplifier did not answer', r'[1-9]\d* underruns', r'EP_SETUP2? \(\d+\): FAILED']),
    'amps': ([f'lynx amp: {side}{event}' for side in ('left', 'right')
              for event in (': powered up', ' on: .*PLL locked', ': powered down')],
             ['power-up failed', 'power-down failed', 'TEMP ERROR', 'AMP SHORT', 'BOOST SHORT', 'BOOST OVP']),
    'pcie': ([r'LINK UP \(L0\)', 'wifi vendor/device 0x110317cb', 'wifi bar0 now 0x60200004',
              'BHI version'], ['endpoint not ready']),
    'sbl': ([r'WIFI FIRST LOADER \(SBL\) RUNNING'], ['BHI DOWNLOAD DID NOT COMPLETE']),
}
for key in ('power', 'volume down', 'volume up'):
    checks[key.replace(' ', '-')] = ([f'lynx_touch: button {key} {edge}' for edge in ('down', 'up')], [])
checks['power'][1].extend(['power key ACPM timeout', 'unexpected ACPM power key reply',
                           'S2MPG12 STATUS1 read error', 'invalid ACPM power key channel'])


def complete_cycles(text, side):
    # The driver logs the on-status immediately after each successful power-up.
    powered = locked = False
    for edge, lock in re.findall(rf'lynx amp: {side}(?:: powered (up|down)| on: .*?(PLL locked))', text):
        if edge == 'up':
            if powered:
                return False
            powered, locked = True, False
        elif lock:
            locked = powered
        elif not powered or not locked:
            return False
        else:
            powered = False
    return not powered


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('log', type=Path)
parser.add_argument('--framebuffer', type=Path, help='defaults to fb.raw beside the log')
parser.add_argument('checks', nargs='+', choices=checks)
args = parser.parse_args()
with open(args.log, 'rb') as f:
    text = f.read().decode(errors='replace')
failed = False
for name in args.checks:
    required, errors = checks[name]
    missing = [p for p in required if not re.search(p, text)]
    faults = [p for p in errors + [r'panic\(cpu'] if re.search(p, text)]
    if name == 'amps':
        for side in ('left', 'right'):
            if not complete_cycles(text, side):
                missing.append(f'{side} complete on/off cycle with PLL lock')
    if name == 'display':
        path = args.framebuffer or args.log.with_name('fb.raw')
        if not path.is_file():
            missing.append('framebuffer capture')
        elif path.stat().st_size != 1080 * 2400 * 4:
            faults.append('unexpected framebuffer size')
        else:
            pixels = path.read_bytes()
            if pixels.count(pixels[:4]) == 1080 * 2400:
                faults.append('uniform framebuffer')
    if missing or faults:
        failed = True
        print(f'{name}: {"FAIL" if faults else "UNVERIFIED"}; missing={missing}, errors={faults}')
    else:
        print(f'{name}: PASS')
raise SystemExit(int(failed))
