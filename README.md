# hakios-devices-lynx

HakiOS for the **Google Pixel 7a (lynx)**: Google Tensor G2 (**gs201**), Mali-G710, UFS. The user space of
iOS 16.5 (launchd → backboardd → SpringBoard) on Apple's open XNU kernel (xnu-8796.121.2, Darwin 22.5), with
this phone's own loader and drivers.

This is a [HakiOS](https://github.com/oosexgang/hakios-xnu-kernel) device repository: clone it as
`devices/lynx` of the HakiOS tree. Beside the device layer it carries what the common repository has no
equivalent of for this phone: its loader (`lynxld/`), the tools that pack and feed it, and the hardware
probes the drivers were worked out with.

**Nothing on the phone is written.** Every run is `fastboot boot` into RAM: no partition is flashed, no slot is
changed, and the next reboot is Android again. The system image is not on the phone either: the loader takes
it from the computer over USB at every boot.



### Things to know before running it

- **Heat.** Nothing in this port watches the temperature. With all clusters at their top rates the SoC's own
  hardware trip reset the phone 40 seconds into the boot; the rates above are a guess at "safe", tried for
  4.5 minutes and no longer.
- **It runs until you stop it.** The loader gives the kernel no time limit (`RETURN_AFTER "0"` in
  `lynxld/lynxld.c`). Hold the power key for 10–15 s to reset the phone into Android.
- **Android will say "watchdog" or "longkey" as the boot reason** after a run: the bootloader's watchdogs and the
  long key are how these runs end.

## What is here

- `device.conf`, `configs/`, `soc/` — the device layer HakiOS reads (`make lynx_defconfig`).
- `drivers/` — touch and buttons, battery, GPU, Bluetooth, PCIe Wi-Fi diagnostics, Trusty, AoC and speaker amplifiers.
- `xnu/start-el2-secondary.patch` — a change to XNU's `start.s`: on this SoC a core started with PSCI CPU_ON
  arrives in EL2, and is brought down to EL1 before the kernel's own reset code. Without it only one core runs.
- `gspe-plan.c`, `gspe-plan.h` — the reader of the kernel container the loader is given (see "Build").
- `lynxld/` — the loader. `acpm/` and `usb/` in it are the ACPM client and the DWC3 gadget of
  [PixOS](https://github.com/PixOS-Project/pixelios-kernel) (MIT, their licence file beside them), with this
  SoC's addresses.
- `probes/` — small programs put in the loader's place, one question each (ACPM, the touch rails, the touch
  SPI, the Bluetooth UART, the Bluetooth firmware, PCIe and the Wi-Fi chip). `probes/SOURCES.md` says which
  vendor sources each register came from.
- `tools/` — `mkimg-lynx.py` (the `fastboot boot` image), `check-gspe.py`, `lynxrun.c` (the computer's side of
  the USB transfer).

## Not here, by design

No file of iOS, no firmware of the phone, no boot image or kernel of Android, no device tree pulled from a
phone, no `identity.h` (made from your own IPSW), no log with a device's data. `LEGAL.md` says it in full.
Build outputs are ignored by `.gitignore`.

## Build

You need an **unlocked bootloader**, the HakiOS tree with its toolchain (`clang`, `ld.lld`, `llvm-objcopy`,
`lz4`, `libusb-1.0`), and an IPSW of your own (iPhone10,3/10,6, iOS 16.5, 20F66 is what this was done with).

1. HakiOS, this repository in it, and the Darwin user space from your IPSW (HakiOS's own documentation has the
   details of the last two commands):
   ```
   git clone https://github.com/oosexgang/hakios-xnu-kernel hakios && cd hakios
   git clone https://github.com/ArThirtyFour/hakios-devices-lynx devices/lynx
   make unpack IPSW=/path/to/your.ipsw
   PREBUILT=1 REST=1 userland/build.sh          # userland/system.apfs and userland/root.apfs
   xnuloader/mkidentity.sh                      # xnuloader/identity.h
   ```
2. The kernel. `make kernel` stops with an error at its last step (`check_all_exports`); the kernel is built
   by then:
   ```
   make lynx_defconfig
   xnu/apply.sh
   patch -p1 -d xnu-src/xnu-8796.121.2 < devices/lynx/xnu/start-el2-secondary.patch
   make kernel JOBS=8
   K=xnu-src/xnu-8796.121.2/BUILD/obj/DEVELOPMENT_ARM64_BCM2837/mach.development.bcm2837
   ```
3. The kernel as the loader takes it (GSPE), with `mkpe-manifest.py` of the Pixel 7 work this port's loader
   format comes from ([hakios-gs201](https://github.com/jiracipika/hakios-gs201), `gsloader/`):
   ```
   python3 mkpe-manifest.py < $K > kernel.gspe
   python3 devices/lynx/tools/check-gspe.py kernel.gspe
   ```
4. From **your own phone**, in Android with root: its `boot_a` (the container the image is made in; it is only
   read) and, for Bluetooth and Wi-Fi, three firmware files:
   ```
   adb shell su -c 'dd if=/dev/block/by-name/boot_a' > boot_a.img
   python3 - <<'EOF'
   import struct, subprocess
   d = open('boot_a.img', 'rb').read()
   open('kernel.lz4', 'wb').write(d[4096:4096 + struct.unpack_from('<I', d, 8)[0]])
   subprocess.run(['lz4', '-d', '-f', 'kernel.lz4', 'Image'], check=True)
   EOF
   mkdir -p devices/lynx/fw-lynx
   adb pull /vendor/firmware/hpbtfw21.tlv devices/lynx/fw-lynx/
   adb pull /vendor/firmware/hpnv21.bin devices/lynx/fw-lynx/
   adb pull /vendor/firmware/amss20.bin devices/lynx/fw-lynx/    # the Wi-Fi driver's (drivers/wifi, wifi=N)
   ```
   For a BHI comparison, boot `wifi=3 wifi_iatu=1 wifi_dl_s=8` first, then repeat with
   `wifi_low_sbl=1` on the same rebuilt `lynxld` and kernel. The second run places only the
   first 512 KiB at `0xf0000000` (low DRAM layout from [qkuz](https://github.com/qkuz/hackios-lynx-27.2)).
   This experimental range lies outside XNU RAM and has no fixed reservation in Android's DTB.
   The driver requires `/chosen/lynx-wifi-sbl` from this loader; avoid other loader layouts.
   Compare `PCI status before/after BHI` and `BHI_EXECENV` in ramoops. `EXECENV=1` means
   the SBL started. Step 4 is skipped if the SBL fails to start.

   The Wi-Fi driver reads `fw/amss20.bin` of the small image, so before `userland/build.sh` put it where
   that script copies firmware from: `cp devices/lynx/fw-lynx/amss20.bin ../fw-wifi/` (or add a line to
   `userland/build.sh` beside the other `../fw-*`).
5. The loader and the image:
   ```
   devices/lynx/lynxld/build.sh
   python3 devices/lynx/tools/mkimg-lynx.py boot_a.img Image devices/lynx/lynxld/out/lynxld.bin lynx.img \
       --gspe kernel.gspe --rd userland/root.apfs \
       --cmd "hakios_kver=2.3.4-hakios-darwin22.5-gs201-lynx epoch=$(date +%s)"
   cc -O2 -o lynxrun devices/lynx/tools/lynxrun.c -lusb-1.0
   ```

## Combined hardware test build

Hardware status and limitations are tracked in `device.conf`. The Wi-Fi tests verify PCIe and
MHI registers; firmware startup still times out. The Bluetooth checks cover discovery and daemon
startup. The Metal tests run offscreen, with the system compositor using software rendering.

The local build used the common tree at `cdc5541873b689187e66a277e7115de0fdf2dd02` with
Lynx-specific userland changes. On that base apply `xnu/mali-v10.patch` first, followed by
`xnu/mali-v10-stencil.patch`, from the common tree root. The latter fixes the G710 name and
v10 depth/stencil and multisample descriptors. Use the v10 version of `userland/src/mali_test.c`.
The PCIe and Mali changes reference [qkuz's Lynx port](https://github.com/qkuz/hackios-lynx-27.2).

After the initial kernel and userland builds, run this from the common tree with the arm64
Mesa archives and Linux toolchain described below. Use a new private output directory; it
will contain firmware, the ramdisk and device-specific boot files. This command only builds.

```sh
HAKIOS="$PWD" MKPE="$PWD/mkpe-manifest.py" BOOT_IMG="$PWD/boot_a.img" RAW_IMAGE="$PWD/Image" \
    bash devices/lynx/tools/build-lynx-check.sh /tmp/lynx-hardware-test
```

The test uses `RETURN_AFTER=120`, `wifi=2`, the Metal test clients and the audio queue.
`SPEAKER=0` is the default. `SPEAKER=1` enables the amplifiers at minimum analog gain and
the test plays a one-second low-level tone. Keep the phone away from your ears. Override
`FW`, `AOC_FW` and `WIFI_FW` with absolute paths if your phone's files are elsewhere.

Use the resulting `lynx.img` for RAM boot. Pass `system.apfs`, an existing output directory
and the matching `root.apfs` to the freshly built `lynxrun`, in that order. Save the next
Android boot's `console-ramoops-0` alongside `fb.raw` before starting another run.

## Incremental driver builds

On Linux with a matching XNU 8796 DEVELOPMENT/BCM2837 build, use the saved C flags and
kernel archive to rebuild the Lynx C drivers in a fresh directory:

```sh
HAKIOS="$PWD" MKPE=/absolute/path/to/mkpe-manifest.py \
    bash devices/lynx/tools/relink-lynx.sh /tmp/lynx-kernel-test
```

Use the resulting `kernel.gspe` in the image command. Set `LD64` and `STRIP` for alternate
cctools paths. A change to the kernel configuration, shared headers or IOKit C++ code needs a
full build. The incremental script keeps those parts of the existing archive.

## Mali and Metal diagnostics (arm64, iOS 16.5)

With `userland/root` built, the iPhoneOS 16.5 SDK, Linux Theos tools, `llvm-libtool-darwin` and
the arm64 Mesa archives in `xnu-deps/build/mesa26/out-ios`, run from the HakiOS tree:

```sh
HAKIOS="$PWD" bash devices/lynx/tools/build-mali-test.sh /tmp/lynx-metal-test
```

Use a new output directory. Set `LD64` and `STRIP` if the cctools executables are outside Theos.
Package the resulting `root.apfs` instead of `userland/root.apfs`, with the same `system.apfs`.
Add `mali_keep=1 mali_delay=3 metal=1` to the boot arguments and leave Wi-Fi off for this test.
Set `DRAW_TEST=1` during the test build to include `mali_draw_test` (offscreen draws including
stencil and MSAA). Use USB transfer below if the resulting image is too large to embed.
The diagnostic jobs replace `rc.jobs` only in the copy. Look for `mali_test:`, `metal_test:`,
`HakiosGPU` and `HakiosMetal` in ramoops. Shader submission, Metal blits and Metal compute are
separate checks. This plug-in does not test CoreAnimation rendering. To summarize a saved log:
`python3 devices/lynx/tools/lynx-report.py console-ramoops-0`.

For a pass/fail check, select the probes that actually ran, for example:
`python3 devices/lynx/tools/check-lynx-run.py console-ramoops-0 display gpu bluetooth charging touch`.
`display` checks the DECON trigger and a nonuniform 1080×2400 capture in `fb.raw` beside the log.
Missing evidence returns `UNVERIFIED` and a nonzero exit status. `bluetooth` checks LE discovery
and daemon attachment. `bt-link` requires a successful Classic or LE connection event and
`bt-pair` requires Classic Simple Pairing Complete. Neither verifies a saved BLE bond.
`pcie` checks the link and registers, and `sbl` checks firmware startup.
`audio` checks that the DSP received frames; `amps` checks transitions and PLL lock on both chips.
Pairing, physical sound and screen output still need an observer.

For a host regression test of the Mali v10 depth/stencil and multisample descriptors, run
`HAKIOS="$PWD" python3 devices/lynx/tools/test-mali-zs.py` from the common tree. Append one or
more saved `ramoops.log` paths to check the offscreen stencil and map passes from hardware.

## Large root volumes over USB

For volumes containing the AoC firmware, rebuild `lynxld` and `lynxrun` from the same revision.
Add `--usb-rd` to the `mkimg-lynx.py` command above, keeping `--rd` set to the finished root volume.
The boot image embeds its length and CRC instead of its contents. Transfer the exact same volume
after the system image with `./lynxrun userland/system.apfs out/ userland/root.apfs`.
`RAMDISK OK` confirms receipt and CRC validation. The default embedded format remains supported.

For a combined test, set `DRAW_TEST=1 AUDIO_TEST=1` when running `build-mali-test.sh`.
`AOC_FW` defaults to `$HAKIOS/../fw-audio/aoc.bin`. Use your device's firmware and add
`trusty=3 aoc=3 amp=2 aocsound=1 speaker=0 amp_gain=0` to the Metal test arguments.
This checks the audio queue, AoC and amplifier configuration with the speakers off. Check
`fed to the AoC` and `failed transfers` in ramoops after the test; queue submission alone
does not establish playback.

For a combined PCIe test, set `WIFI_FW` to the absolute path of your own `amss20.bin` when
building the test volume. Add `wifi=2 wifi_delay=8` to check the link and MHI registers.
Only `wifi=3` and higher attempt the firmware transfer. With a Bluetooth-free loader and a powered-off
radio, `wifi_cold=1` allows BUCK and WLAN_EN to settle before PHY activation. It temporarily
applies weak pull-ups if the UART pins are inputs.
The low-address and cold-start options are experimental and disabled by default.

Run `bash devices/lynx/drivers/aoc/test-protocol.sh` to exercise the audio control queue on the
host, including the 28-byte reply with ID 301 observed for EP_SETUP on the Pixel 7a.
`bash devices/lynx/tools/test-power-key.sh` checks the Power polling code with simulated PMIC
replies, including a key held at startup, counter wrap and timeouts. Hardware button checks
require a press and release of each physical key during a run.

## Run

```
adb reboot bootloader
fastboot boot lynx.img
./lynxrun userland/system.apfs out/        # sends 2.4 GB over USB, about a minute
```

`lynxrun` needs access to the USB device `18d1:d00d` (a udev rule, or root). The home screen is there one and a
half to two minutes after `JUMP`; with Bluetooth in the loader about 14 seconds more.

After the run, back in Android, what the loader and the drivers said is in
`/sys/fs/pstore/console-ramoops-0` (root): the loader's stages, then lines beginning `lynx_touch:`,
`lynx_battery:`, `lynx_bt:`, `lynx_wifi:`.

## Probes

A probe is built with `probes/build.sh <name>`, packed with `tools/mkimg-lynx.py` in the loader's place (with
any `--gspe`), and started with `fastboot boot`. It writes into ramoops, and the bootloader's watchdog brings
Android back about 100 seconds later. Each one switches off what it switched on.

| Probe | What it asks |
| --- | --- |
| `acpmprobe` | is the ACPM mailbox where the device tree says, and can the PMIC be read through it |
| `tpower` | do the touch rails (LDO25M, LDO26M) come up, and does the chip then raise its interrupt line |
| `tspi` | does the Goodix chip answer on SPI |
| `btprobe` | does the Bluetooth half answer on its UART |
| `btfw` | does it take its firmware and run it |
| `pcieprobe` | does PCIe RC 1 link up, is the Wi-Fi chip there, does it take the first part of its firmware (it does not) |
| `gpuprobe` | is the Mali-G710 powered and does it obey: identity, a soft reset, the L2 cache on and off |
| `gpumcu` | does the GPU's own processor boot Arm's CSF firmware (needs `mali_csffw-r54p3.bin` in `fw-lynx/`) and answer a ping |

## Licences

- `drivers/` and `xnu/` are a derivative work of Apple's XNU and of HakiOS's drivers: Apple Public Source
  License 2.0, as HakiOS's `LICENSE.APSL`.
- `lynxld/acpm/` and `lynxld/usb/`: MIT, PixOS-Project contributors (`LICENSE.PixOS-MIT` in each).
- `probes/gs201_cal.h` is Google's and Samsung's PCIe PHY calibration, statement for statement: GPL-2.0-only,
  and so is `probes/pcieprobe.c`, which includes it.
- Everything else here: MIT, as HakiOS's own device layer is.

`LICENSE` has the same with the texts.
