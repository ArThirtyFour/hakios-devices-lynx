#!/usr/bin/env bash
# Build a separate redwood test volume without modifying userland/root or system.apfs.
set -euo pipefail
H=${HAKIOS:-$(cd "$(dirname "$0")/../../.." && pwd)}
T=${THEOS:-$HOME/theos}
SDK=${SDK:-$T/sdks/iPhoneOS16.5.sdk}
LD64=${LD64:-$T/toolchain/linux/iphone/bin/ld}
STRIP=${STRIP:-$(dirname "$LD64")/strip}
MESA=${MALI_MESA:-$H/xnu-deps/build/mesa26/out-ios}
OUT=${1:?usage: build-mali-test.sh NEW_OUTPUT_DIR}
for f in "$SDK/usr/include/TargetConditionals.h" "$LD64" "$STRIP" "$MESA/archives" "$MESA/cflags" \
    "$H/userland/root/bin/metal_test" "$H/userland/src/mali_test.c" "$H/userland/root/fw/mali_csffw-r54p3.bin"; do
    [[ -s $f ]] || { echo "Missing $f" >&2; exit 1; }
done
mkdir "$OUT"
cd "$OUT"
cp -a "$H/userland/root" root
# The prebuilt test may contain a v11 command stream for the Pixel 8a.
clang -target arm64-apple-ios16.5 --ld-path="$LD64" -isysroot "$SDK" -O1 -framework CoreFoundation \
    -framework IOKit -o root/bin/mali_test "$H/userland/src/mali_test.c"
mkdir mesa
cp "$MESA/archives" mesa/
sed -E "s|-isysroot [^ ]+|-isysroot $SDK|g" "$MESA/cflags" >mesa/cflags
make -C "$H/hakios-metal" ios-mali ARCH=arm64 HAKIOS="$H" SDK="$SDK" MALI_MESA="$PWD/mesa" \
    IOS_LIBTOOL=llvm-libtool-darwin MALI_OUT="$PWD/ios-mali"
P=$H/hakios-metal/plugin
clang -target arm64-apple-ios16.5 --ld-path="$LD64" -isysroot "$SDK" -O1 -bundle -framework Foundation \
    -framework Metal -lobjc -I"$P" -I"$H/hakios-metal/include" -DHAKIOS_METAL_GPU -o HakiosMetal \
    "$P/HakiosMetal.m" "$P/hakios_metallib.c" ios-mali/libhakios-metal.a -lc++ -lz -framework IOKit -framework IOSurface
"$STRIP" -S -x HakiosMetal
cp HakiosMetal root/lib/HakiosMetal.bundle/
if [[ -x root/share/system-apps/MetalTest.app/MetalTest ]]; then
    grep -qxF MetalTest root/lib/HakiosMetal.clients 2>/dev/null || echo MetalTest >>root/lib/HakiosMetal.clients
fi
if [[ -n ${WIFI_FW:-} ]]; then
    cp "$WIFI_FW" root/fw/amss20.bin
fi
if [[ ${DRAW_TEST:-0} == 1 ]]; then
    clang -target arm64-apple-ios16.5 --ld-path="$LD64" -isysroot "$SDK" -O1 -I"$H/hakios-metal/include" \
        -o root/bin/mali_draw_test "$H/userland/src/mali_draw_test.c" ios-mali/libhakios-metal.a \
        -lc++ -lz -framework IOKit -framework IOSurface -framework CoreFoundation
fi
cat >root/etc/rc.jobs <<'EOF'
/redwood/bin/rwtouch wait 12
/redwood/bin/mali_test 3
/redwood/bin/metal_test blits
/redwood/bin/metal_test compute
EOF
if [[ ${AUDIO_TEST:-0} == 1 ]]; then
    # Keep the speakers disabled for the diagnostic image (speaker=0).
    test -x root/bin/sound_test
    cp "${AOC_FW:-$H/../fw-audio/aoc.bin}" root/fw/aoc.bin
    echo '/redwood/bin/sound_test wait 15 route level 0.015 tone 1 440 660' >>root/etc/rc.jobs
fi
if [[ ${DRAW_TEST:-0} == 1 ]]; then
    echo '/redwood/bin/mali_draw_test' >>root/etc/rc.jobs
fi
python3 "$H/tools/apfs/mkapfs.py" -z --plain fw -o root.apfs redwood=root
