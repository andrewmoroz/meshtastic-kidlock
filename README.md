# Muzi Works SuperBase — Kid-Locked Meshtastic (`v2.7.26-kidlock` / `MUZI_KIDLOCK`)

Unofficial custom Meshtastic build based on upstream **`v2.7.26.54e0d8d`** for the **Muzi Works SuperBase** (`muzi-base`, nRF52840, SX1262/LR1121) compiled with `-D MUZI_KIDLOCK`.

This build tags its firmware version as **`2.7.26.kidlock`** (fitting Meshtastic's 17-character protobuf limit and iOS/Android version parser) and displays **`Ver: 2.7.26-kidlock`** on the OLED `System` screen so it is immediately distinguishable from stock firmware.

![Overview of all 8 kid-locked SuperBase 128x128 OLED screens](docs/screens/overview_grid.png)

## What This Build Does

* **All information screens remain visible and browsable** (`Home`, `Messages`, `Clock`, `Position/GPS`, `LoRa`, `Node Lists`, `Position Lists`, `Favorites`, `System`), with normal Left/Right frame cycling and Up/Down scrolling.
* **No settings changes possible from the device:**
  * Pressing **Select** on `LoRa`, `System`, `Position`, `Clock`, `Node Lists`, `Position Lists`, `WiFi`, or `Favorites` flashes `"Settings locked"` (2s) with no menu.
  * **Home** keeps only `Back`, `Temporarily Mute`/`Unmute` (RAM-only), `Sleep Screen`, and `Send Position`/`Send Node Info`.
  * **Messages** keeps only `Back`, `Reply`, and `View Chats` (read-only); `Mute Channel` (flash-persisted) and `Delete` are removed.
  * Top-left **Cancel** button short-press still acts as Back / Sleep Screen; **4-second software shutdown is disabled** (both in `InputBroker` and in `SystemCommandsModule`, which also blocks hardware-input GPS toggle, Bluetooth toggle, reboot, factory reset, and brightness writes).
* **On-device sending locked strictly to Channel 0 (`#Family` or your primary channel):**
  * Both **Preset Canned Messages** and the **on-screen Free Text keyboard** work.
  * `[Select Destination]` is compiled out, `Tab` switching is blocked, destination-selection state self-heals to `ACTIVE`, and all launch/reply/send paths hard-clamp to `(NODENUM_BROADCAST, channel=0, pki=false)`.
* **Bluetooth & USB stay 100% stock:** `AdminModule`, `PhoneAPI`, and BLE are completely untouched so you can change presets, channels, favorites, and canned messages anytime from the Meshtastic phone app.

## Verification Summary

* **Upstream Meshtastic CI native suites (`pio test -e native` under `-D MUZI_KIDLOCK`):** `156 / 156` passed across all 13 runnable upstream suites (`test_serial` skipped on native by upstream).
* **Official Meshtastic simulator integration suite (`meshtastic.test.testSimulator()`):** passed on live `meshtasticd -s`.
* **Custom kid-lock & adversarial suite (`test_kidlock`):** `22 / 22` passed (live 128×128 button injection, rapid mashing during `"Settings locked"`, `UP`/`DOWN` wrap-around, end-to-end Free Text OSK send/cancel, OOB index guard, RAM-only Temp Mute, Channel-0 packet clamping, and protobuf/iOS version-tag validation).
* **Hardware nRF52840 UF2 & ELF audit:** valid UF2 family `0xADA52840`, zero compiler warnings in patched files, both ELF and reassembled UF2 flash payloads verified for `2.7.26.kidlock` / locked markers, and dual-compiled cleanly both with and without `-D MUZI_KIDLOCK`.

## Flashing Your SuperBase (~15 seconds)

Download `firmware-muzi-base-2.7.26.kidlock.uf2` from the **Releases** page (or `out/` after a local build).

1. **Back up first:** Screenshot or save your primary channel QR/URL in the Meshtastic app (UF2 updates normally preserve settings, but having a backup takes 5 seconds).
2. Connect the SuperBase to your computer with a **USB-C data cable** (leave the side slide switch ON).
3. **Double-click** the recessed **Reset** button next to the USB-C port. The blue LED will pulse and a USB drive named **`muzi-Base`** will mount.
4. **Copy the `.uf2` file:**
   * **macOS (recommended — avoids Finder `Error -36`):**
     ```bash
     ls /Volumes
     cp -X ~/Downloads/firmware-muzi-base-2.7.26.kidlock.uf2 /Volumes/muzi-Base/
     ```
     *(macOS will show a normal "Disk Not Ejected Properly" banner when the SuperBase finishes flashing and reboots.)*
   * **Windows:** Drag and drop `firmware-muzi-base-2.7.26.kidlock.uf2` onto the `muzi-Base` drive in Explorer.
5. **Confirm on device:** Scroll to the **System** screen and verify it reads **`Ver: 2.7.26-kidlock`**, and pressing **Select** flashes **`Settings locked`**.

## Instant Rollback to Stock Meshtastic

Double-click **Reset** to reopen the `muzi-Base` USB drive and copy the official stock `muzi BASE` `.uf2` from [flasher.meshtastic.org](https://flasher.meshtastic.org/) (use `cp -X` on macOS).

## Rebuilding or Checking Integrity (Windows + WSL2 Ubuntu-24.04)

```powershell
# Quick read-only check of patch + UF2/ELF/SHA-256
.\build-superbase-kidlock.ps1 -CheckOnly

# Full rebuild + native simulation tests
.\build-superbase-kidlock.ps1

# Rebuild UF2 only (skip native simulation tests)
.\build-superbase-kidlock.ps1 -SkipSim
```

## Physical Hardware Caveat

Software cannot lock the SuperBase’s **3-position hardware side slide switch** (**Top** = ON + GPS ON, **Middle** = ON + GPS OFF, **Bottom** = OFF).

## License & Upstream Attribution

This repository contains a derivative patch and build automation for [Meshtastic Firmware](https://github.com/meshtastic/firmware) pinned to upstream tag [`v2.7.26.54e0d8d`](https://github.com/meshtastic/firmware/tree/v2.7.26.54e0d8d).

In accordance with upstream Meshtastic licensing, this project and its release binaries are distributed under the **GNU General Public License v3.0 (GPL-3.0)** — see [`LICENSE`](LICENSE). Complete corresponding source modifications are provided in [`patches/muzi-kidlock-v2.7.26.patch`](patches/muzi-kidlock-v2.7.26.patch), along with the build script [`build-superbase-kidlock.ps1`](build-superbase-kidlock.ps1).

*Disclaimer: This is an unofficial community modification and is not affiliated with, endorsed by, or supported by Meshtastic LLC or Muzi Works. Meshtastic® is a registered trademark of Meshtastic LLC.*
