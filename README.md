# Meshtastic Kid-Lock (`MESHTASTIC_KIDLOCK`)

An unofficial, board-agnostic kid-locked (read-only kiosk) build of [Meshtastic Firmware](https://github.com/meshtastic/firmware) pinned to upstream **`v2.7.26.54e0d8d`** (`-D MESHTASTIC_KIDLOCK`).

Builds tag their firmware version as **`2.7.26.kidlock`** (fitting Meshtastic's 17-character protobuf limit and iOS/Android version parsers) and display **`Ver: 2.7.26-kidlock`** on the device's `System` screen so locked radios are immediately distinguishable from stock firmware.

![Overview of all 8 kid-locked 128x128 BaseUI OLED screens](docs/screens/overview_grid.png)

## What This Build Does

* **All BaseUI information screens remain visible and browsable** (`Home`, `Messages`, `Clock`, `Position/GPS`, `LoRa`, `Node Lists`, `Position Lists`, `Favorites`, `System`), with normal Left/Right frame cycling and Up/Down scrolling.
* **No settings changes possible from the device:**
  * Pressing **Select** on `LoRa`, `System`, `Position`, `Clock`, `Node Lists`, `Position Lists`, `WiFi`, or `Favorites` flashes **`Settings locked`** for 2 seconds with no menu. Unreachable settings-menu code paths are compiled out entirely (reclaiming ~25 KB of flash on nRF52840).
  * **Home** keeps only `Back`, `Temporarily Mute`/`Unmute` (RAM-only), `Sleep Screen` (or RAM-only `Toggle Backlight` on E-Ink boards like `t-echo`, with no flash writes), and `Send Position`/`Send Node Info`.
  * **Messages** keeps only `Back`, `Reply`, `View Chats` (read-only), and a conditional **`Resend Failed`** option (`Resend` on `< 96 px` screens) whenever your latest outgoing Channel 0 message failed (`X`), backed by per-message `request_id` ACK/NACK tracking (survives intervening traffic on other channels), late-ACK retirement, `MessageStore` pool-wrap invalidation, radio-rejection draft preservation (`Send failed`), and active menu/keyboard/alert banner protection; flash-persisted `Mute Channel` and destructive `Delete` are compiled out.
  * **Hardware button lockdown across boards:** Disables software shutdown, factory reset, and triple-click GPS toggle on `CANCEL_BUTTON_PIN` (SuperBase, Wio Tracker L1) and `BUTTON_PIN` (Heltec V3, T-Beam, RAK4631, T-Echo, T1000-E), plus blocks shutdown, factory-reset, GPS-toggle, Bluetooth-toggle, reboot, and brightness shortcuts across `SystemCommandsModule` and `ExpressLRSFiveWay` (including from physical keyboards like T-Deck / CardKB). *On switchless boards (T-Echo, T1000-E, cased Heltec V3), power off via the Meshtastic phone app or CLI.*
* **On-device sending locked strictly to Channel 0 (Primary Channel):**
  * Works with **Preset Canned Messages**, **on-screen QWERTY keyboards** (`OnScreenKeyboardModule` on trackball/encoder boards like SuperBase, and `USE_VIRTUAL_KEYBOARD` on touchscreen BaseUI boards like `t-watch-s3`, `rak_wismeshtap`, or `tbeam-displayshield`), and **physical QWERTY keyboards** (T-Deck BaseUI / CardKB).
  * `[Select Destination]` is compiled out, `Tab` switching is blocked, destination-selection state self-heals to `ACTIVE`, and all launch, reply, direct-typing, and `sendText()` paths hard-clamp to Channel 0 broadcast (`NODENUM_BROADCAST`, `channel=0`, `pki=false`).
* **Fail-closed on unsupported UI stacks:** Compiling with `-D MESHTASTIC_KIDLOCK` aborts with a compile-time `#error` on MUI touchscreens (`HAS_TFT=1`, e.g., `t-deck-tft`) and InkHUD (`MESHTASTIC_INCLUDE_NICHE_GRAPHICS`, e.g., `t-echo-inkhud`) so an unlocked UI can never be shipped silently.
* **Bluetooth & USB stay 100% stock:** `AdminModule`, `PhoneAPI`, and BLE are untouched so parents can administer presets, channels, and favorites from the Meshtastic app.
  * **Recommended:** Follow the **[Two-Layer Lock Setup Guide](docs/TWO_LAYER_LOCK.md)** to add a **Fixed Bluetooth PIN** (Option 2A) or **Managed Mode + PKI Admin Key** (Option 2B) so unauthorized phones cannot pair over Bluetooth.

---

## Prebuilt Boards (GitHub Releases - 11 Targets)

Every release automatically builds, verifies, and publishes checksummed firmware for **11 popular targets across 4 MCU families** (and `./build.sh --board <env>` supports *any* BaseUI or headless Meshtastic board):

| Board (`--board`) | MCU Arch | Display / Controls | Release Artifact(s) |
| --- | --- | --- | --- |
| `muzi-base` | nRF52840 | 128x128 OLED, trackball, Cancel button, on-screen keyboard | `.uf2`, `-ota.zip` |
| `rak4631` | nRF52840 | WisBlock OLED BaseUI | `.uf2`, `-ota.zip`, `.hex` |
| `t-echo` | nRF52840 | E-Ink BaseUI (RAM-only frontlight) | `.uf2`, `-ota.zip` |
| `seeed_wio_tracker_L1` | nRF52840 | OLED + joystick, Cancel button | `.uf2`, `-ota.zip` |
| `heltec-mesh-node-t114` | nRF52840 | ST7789 TFT BaseUI | `.uf2`, `-ota.zip` |
| `tracker-t1000-e` | nRF52840 | **Headless tracker** (blocks button shutdown & GPS toggle; keeps double-click Ping) | `.uf2`, `-ota.zip` |
| `heltec-v3` | ESP32-S3 | 128x64 OLED, single button | `.factory.bin`, `.bin`, `littlefs` |
| `tbeam` | ESP32 | 128x64 OLED, GPS, single button | `.factory.bin`, `.bin`, `littlefs` |
| `t-deck` | ESP32-S3 | BaseUI ST7789 + physical QWERTY (Ch 0) + trackball | `.factory.bin`, `.bin`, `littlefs` |
| `heltec-wireless-tracker` | ESP32-S3 | BaseUI ST7735 + GPS | `.factory.bin`, `.bin`, `littlefs` |
| `pico` | RP2040 | RP2040 BaseUI | `.uf2` |

> **Hardware Testing Status:** Physically tested on **`muzi-base`** (Muzi Works SuperBase). The other 10 prebuilt targets are verified via full PlatformIO builds, ARM/Xtensa ELF symbol & disassembly audits, `200 / 200` native simulation tests, and binary marker/checksum checks, but have not yet been flashed onto physical hardware - community test reports and PRs are welcome.

> **Note on Seeed SenseCAP Mesh-Tracker X1 (`seeed_mesh_tracker_X1`):** Added upstream in Meshtastic `v2.8.x` Alpha (not present in `v2.7.26` Beta). It uses the exact same headless `MESHTASTIC_EXCLUDE_SCREEN=1` + `BUTTON_PIN` architecture as `tracker-t1000-e`, and `build.sh` already handles headless verification automatically once `v2.8` graduates from Alpha.

---

## Flashing Instructions

> **Back up first:** Screenshot or export your primary channel QR/URL in the Meshtastic app before flashing. Standard updates preserve settings, but a backup takes 5 seconds.

### nRF52840 & RP2040 Boards (`.uf2` - SuperBase, RAK4631, T-Echo, Wio Tracker L1, T114, T1000-E, Pico)
1. Download `firmware-<board>-2.7.26.kidlock.uf2` from the **Releases** page (verify against `SHA256SUMS.txt`).
2. Connect via a **USB-C data cable** and enter DFU bootloader mode (**double-click Reset** on most boards; on the T1000-E, double-click the button while connected via its magnetic cable) until the USB drive mounts (e.g., `muzi-Base`, `FTHR840BOOT`, `TECHOBOOT`, `RPI-RP2`).
3. Copy the `.uf2` file onto the drive:
   * **macOS (recommended - avoids Finder `Error -36`):**
     ```bash
     ls /Volumes
     cp -X ~/Downloads/firmware-muzi-base-2.7.26.kidlock.uf2 /Volumes/muzi-Base/
     ```
     *(macOS shows a normal "Disk Not Ejected Properly" banner when the board finishes flashing and reboots.)*
   * **Windows / Linux:** Copy `firmware-<board>-2.7.26.kidlock.uf2` onto the mounted USB drive.
4. **Confirm on device:** Scroll to `System` and confirm **`Ver: 2.7.26-kidlock`** (and pressing **Select** flashes **`Settings locked`**). *(On headless boards like `tracker-t1000-e`, confirm `2.7.26.kidlock` in the Meshtastic app's device info.)*

### ESP32 / ESP32-S3 Boards (`.factory.bin` / `.bin` - Heltec V3, T-Beam, T-Deck, Wireless Tracker)
1. Download `firmware-<board>-2.7.26.kidlock.bin` (update, preserves config) or `.factory.bin` (fresh full install) from **Releases**.
2. Open [flasher.meshtastic.org](https://flasher.meshtastic.org/) in Chrome/Edge, select your board, click the **custom firmware upload** icon, select the downloaded `.bin` / `.factory.bin`, and flash over USB-C, or use `esptool.py` / Meshtastic's `device-update.sh`.

### Instant Rollback to Stock Meshtastic
Flash the official stock firmware for your board from [flasher.meshtastic.org](https://flasher.meshtastic.org/) (using `cp -X` on macOS for `.uf2` boards).

---

## Building Locally (macOS, Linux, or Windows + WSL2)

### macOS & Linux (`./build.sh` - Bash 3.2+ Compatible)
```bash
# List curated 11-board matrix
./build.sh --list-boards

# Build & run native simulation tests for SuperBase (default)
./build.sh

# Build any single board (skip native tests)
./build.sh --board heltec-v3 --skip-sim

# Build multiple boards in one run (or '--board all' for all 11)
./build.sh --board muzi-base,t-echo,tracker-t1000-e,pico --skip-sim

# Read-only audit of patch + existing artifacts in out/
./build.sh --board muzi-base --check-only
```

### Windows (PowerShell + WSL2 Ubuntu-24.04)
```powershell
# Build & verify SuperBase (default) or any board(s)
.\build.ps1 -Board muzi-base
.\build.ps1 -Board heltec-v3,t-echo -SkipSim
.\build.ps1 -Board all -SkipSim

# Read-only integrity audit
.\build.ps1 -Board muzi-base -CheckOnly
```
*(Legacy `.\build-superbase-kidlock.ps1` remains as a thin alias calling `.\build.ps1 -Board muzi-base`.)*

---

## Verification & Automated CI

* **Native Simulation & Multi-Board CI (`.github/workflows/ci.yml`):** Every push/PR runs `44 / 44` custom `test_kidlock` scenarios (under both `-D MESHTASTIC_KIDLOCK` and legacy `-D MUZI_KIDLOCK`, plus clean skip verification under `-D MESHTASTIC_KIDLOCK=0`), `test_default`, `readprops.py` edge-case checks, fail-closed `#error` proofs on `t-echo-inkhud` and `t-deck-tft`, stock unflagged `muzi-base` dual-compile, and representative nRF52840 + ESP32-S3 (`muzi-base`, `heltec-v3`) builds (`docs/**` / `README.md` edits skip CI automatically). Running `workflow_dispatch` with `full_matrix: true` runs all 13 runnable upstream Meshtastic native suites (`156 / 156`, total **`200 / 200`**) plus all 11 curated boards.
* **Multi-Board Binary Hygiene:** Every board is built with `-ffile-prefix-map=$HOME=/build` and checked on both ELF and flash payloads (reassembled UF2 payloads + OTA ZIP members, or ESP32 `.bin`/`.factory.bin`) for valid UF2 family IDs, version/lock markers, removed menu strings, and **zero** builder home-path leaks.
* **Automated Releases (`.github/workflows/release.yml`):** Pushing a `v*-kidlock` tag (or dispatching manually) runs the native gate, builds all 11 boards in parallel, generates unified `SHA256SUMS.txt`, and publishes a GitHub Release.
* **Upstream Compatibility & PR Tracking (`.github/workflows/upstream-check.yml` + [`docs/UPSTREAM_PR.md`](docs/UPSTREAM_PR.md)):** Checks weekly whether the patch applies cleanly to the latest stable `meshtastic/firmware` release and documents the upstream PR plan for `config.security.is_managed` BaseUI parity.

---

## Security & Physical Caveats

* **Add Layer 2 (Bluetooth / Admin Lock):** See **[`docs/TWO_LAYER_LOCK.md`](docs/TWO_LAYER_LOCK.md)** to set a non-default Fixed Bluetooth PIN or `security.is_managed` + PKI `admin_key`.
* **Physical Hardware Limits:** Software cannot lock physical power/GPS slide switches (e.g., SuperBase's 3-position side switch) or ROM/UF2 bootloader entry via physical Reset buttons.

---

## License & Upstream Attribution

This repository contains a derivative patch set and build/CI automation for [Meshtastic Firmware](https://github.com/meshtastic/firmware) pinned to upstream tag [`v2.7.26.54e0d8d`](https://github.com/meshtastic/firmware/tree/v2.7.26.54e0d8d).

In accordance with upstream Meshtastic licensing, this project and all release binaries are distributed under the **GNU General Public License v3.0 (GPL-3.0)** - see [`LICENSE`](LICENSE). Complete corresponding source modifications are provided in [`patches/meshtastic-kidlock-v2.7.26.patch`](patches/meshtastic-kidlock-v2.7.26.patch), along with the build scripts [`build.sh`](build.sh) and [`build.ps1`](build.ps1).

*Disclaimer: This is an unofficial, best-effort community modification maintained on a personal basis and is not affiliated with, endorsed by, or supported by Meshtastic LLC, Muzi Works, Seeed Studio, Heltec, RAKwireless, or LilyGO. Meshtastic is a registered trademark of Meshtastic LLC.*
