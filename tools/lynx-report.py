#!/usr/bin/env python3
"""Summarize one lynx RAM boot without printing device addresses or nearby BLE devices."""
import sys

if len(sys.argv) != 2:
    sys.exit('usage: lynx-report.py console-ramoops-0')

with open(sys.argv[1], 'rb') as f:
    lines = f.read().replace(b'\0', b'\n').decode(errors='replace').splitlines()

checks = {
    'PCIe': ('LINK UP (L0)', 'THE LINK DID NOT COME UP', 'endpoint not ready'),
    'BHI': ('BHI_EXECENV', 'BHI DOWNLOAD DID NOT COMPLETE', 'WIFI FIRST LOADER', 'PCI status before/after',
            'pre-BHI PBL', 'post-BHI PBL'),
    'Mali': ('the firmware answered the ping', 'submissions through HakiosGPU', 'mali_test: round', 'A SHADER RAN', 'mali: driver loaded'),
    'Metal': ('metal_test:   blits ', 'metal_test:   compute ', 'metal_test:   textures ',
              'metal_test:   threadgroup memory and spills ', 'metal_test:   no ', 'metal_test:   it faulted',
              'mali_draw_test: the first Metal draws', 'mali_draw_test: stencil:', 'mali_draw_test: stencil at level 1:'),
    'Bluetooth': ('lynx_bt: scan:', 'bthost: control connected', 'bluetoothd-why: fatal:',
                  'connection complete status=', 'simple pairing complete status=', 'encryption on status=',
                  'encryption off status=', 'disconnect complete status='),
    'Touch': ('reports in ',),
    'Buttons': ('S2MPG12 STATUS1', 'ACPM power key', 'power key ACPM') + tuple(
        f'lynx_touch: button {key} {edge}' for key in ('power', 'volume down', 'volume up')
        for edge in ('down', 'up')),
    'Audio': ('THE AOC IS UP', 'frames handed over', 'lynx aoc: sound: from Darwin',
              'BOTH SPEAKER AMPLIFIERS ANSWER', 'an amplifier did not answer', 'powered up (PUP_DONE',
              'powered down (PDN_DONE', 'power-up failed', 'power-down failed', 'invalid reply to command', 'DID NOT START',
              'command 206 got reply id', 'EP_SETUP (206):'),
    'Battery': ('failed transfers',),
}
for name, patterns in checks.items():
    print(name + ':')
    found = False
    for pattern in patterns:
        hits = [line for line in lines if pattern in line]
        if hits:
            found = True
            print(f'  [{len(hits)}] {hits[-1][:200]}')
    if not found:
        print('  no matching evidence')
