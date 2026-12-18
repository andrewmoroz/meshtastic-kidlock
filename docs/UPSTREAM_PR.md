# Upstream Meshtastic PR Strategy & Compatibility Tracking

This repository currently ships `MESHTASTIC_KIDLOCK` as a clean, versioned patch set ([`patches/meshtastic-kidlock-v2.7.26.patch`](../patches/meshtastic-kidlock-v2.7.26.patch)) against upstream **`meshtastic/firmware` `v2.7.26.54e0d8d`**.

Long term, the lowest-maintenance outcome for everyone (families, youth programs, search-and-rescue, and managed fleet operators) is getting the core on-device lock primitives merged upstream into [`meshtastic/firmware`](https://github.com/meshtastic/firmware).

---

## Key Primary-Source Insight: Why Upstream Needs This

In upstream Meshtastic `v2.7.26.54e0d8d`:
* `src/modules/AdminModule.cpp` (line 87) enforces `config.security.is_managed` against local Bluetooth/USB admin messages (`mp.from == 0`), logging `Ignore local admin payload because is_managed`.
* **Gap:** None of the on-device BaseUI menus (`src/graphics/Screen.cpp`, `src/graphics/draw/MenuHandler.cpp`), button/joystick bindings (`src/input/InputBroker.cpp`, `src/input/ExpressLRSFiveWay.cpp`), or hardware system shortcuts (`src/modules/SystemCommandsModule.cpp`) check `config.security.is_managed`.
* As a result, a node marked **Managed** (`is_managed = true`) blocks config changes from a locally connected phone or USB cable, **yet still lets anyone holding the radio change LoRa region/preset, toggle Bluetooth, mute channels, delete messages, or trigger shutdown/factory reset using the physical buttons.**

As of Meshtastic `v2.7.26`, no open upstream PR in `meshtastic/firmware` addresses BaseUI enforcement for `is_managed` or on-device read-only/kiosk mode.

---

## Recommended Two-PR Upstream Split

Submitting one monolithic "kid-lock" PR with custom version suffixes is unlikely to be merged upstream. Splitting the work into two focused, idiomatic PRs dramatically increases acceptance odds:

### Upstream PR #1 - Enforce `is_managed` on BaseUI Settings Menus & Destructive Hardware Inputs
* **Scope:** Security-parity fix requiring **zero protobuf changes** (`meshtastic/protobufs` untouched).
* **Behavior when `config.security.is_managed` is `true`** (or when compiled with an opt-in build flag):
  1. `Screen::handleInputEvent()` intercepts `INPUT_BROKER_SELECT` on settings/config-mutating frames (`System`, `LoRa`, `Position/GPS`, `Clock`, `Node Lists`, `Position Lists`, `WiFi`, `Favorites`) and displays `"Settings locked"` (2 seconds) while keeping all read-only browsing and scrolling intact.
  2. `Screen::runOnce()` suppresses the unset-region onboarding picker when managed/locked.
  3. `MenuHandler::handleMenuSwitch()` restricts menu dispatch to the safe allowlist, `MenuHandler::messageResponseMenu()` omits persistent `Mute Channel` and destructive `Delete` actions (keeping `Back`, `Reply`, `View Chats`), and `MenuHandler::homeBaseMenu()` keeps `Temporarily Mute` (RAM-only), `Sleep Screen` / RAM-only E-Ink backlight, and `Send Position`.
  4. `SystemCommandsModule::handleInputEvent()` and `ExpressLRSFiveWay` ignore destructive/config-mutating hardware-input shortcuts (`INPUT_BROKER_SHUTDOWN`, `INPUT_BROKER_FACTORY_RST`, `INPUT_BROKER_GPS_TOGGLE`, `INPUT_BROKER_MSG_BLUETOOTH_TOGGLE`, `INPUT_BROKER_MSG_REBOOT`, `INPUT_BROKER_MSG_BRIGHTNESS_UP/DOWN`).
* **Why maintainers will welcome PR #1:** Closes an actual security-model gap in `config.security.is_managed` with small, testable diffs, zero flash bloat on headless nodes, and full Unity test coverage (`test/test_kidlock/` renamed to e.g. `test/test_managed_ui/`).

### Upstream PR #2 - Optional Primary-Channel Send Lock (Follow-Up)
* **Scope:** Restrict on-device `CannedMessageModule` + `MenuHandler::replyMenu()` sends strictly to Channel 0 broadcast (`NODENUM_BROADCAST`, `channel = 0`, `pki = false`), omitting `[Select Destination]` and blocking `Tab` switching.
* **Configuration options to propose in an upstream Discussion/RFC first:**
  * Lightweight option (zero protobuf change): compile-time flag `-D MESHTASTIC_LOCK_PRIMARY_CHANNEL` (similar to `MESHTASTIC_LOCKDOWN` or `DISABLE_WELCOME_UNSET`).
  * Runtime option (requires coordinated `meshtastic/protobufs` + Android/Apple/Web UI PR): a boolean on `DeviceUIConfig` or `CannedMessageConfig` (e.g., `lock_to_primary_channel` / `read_only_ui`), which also lets parents lock on-device settings **without** requiring full PKI `is_managed` mode.

---

## Patch File-to-Upstream Mapping

| File in `patches/meshtastic-kidlock-v2.7.26.patch` | Upstream Target | Notes |
| --- | --- | --- |
| `src/graphics/Screen.h`, `src/graphics/Screen.cpp` | **PR #1** | Replace `#ifdef MESHTASTIC_KIDLOCK` with runtime `config.security.is_managed` check (or helper `isUiLocked()`). |
| `src/graphics/draw/MenuHandler.cpp` | **PR #1** (mute/delete/E-Ink), **PR #2** (`replyMenu` ch0), & **[`meshtastic/firmware#12705`](https://github.com/meshtastic/firmware/pull/12705)** (`Resend Failed`) | Split cleanly along menu vs. messaging lines (`Resend Failed` + per-message ACK tracking is already submitted upstream in PR `#12705`). |
| `src/MessageStore.h`, `src/MessageStore.cpp`, `src/graphics/draw/NotificationRenderer.cpp`, `src/mesh/MeshService.h`, `src/mesh/MeshService.cpp` | **[`meshtastic/firmware#12705`](https://github.com/meshtastic/firmware/pull/12705)** | Backported Channel-0 subset of PR `#12705` (per-row `seq`/`requestId` ACK tracking, `storeText()` wrap-overlap invalidation, `sendToMesh()` `ErrorCode` propagation, zero-length VLA removal). |
| `src/input/InputBroker.cpp`, `src/input/ExpressLRSFiveWay.cpp` | **PR #1** | Check `config.security.is_managed` dynamically in `SystemCommandsModule` and `ExpressLRSFiveWay` (since `InputBroker::Init()` runs at boot before remote admin could toggle `is_managed`). |
| `src/modules/SystemCommandsModule.cpp` | **PR #1** | Runtime check on `config.security.is_managed` handles boot-time AND live remote toggles cleanly. |
| `src/modules/CannedMessageModule.h`, `src/modules/CannedMessageModule.cpp` | **PR #2** | Primary-channel send clamp + OOB guard on `currentMessageIndex` (the OOB guard is independently worth upstreaming as a bugfix). |
| `src/configuration.h` | **Downstream / PR #1** | Keep fail-closed guards if compiled as a compile-time flag; if runtime `is_managed`, also add InkHUD/MUI parity checks before closing the upstream issue. |
| `bin/readprops.py`, `src/graphics/draw/DebugRenderer.cpp` | **Downstream only** | Custom `.kidlock` version suffix for unofficial builds (not needed once merged into official Meshtastic releases). |
| `test/test_kidlock/test_main.cpp` | **PR #1 & PR #2** | Adapt to upstream Unity test conventions (`test_managed_ui` / `test_canned_lock`); passes all upstream `pio test -e native` CI checks. |

---

## Automated Upstream Compatibility Tracking

This repository includes [`.github/workflows/upstream-check.yml`](../.github/workflows/upstream-check.yml), which:
1. Runs every Monday (and on manual **Run workflow** dispatch).
2. Queries the latest stable release tag of `meshtastic/firmware` via the GitHub API.
3. Clones that tag shallowly and runs `git apply --check patches/meshtastic-kidlock-v2.7.26.patch`.
4. Writes a clear compatibility summary to the Actions run, and if the patch no longer applies cleanly to a newer upstream release, automatically opens (or updates) a deduplicated **`upstream-drift`** GitHub Issue listing the exact conflicting files/hunks.

---

## Rebasing Onto a New Upstream Meshtastic Release

When upstream releases a new version (e.g., `v2.7.27.xxxxxxx`):

```bash
# 1. Test whether the existing patch applies directly
./build.sh --tag v2.7.27.xxxxxxx --check-patch

# 2. If hunks shifted, re-apply with 3-way merge inside your local Meshtastic clone
cd ~/src/meshtastic-kidlock/firmware
git fetch --depth 1 origin tag v2.7.27.xxxxxxx
git checkout -f v2.7.27.xxxxxxx
git apply --3way /path/to/repo/patches/meshtastic-kidlock-v2.7.26.patch

# 3. Resolve any conflict markers, run native tests, and re-export the patch
PLATFORMIO_BUILD_FLAGS="-D MESHTASTIC_KIDLOCK" pio test -e native -f test_kidlock -v
git add -N test/test_kidlock/test_main.cpp
git diff > /path/to/repo/patches/meshtastic-kidlock-v2.7.27.patch
git reset -- test/test_kidlock/test_main.cpp

# 4. Run full multi-board verification with the new patch (then update default patch paths in build.sh / workflows)
./build.sh --tag v2.7.27.xxxxxxx --patch /path/to/repo/patches/meshtastic-kidlock-v2.7.27.patch --board all
```

### Upstream PR Pre-Submission Checklist
- [ ] Open a brief GitHub Discussion/Issue in `meshtastic/firmware` linking `AdminModule.cpp:87` (`is_managed` ignores local BLE/USB admin) vs. unlocked BaseUI menus to align with core maintainers before coding PR #1.
- [ ] Format modified C++ files with upstream Meshtastic's `.clang-format` (`trunk fmt` / `clang-format`).
- [ ] Run upstream `pio test -e native --ignore test_serial` and `meshtastic.test.testSimulator()`.
- [ ] Verify stock compile (flag off / `is_managed = false`) has zero behavioral diff and zero new warnings on `nrf52840`, `esp32`, `esp32s3`, and `rp2040`.
- [ ] Verify InkHUD (`t-echo-inkhud`) and MUI (`t-deck-tft`) parity or document scope explicitly in the PR description.
