#!/usr/bin/env python3
"""Test Mali-G710 v10 depth/stencil descriptors on the host and optionally check device logs.

HAKIOS=/path/to/hakios python3 tools/test-mali-zs.py [run/ramoops.log ...]
Requires a host C++17 compiler (CXX). No iOS SDK or device is needed.
"""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def driver_code(source):
    # Keep the actual structs and function bodies, excluding the Darwin/IOKit code.
    # These definitions all close at column zero in c_api_mali.cpp.
    def extract(pattern, name):
        matches = re.findall(pattern, source, re.MULTILINE | re.DOTALL)
        if len(matches) != 1:
            raise ValueError(f'expected one definition of {name}, found {len(matches)}')
        return matches[0]

    yield '''#include <atomic>
#include <cstdio>
#include <cstring>
#include <vector>
#include "hakios-metal/hakios_metal.h"
#include "compile_mali.h"'''
    for name in ('Bo', 'hakios_metal_texture', 'DrawJob'):
        yield extract(rf'^struct {name} \{{.*?^\}};', name)
    yield extract(r'^constexpr uint32_t kIdentitySwizzle\s*=[^;]+;', 'kIdentitySwizzle')
    for name in ('zsOf', 'zsdFromShader', 'describeRaw', 'describeZs'):
        yield extract(rf'^(?:bool|void)\s+{name}\([^;{{]+\{{.*?^\}}', name)


PROBE = r'''
int main() {
    unsigned errors = 0;
    for (unsigned samples : {1u, 4u}) {
        auto check = [&](const char *name, uint32_t got, uint32_t expected) {
            if (got != expected) {
                fprintf(stderr, "%ux %s: got %#010x, expected %#010x\n", samples, name, got, expected);
                ++errors;
            }
        };
        hakios_metal_texture t{};
        t.format = 260;  // Depth32Float_Stencil8, separate planes
        t.width = t.height = 64;
        t.samples = samples;
        t.bo.va = 0x800000100000ULL;
        t.stride = 256;
        t.stencil_stride = 64;
        t.stencil_off = samples * 16384;
        hakios_metal_render_pass p{};
        p.depth = p.stencil = &t;
        p.depth_state_set = p.depth_write = p.stencil_state_set = 1;
        p.depth_compare = 7;
        p.stencil_front_reference = p.stencil_back_reference = 128;
        // map_pass_test: Always, Keep, Replace on depth fail and pass, read/write masks.
        p.stencil_front = p.stencil_back = {7, 0, 2, 2, 0, 0xff};
        DrawJob dj{};
        dj.width = dj.height = 64;
        dj.samples = samples;
        const char *why = nullptr;
        if (!zsOf(&p, dj, 64, 64, true, why)) {
            fprintf(stderr, "map write refused: %s\n", why);
            return 1;
        }
        // Mesa genxml/v10.xml, Depth/stencil: word 4 bit 21 (Shader read only Z/S)
        // stays clear. Check the source, compare and write fields as well.
        check("map replace", dj.zsd[0], 0x82472477);
        check("map write masks", dj.zsd[1], 0x0000ffff);
        check("map reference", dj.zsd[2], 0x8080);
        check("map depth write", dj.zsd[4], 0xecc00000);
        p.depth_load_action = p.stencil_load_action = 1;
        p.depth_compare = 3;  // LessEqual
        p.depth_write = 0;
        p.stencil_front = p.stencil_back = {2, 0, 0, 0, 0x80, 0};  // Equal
        if (!zsOf(&p, dj, 64, 64, true, why)) {
            fprintf(stderr, "map load refused: %s\n", why);
            return 1;
        }
        check("map equal", dj.zsd[0], 0x80020027);
        check("map read masks", dj.zsd[1], 0x80800000);
        check("map depth test", dj.zsd[4], 0x64c00000);
        check("load both", dj.z_load && dj.s_load, 1);

        for (unsigned zs : {1u, 2u, 3u}) {  // depth, stencil, both
            uint32_t w[8]{};
            zsdFromShader(w, zs);
            check("preload stencil", w[0], zs & 2 ? 0xc24f24f7 : 0x00070077);
            check("preload masks", w[1], zs & 2 ? 0xffffffff : 0);
            check("preload depth", w[4], zs & 1 ? 0xeec00000 : 0xe4c00000);
        }
        uint32_t tex[16]{}, plane[16]{};
        describeZs(dj, 3, reinterpret_cast<uint8_t *>(tex), reinterpret_cast<uint8_t *>(plane), 0x20000);
        // Generic Plane: size spans every sample, slice stride only one.
        check("depth size", plane[1], samples == 4 ? 65536 : 16384);
        check("depth slice", plane[6], 16384);
        check("stencil size", plane[9], samples == 4 ? 16384 : 4096);
        check("stencil slice", plane[14], 4096);
        check("stencil base low", plane[10], samples == 4 ? 0x110000 : 0x104000);
        check("stencil base high", plane[11], 0x8000);
        check("depth sample count", tex[3], samples == 4 ? 0x4000 : 0);
        check("stencil sample count", tex[11], samples == 4 ? 0x4000 : 0);
    }
    return errors != 0;
}
'''


def test_host(hakios):
    metal = hakios / 'hakios-metal'
    mali = metal / 'src/mali'
    code = '\n'.join(driver_code((mali / 'c_api_mali.cpp').read_text()))
    with tempfile.TemporaryDirectory(prefix='mali-zs-') as tmp:
        exe = Path(tmp) / 'probe'
        subprocess.run([os.environ.get('CXX', 'c++'), '-std=c++17', '-I', metal / 'include',
                        '-I', mali, '-x', 'c++', '-', '-o', exe], input=code + '\n' + PROBE,
                       text=True, check=True)
        subprocess.run([exe], check=True)
    print('v10 draw, preload and plane descriptors (1x, 4x): PASS')


def test_log(path):
    text = path.read_text(errors='replace')
    if 'GPU_ID 0xa8620004 (arch 10.' not in text:
        raise ValueError(f'{path}: missing Lynx v10 GPU ID')
    lines = re.findall(r'mali_draw_test: ([^\r\n]+)', text)
    # 64x64: the first triangle covers 2016 pixels, leaving 2080 for NotEqual.
    expected = {
        'stencil' + level + ':': r'Equal left grey 2080, flat 0 \(0 wanted\); NotEqual, the stencil loaded: '
                                  r'grey 0, flat 2080 \(the grey before wanted\): WORK'
        for level in ('', ' at level 1')
    }
    for n in (1, 4):
        expected[f"a map's pass, {n} sample(s):"] = (
            r'the flat quad alone one colour over 4096 of 4096 \(0x[0-9a-f]+\); '
            r'the colour quad through the stencil it wrote: 4096 of 4096 drawn; '
            r"a masked quad after it: 4096 of 4096 still the colour quad's \(pixel 0 0x[0-9a-f]+\): WORK")
    expected['msaa depth:'] = 'loaded in a new command buffer, Less kept 4096 of 4096: WORK'
    expected['the first Metal draws'] = 'WORK'
    for label, pattern in expected.items():
        rows = [line for line in lines if line.startswith(label)]
        if len(rows) != 1 or not re.fullmatch(re.escape(label) + ' ' + pattern, rows[0]):
            raise ValueError(f'{path}: expected one successful {label} result, got {rows}')
    for line in lines:
        if 'FAILED' in line:
            raise ValueError(f'{path}: {line}')
    print(f'{path}: stencil L0/L1, map 1x/4x, MSAA depth and Metal draws: PASS')


def main():
    root = Path(__file__).absolute().parents[3]  # hakios/devices/lynx/tools
    if not (root / 'hakios-metal').is_dir():
        root = Path(__file__).resolve().parents[2] / 'hakios-lynx/hakios'
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--hakios', type=Path, default=os.environ.get('HAKIOS', root))
    parser.add_argument('logs', type=Path, nargs='*')
    args = parser.parse_args()
    try:
        test_host(args.hakios)
        for log in args.logs:
            test_log(log)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f'FAIL: {error}')


if __name__ == '__main__':
    main()
