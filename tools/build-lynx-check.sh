#!/usr/bin/env bash
# Assemble a finite RAM-boot test without rebooting a phone or writing to its storage.
set -euo pipefail
umask 077
P=$(cd "$(dirname "$0")/.." && pwd)
export HAKIOS=${HAKIOS:-$(cd "$P/../.." && pwd)}
export FW=${FW:-$P/fw-lynx}
export WIFI_FW=${WIFI_FW:-$FW/amss20.bin}
out=${1:?usage: build-lynx-check.sh NEW_OUTPUT_DIR}
stock=${BOOT_IMG:?set BOOT_IMG to the absolute path of your stock boot image}
raw=${RAW_IMAGE:?set RAW_IMAGE to the absolute path of the decompressed kernel Image}
for path in "$stock" "$raw" "$FW/hpbtfw21.tlv" "$FW/hpnv21.bin" "$WIFI_FW" "$HAKIOS/userland/system.apfs"; do
    [[ $path == /* && -s $path ]] || { echo "Missing or relative input: $path" >&2; exit 1; }
done
speaker=${SPEAKER:-0}
[[ $speaker == 0 || $speaker == 1 ]] || { echo 'SPEAKER must be 0 or 1' >&2; exit 1; }
mkdir "$out"
out=$(cd "$out" && pwd)
cp -r "$P/lynxld" "$P/gspe-plan.c" "$P/gspe-plan.h" "$out/"
RETURN_AFTER=120 sh "$out/lynxld/build.sh"
cc -O2 -Wall -Wextra -Werror "$P/tools/lynxrun.c" -o "$out/lynxrun" -lusb-1.0
bash "$P/tools/relink-lynx.sh" "$out/xnu"
DRAW_TEST=1 AUDIO_TEST=1 bash "$P/tools/build-mali-test.sh" "$out/userland"
cd "$out"
mv userland/root.apfs root.apfs
args="hakios_kver=2.3.4-hakios-darwin22.5-gs201-lynx epoch=$(date +%s)"
args+=" mali_keep=1 mali_delay=3 metal=1 fb_hz=60 fb_threads=3"
args+=" trusty=3 aoc=3 amp=2 aocsound=1 speaker=$speaker amp_gain=0 aocsound_gain=0 aocvol=300"
args+=" wifi=2 wifi_delay=8"
echo "$args" >boot.args
python3 "$P/tools/mkimg-lynx.py" "$stock" "$raw" lynxld/out/lynxld.bin lynx.img \
    --gspe xnu/kernel.gspe --rd root.apfs --usb-rd --cmd "$args"
sha256sum lynx.img lynxrun root.apfs xnu/kernel.gspe >manifest.sha256
sha256sum -c manifest.sha256
sha256sum "$HAKIOS/userland/system.apfs" >system.sha256
