#!/usr/bin/env bash
# Incremental Linux build for an existing XNU 8796 DEVELOPMENT/BCM2837 build.
# Keep the original build archive intact. Use a fresh output directory.
set -euo pipefail
device=$(cd "$(dirname "$0")/.." && pwd)
H=${HAKIOS:-$(cd "$device/../.." && pwd)}
source "$H/xnu-env.sh"
B=$XNU_SRC/BUILD/obj/DEVELOPMENT_ARM64_BCM2837
ld=${LD64:-$THEOS/toolchain/linux/iphone/bin/ld}
strip=${STRIP:-$(dirname "$ld")/strip}
manifest=${MKPE:?set MKPE to an absolute mkpe-manifest.py path}
out=${1:?usage: relink-lynx.sh NEW_OUTPUT_DIR}
mkdir "$out"
out=$(cd "$out" && pwd)
base=$B/mach.development.bcm2837.link/mach.development.bcm2837
cd "$B/bsd/DEVELOPMENT"
IFS= read -r line < .CFLAGS
# XNU's saved command flattens the one quoted expression into multiple words.
expr='-DCONFIG_NMBCLUSTERS=((1024 * 256) / MCLBYTES)'
line=${line/"$expr"/"${expr// /}"}
read -ra args <<< "$line"
[[ ${args[0]} == xnu-clang && $line == *-DHAKIOS_LYNX_WIFI* ]] || exit 2
llvm-ar t "$base.a" > "$out/members"
for src in "$device"/drivers/*/hakios.lynx_*.c; do
    name=${src##*/}
    obj=${name%.c}.o
    grep -Fxq "$obj" "$out/members" || { echo "Missing archive member: $obj" >&2; exit 1; }
    "$XNUDEPS/host/bin/xnu-clang" "${args[@]:1}" -c "$src" -o "$out/$obj"
done
cd "$out"
# Keep only the linked artifacts by default. A partial archive cannot be used for a retry.
trap 'rm -f -- "$out/kernel.a"' EXIT
cp "$base.a" kernel.a
llvm-ar r kernel.a ./*.o
read -ra flags < "$B/.LDFLAGS"
read -ra libs < "$base.linkarchives"
[[ ${flags[0]} == xnu-clang++ && ${flags[-1]} == -lcc_kext ]] || exit 2
# Use the existing static archives. Unresolved compiler helpers must fail the link.
clang++ -target arm64-apple-ios16.5 --ld-path="$ld" "${flags[@]:1:${#flags[@]}-2}" \
    -Wl,-force_load,"$out/kernel.a" "${libs[@]}" -o kernel.full
"$strip" -S kernel.full -o kernel
python3 "$manifest" <kernel >kernel.gspe
python3 "$device/tools/check-gspe.py" kernel.gspe
