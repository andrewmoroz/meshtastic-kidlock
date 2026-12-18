# Two-Layer Lock Setup Guide (On-Device Firmware + Bluetooth / Remote Admin)

`MESHTASTIC_KIDLOCK` is **Layer 1** of a two-layer defense:

* **Layer 1 (On-Device Firmware Lock):** Prevents anyone holding the radio from changing settings via the keypad, trackball, scroll wheel, or buttons (`Settings locked`), disables software shutdown/factory-reset/Bluetooth/GPS button shortcuts, and locks on-device Preset + Free Text sending strictly to **Channel 0**.
* **Layer 2 (Bluetooth / Admin Security):** Prevents anyone with a nearby phone, tablet, or laptop from pairing to the radio and changing settings through the Meshtastic app or CLI.

> **Why both layers matter:** Layer 1 intentionally leaves Meshtastic's `AdminModule`, `PhoneAPI`, and Bluetooth stack 100% stock so you can manage channels, favorites, and canned messages from your phone without reflashing. If Bluetooth is left on `RANDOM_PIN` (default, which displays the pairing PIN right on the device's screen) or `NO_PIN`, someone holding the radio can simply pair another phone and change settings there.

---

## Security Coverage at a Glance

| Threat / Action | Layer 1 Only (`MESHTASTIC_KIDLOCK`) | Layer 1 + Option 2A (Fixed BLE PIN) | Layer 1 + Option 2B (Managed Mode + Admin Key) |
| --- | --- | --- | --- |
| Change LoRa preset / region / channel on device | **Blocked** (`Settings locked`) | **Blocked** | **Blocked** |
| Mute channel / delete messages on device | **Blocked** (compiled out) | **Blocked** | **Blocked** |
| Send to secondary channels or DMs on device | **Blocked** (clamped to Ch 0) | **Blocked** | **Blocked** |
| Hold button 4-5 seconds to power off / factory reset | **Blocked** | **Blocked** | **Blocked** |
| Pair an unauthorized phone over Bluetooth | Allowed if screen PIN is read | **Blocked** (secret 6-digit PIN) | **Blocked** (local admin rejected; BLE optional) |
| Edit settings over USB-C (`meshtastic` CLI / Web) | Allowed | Allowed | **Blocked** (`is_managed` ignores local USB/BLE admin, `mp.from == 0`) |
| Parent edits canned messages / channels | Easy via BLE or USB | Easy via BLE (with PIN) or USB | Over LoRa via parent's PKI Admin Key |
| Physical hardware switches / USB bootloader reset | Not software-lockable | Not software-lockable | Not software-lockable |

---

## Option 2A: Fixed Bluetooth PIN (Recommended for Most Families)

Best when you want **fast, zero-friction parent administration** from your phone while stopping kids or bystanders from pairing another phone/tablet.

### Via Meshtastic App (iOS / Android)
1. Pair your **parent phone** to the node first.
2. Go to **Settings -> Bluetooth**:
   * **Enabled:** `ON`
   * **Pairing Mode:** **`Fixed PIN`** *(replaces `Random PIN`, which shows the code on the screen)*
   * **Fixed PIN:** Set a **non-default 6-digit PIN** between `100000` and `999999` (do **not** leave Meshtastic's default `123456`, and avoid leading zeros because `fixed_pin` is stored as an unsigned integer).
3. Tap **Save** (the node will reboot).
4. **Verify:** From a second phone/tablet, attempt to pair via Bluetooth and confirm the node does **not** display the PIN on screen and rejects guesses.

### Via Meshtastic CLI (USB-C)
```bash
meshtastic --set bluetooth.enabled true \
           --set bluetooth.mode FIXED_PIN \
           --set bluetooth.fixed_pin 482917
```
*(Replace `482917` with your own 6-digit PIN.)*

---

## Option 2B: Managed Mode + Remote Admin Key (Hardened / Fleet / USB-Proof)

Best for **older tech-savvy kids, loaner radios, or fleet deployments** where someone might plug the radio into a laptop via USB-C or know how to use the Meshtastic web client.

In Meshtastic firmware (`src/modules/AdminModule.cpp`), enabling `security.is_managed = true` makes the node **ignore all local admin writes** (both Bluetooth and USB Serial, `mp.from == 0`). Only PKI-encrypted remote admin packets signed by an authorized 32-byte X25519 `security.admin_key` are accepted.

> [!CAUTION]
> **Follow the exact step order below.** Do **not** set `security.is_managed = true` until you have **tested remote administration over LoRa** from your parent/admin node and backed up your parent node's private key. If you lose your admin key, recovery requires a full flash/NVS factory erase.

### Step 1 - Read & Back Up Your Parent/Admin Node's Keys
Connect your **parent (admin) node** via USB-C (or inspect **Settings -> Security** in the app):
```bash
# Public key (you will paste this into the child node's admin_key)
meshtastic --get security.public_key

# Back up the parent node's private key in a password manager!
meshtastic --get security.private_key
```

### Step 2 - Provision `admin_key` on the Child Node (Do NOT Enable `is_managed` Yet)
Connect the **child node** via USB-C (or BLE):
```bash
meshtastic --set security.admin_key "base64:<PASTE_PARENT_PUBLIC_KEY>"
```
*(You can configure up to 3 `admin_key` entries - e.g., Mom's node + Dad's node - for redundancy so losing one parent radio never locks you out. In `AdminModule.cpp`, Meshtastic automatically refuses `is_managed = true` unless at least one 32-byte `admin_key` is stored.)*

### Step 3 - Verify Remote Admin Works Over LoRa FIRST
Disconnect the child node from USB, connect your **parent node** (app or CLI), and run a read-only remote query against the child node's hex ID (e.g., `!a1b2c3d4`):
```bash
meshtastic --dest '!a1b2c3d4' --get lora
```
**Stop here until this command returns the child node's LoRa configuration.** Confirm both nodes are on the same primary channel/LoRa preset and have exchanged NodeInfo/public keys over the mesh.

### Step 4 - Enable Managed Mode (and Optionally Disable Bluetooth)
Once remote admin is verified working, enable `is_managed` on the child node (either remotely from the parent node or one final time over USB):
```bash
# Run from parent node remotely (recommended - proves remote write works too):
meshtastic --dest '!a1b2c3d4' --set security.is_managed true

# Optional: disable Bluetooth completely if the child never connects a phone
meshtastic --dest '!a1b2c3d4' --set bluetooth.enabled false
```

### Step 5 - Confirm Local Lockdown
Try changing a harmless setting locally on the child node over USB or Bluetooth; the firmware logs `Ignore local admin payload because is_managed` and rejects the write. Remote changes from your parent node (`--dest '!a1b2c3d4'`) continue working normally.

---

## Recovery & Rollback If Locked Out

Standard firmware updates (`.uf2` drag-and-drop or OTA) **preserve NVS / LittleFS configuration**, meaning a forgotten Bluetooth PIN or lost `is_managed` admin key survives a normal reflash. To recover:

1. **Back up your Channel 0 QR/URL** before locking the node (so re-provisioning takes 10 seconds).
2. **Erase flash / NVS completely:**
   * **nRF52840 boards (`muzi-base`, `rak4631`, `t-echo`, `seeed_wio_tracker_L1`, `heltec-mesh-node-t114`, `tracker-t1000-e`):**
     Enter DFU bootloader mode (double-click **Reset**, or double-click the button while connected via magnetic cable on the T1000-E) to mount the USB drive, copy the official Meshtastic **nRF52 Factory Erase `.uf2`** from [flasher.meshtastic.org](https://flasher.meshtastic.org/) (use `cp -X` on macOS), wait for the erase to complete, then re-enter bootloader mode and flash either `MESHTASTIC_KIDLOCK` or stock Meshtastic firmware.
   * **ESP32 / ESP32-S3 boards (`heltec-v3`, `tbeam`, `t-deck`, `heltec-wireless-tracker`):**
     Use [flasher.meshtastic.org](https://flasher.meshtastic.org/) with **Full Erase and Install** enabled (or run `esptool.py erase_flash` followed by `device-install.sh`).
   * **RP2040 boards (`pico`):**
     Hold `BOOTSEL` while connecting USB to mount `RPI-RP2`, copy the official Raspberry Pi `flash_nuke.uf2` (or use the erase option at [flasher.meshtastic.org](https://flasher.meshtastic.org/)), wait for it to remount, and flash your target `.uf2`.
3. Re-import your saved Channel 0 QR/URL and canned message presets.

---

## Physical Hardware Caveats

Software firmware locks cannot override physical board wiring:
* **Switchless boards (power-off note):** Because `MESHTASTIC_KIDLOCK` disables button-triggered software shutdown everywhere, sealed or cased boards without a physical power switch (such as **T-Echo**, **SenseCAP T1000-E**, future **Mesh-Tracker X1**, or enclosed **Heltec V3 / RAK4631**) should be powered off from the parent's **Meshtastic app** or CLI (`meshtastic --shutdown` / remote `--dest '!<id>' --shutdown`).
* **Hardware power / GPS switches:** For example, the Muzi Works SuperBase has a physical 3-position side slide switch (**Top** = ON + GPS ON, **Middle** = ON + GPS OFF, **Bottom** = OFF).
* **Hardware bootloader entry:** Double-clicking the recessed Reset button on nRF52840/RP2040 boards (or holding `BOOT` while resetting on ESP32) enters the ROM/UF2 bootloader directly below firmware control.
* **Removable power / antenna:** Unscrewing the SMA antenna while transmitting can damage the LoRa power amplifier (PA); remind kids to keep the antenna attached.
