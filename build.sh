#!/usr/bin/env bash
# Native cross-platform build & verification script for Meshtastic Kid-Lock
# Supports macOS (Bash 3.2+), Linux, and Windows WSL2 for any BaseUI or headless Meshtastic board.
set -euo pipefail
export GIT_TERMINAL_PROMPT=0

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

ALL_BOARDS="muzi-base rak4631 t-echo seeed_wio_tracker_L1 heltec-mesh-node-t114 tracker-t1000-e heltec-v3 tbeam t-deck heltec-wireless-tracker pico"

MESHTASTIC_TAG="${MESHTASTIC_TAG:-v2.7.26.54e0d8d}"
REPO="${MESHTASTIC_REPO:-$HOME/src/meshtastic-kidlock/firmware}"
PATCH_PATH="${MESHTASTIC_PATCH:-$SCRIPT_DIR/patches/meshtastic-kidlock-v2.7.26.patch}"
OUT_DIR="${MESHTASTIC_OUT:-$SCRIPT_DIR/out}"
BOARDS_CSV=""
BOARDS_EXPLICIT=0
SKIP_SIM=0
CHECK_ONLY=0
LIST_BOARDS=0

usage() {
  cat <<'EOF'
Usage: ./build.sh [options]

Options:
  --board <env[,env...]|all>   PlatformIO board env(s) to build (default: muzi-base).
                               Repeatable or comma-separated; use 'all' for the 11-board matrix.
  --tag <git-tag>              Upstream Meshtastic git tag (default: v2.7.26.54e0d8d).
  --repo <dir>                 Meshtastic checkout path (default: $HOME/src/meshtastic-kidlock/firmware).
  --patch <file>               Patch file path (default: ./patches/meshtastic-kidlock-v2.7.26.patch).
  --out <dir>                  Output directory (default: ./out).
  --skip-sim                   Skip native Unity simulation tests (test_kidlock + test_default).
  --check-only                 Verify patch cleanliness and audit existing artifacts in --out.
  --list-boards                Print the curated 11-board matrix and exit.
  -h, --help                   Show this help message.

Examples:
  ./build.sh                                    # Build & test muzi-base (SuperBase)
  ./build.sh --board heltec-v3 --skip-sim       # Build Heltec V3 only
  ./build.sh --board muzi-base,t-echo,pico      # Build multiple boards in one run
  ./build.sh --board all --skip-sim             # Build all 11 curated boards
  ./build.sh --board muzi-base --check-only     # Read-only integrity audit
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --board)
      shift
      [ "$#" -gt 0 ] || { echo "Error: --board requires an argument" >&2; exit 2; }
      BOARDS_EXPLICIT=1
      if [ -z "$(echo "$1" | tr -d '[:space:],')" ]; then
        echo "Error: --board requires a non-empty board name" >&2
        exit 2
      fi
      if [ -z "$BOARDS_CSV" ]; then
        BOARDS_CSV="$1"
      else
        BOARDS_CSV="${BOARDS_CSV},$1"
      fi
      ;;
    --tag)
      shift
      [ "$#" -gt 0 ] || { echo "Error: --tag requires an argument" >&2; exit 2; }
      MESHTASTIC_TAG="$1"
      ;;
    --repo)
      shift
      [ "$#" -gt 0 ] || { echo "Error: --repo requires an argument" >&2; exit 2; }
      REPO="$1"
      ;;
    --patch)
      shift
      [ "$#" -gt 0 ] || { echo "Error: --patch requires an argument" >&2; exit 2; }
      PATCH_PATH="$1"
      ;;
    --out)
      shift
      [ "$#" -gt 0 ] || { echo "Error: --out requires an argument" >&2; exit 2; }
      OUT_DIR="$1"
      ;;
    --skip-sim)
      SKIP_SIM=1
      ;;
    --check-only)
      CHECK_ONLY=1
      ;;
    --list-boards)
      LIST_BOARDS=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if [ "$LIST_BOARDS" = "1" ]; then
  echo "Curated 11-board matrix (--board all):"
  for b in $ALL_BOARDS; do
    echo "  - $b"
  done
  echo ""
  echo "Any other BaseUI or headless Meshtastic board env from variants/**/platformio.ini is also supported via --board <env>."
  exit 0
fi

if [ "$BOARDS_EXPLICIT" = "0" ]; then
  BOARDS_CSV="muzi-base"
fi

# Expand comma-separated list, deduplicate, and expand 'all' (Bash 3.2 compatible, glob-safe)
BOARD_LIST=""
OLD_IFS="$IFS"
set -f
IFS=","
for raw in $BOARDS_CSV; do
  trimmed="$(echo "$raw" | tr -d '[:space:]')"
  [ -n "$trimmed" ] || continue
  if [ "$trimmed" = "all" ]; then
    for ab in $ALL_BOARDS; do
      case " $BOARD_LIST " in
        *" $ab "*) ;;
        *) BOARD_LIST="$BOARD_LIST $ab" ;;
      esac
    done
  else
    case " $BOARD_LIST " in
      *" $trimmed "*) ;;
      *) BOARD_LIST="$BOARD_LIST $trimmed" ;;
    esac
  fi
done
IFS="$OLD_IFS"
set +f

if [ -z "$(echo "$BOARD_LIST" | tr -d '[:space:]')" ]; then
  echo "Error: No boards specified." >&2
  exit 2
fi

# Ensure common user-local PlatformIO/uv paths are searched first
for p in "$HOME/.venvs/pio/bin" "$HOME/.platformio/penv/bin" "$HOME/.local/bin"; do
  if [ -d "$p" ]; then
    PATH="$p:$PATH"
  fi
done
export PATH

sha256_gen() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$@"
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$@"
  else
    echo "Error: Neither sha256sum nor shasum found." >&2
    exit 1
  fi
}

sha256_check() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum -c "$1"
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 -c "$1"
  else
    echo "Error: Neither sha256sum nor shasum found." >&2
    exit 1
  fi
}

ensure_pio() {
  if command -v pio >/dev/null 2>&1; then
    return 0
  fi
  echo "=== Bootstrapping PlatformIO venv in $HOME/.venvs/pio ==="
  if command -v uv >/dev/null 2>&1; then
    uv venv --python 3.12 "$HOME/.venvs/pio" 2>/dev/null || uv venv "$HOME/.venvs/pio"
    uv pip install --python "$HOME/.venvs/pio/bin/python" --upgrade platformio
  else
    python3 -m venv "$HOME/.venvs/pio"
    "$HOME/.venvs/pio/bin/pip" install --upgrade pip platformio
  fi
  PATH="$HOME/.venvs/pio/bin:$PATH"
  export PATH
}

resolve_board_info() {
  # Usage: resolve_board_info <board> [repo_root]
  # Prints: ARCH|BUILD_SCRIPT|IS_HEADLESS|UF2_FAMILY
  local board="$1"
  local lookup_repo="${2:-$REPO}"
  python3 - "$lookup_repo" "$board" <<'PYEOF'
import glob, os, re, sys

repo, board = sys.argv[1], sys.argv[2]
env_map = {}

for ini in sorted(glob.glob(os.path.join(repo, "variants", "**", "platformio.ini"), recursive=True)):
    txt = open(ini, encoding="utf-8", errors="replace").read()
    rel = os.path.relpath(ini, repo).replace("\\", "/")
    parts = rel.split("/")
    arch = parts[1] if len(parts) >= 3 and parts[0] == "variants" else ""
    vdir = os.path.dirname(ini)
    vh = os.path.join(vdir, "variant.h")
    vh_txt = open(vh, encoding="utf-8", errors="replace").read() if os.path.exists(vh) else ""
    matches = list(re.finditer(r"^\[env:([^\]]+)\]", txt, re.M))
    for i, m in enumerate(matches):
        name = m.group(1).strip()
        start = m.end()
        end = matches[i + 1].start() if i + 1 < len(matches) else len(txt)
        sec = txt[start:end]
        env_map[name] = (arch, sec, vh_txt, rel)

if board not in env_map:
    close = [k for k in sorted(env_map) if board.lower() in k.lower()][:10]
    hint = f" Closest matches: {', '.join(close)}" if close else ""
    sys.stderr.write(f"Error: Unknown Meshtastic board env '{board}'.{hint}\n")
    sys.exit(1)

arch, sec, vh_txt, rel = env_map[board]
seen = set()
combined_sec = sec
queue = [e.strip() for m in re.findall(r"^\s*extends\s*=\s*(.+)$", sec, re.M) for e in m.split(",")]
while queue:
    parent = queue.pop(0)
    if parent in seen:
        continue
    seen.add(parent)
    if parent == "inkhud" or "inkhud" in parent.lower():
        sys.stderr.write(f"Error: '{board}' uses InkHUD ({parent}), which is unsupported by MESHTASTIC_KIDLOCK (fail-closed).\n")
        sys.exit(1)
    if parent.startswith("env:"):
        p_name = parent[4:].strip()
        if p_name in env_map:
            p_arch, p_sec, p_vh, _ = env_map[p_name]
            combined_sec += "\n" + p_sec
            if not vh_txt:
                vh_txt = p_vh
            for m in re.findall(r"^\s*extends\s*=\s*(.+)$", p_sec, re.M):
                for e in m.split(","):
                    queue.append(e.strip())

if re.search(r"-D\s*HAS_TFT\s*=\s*1\b", combined_sec) or re.search(r"#define\s+HAS_TFT\s+1\b", vh_txt):
    sys.stderr.write(f"Error: '{board}' uses MUI/HAS_TFT=1, which is unsupported by MESHTASTIC_KIDLOCK (fail-closed).\n")
    sys.exit(1)
if "MESHTASTIC_INCLUDE_NICHE_GRAPHICS" in combined_sec or "${inkhud." in combined_sec:
    sys.stderr.write(f"Error: '{board}' uses InkHUD/nicheGraphics, which is unsupported by MESHTASTIC_KIDLOCK (fail-closed).\n")
    sys.exit(1)

is_headless = (
    bool(re.search(r"-D\s*MESHTASTIC_EXCLUDE_SCREEN\s*=\s*1\b", combined_sec))
    or bool(re.search(r"#define\s+HAS_SCREEN\s+0\b", vh_txt))
)

if arch.startswith("nrf52"):
    script, family = "bin/build-nrf52.sh", "0xADA52840"
elif arch.startswith("esp32"):
    script, family = "bin/build-esp32.sh", ""
elif arch == "rp2040":
    script, family = "bin/build-rp2xx0.sh", "0xE48BFF56"
elif arch == "rp2350":
    script, family = "bin/build-rp2xx0.sh", "0xE48BFF59"
elif arch.startswith("stm32"):
    script, family = "bin/build-stm32wl.sh", ""
else:
    sys.stderr.write(f"Error: Unsupported MCU architecture '{arch}' for board '{board}' ({rel}).\n")
    sys.exit(1)

print(f"{arch}|{script}|{1 if is_headless else 0}|{family}")
PYEOF
}

verify_board_outputs() {
  local board="$1"
  local arch="$2"
  local is_headless="$3"
  local uf2_family="$4"

  python3 - "$OUT_DIR" "$MESHTASTIC_TAG" "$board" "$arch" "$is_headless" "$uf2_family" <<'PYEOF'
import os, re, struct, sys, zipfile

out_dir, tag, board, arch, is_headless_str, uf2_family_str = sys.argv[1:7]
is_headless = (is_headless_str == "1")

m = re.match(r"^v?(\d+\.\d+\.\d+)", tag)
assert m, f"Could not parse MAJOR.MINOR.PATCH from tag: {tag}"
expected_ver = f"{m.group(1)}.kidlock"
prefix = f"firmware-{board}-{expected_ver}"

elf_path = os.path.join(out_dir, f"{prefix}.elf")
assert os.path.isfile(elf_path), f"Missing expected ELF: {elf_path}"
elf_blob = open(elf_path, "rb").read()

ver_marker = expected_ver.encode("ascii") + b"\x00"
home_bytes = os.path.expanduser("~").encode("utf-8")

def check_markers(label, blob):
    assert ver_marker in blob, f"Missing {ver_marker!r} in {label}"
    assert b"User toggled Bluetooth\x00" not in blob, f"Unexpected User toggled Bluetooth in {label}"
    if not is_headless:
        assert b"Ver: %.*s-kidlock\x00" in blob, f"Missing OLED kidlock version format in {label}"
        assert b"Settings locked\x00" in blob, f"Missing Settings locked in {label}"
        assert b"Send to #%s\x00" in blob, f"Missing Send to #%s in {label}"
        assert b"Resend Failed\x00" in blob, f"Missing Resend Failed in {label}"
        assert b"Send failed\x00" in blob, f"Missing Send failed in {label}"
        assert b"[Select Destination]\x00" not in blob, f"Unexpected [Select Destination] in {label}"
        assert b"Mute Channel\x00" not in blob, f"Unexpected Mute Channel in {label}"
        assert b"Bluetooth Toggle\x00" not in blob, f"Unexpected Bluetooth Toggle in {label}"
        assert b"Reboot/Shutdown\x00" not in blob, f"Unexpected Reboot/Shutdown in {label}"
        assert b"Reset NodeDB\x00" not in blob, f"Unexpected Reset NodeDB in {label}"
        assert b"Show/Hide Frames\x00" not in blob, f"Unexpected Show/Hide Frames in {label}"

check_markers(f"{board} ELF", elf_blob)

summary_parts = []
if uf2_family_str:
    expected_family = int(uf2_family_str, 16)
    uf2_path = os.path.join(out_dir, f"{prefix}.uf2")
    assert os.path.isfile(uf2_path), f"Missing expected UF2: {uf2_path}"
    data = open(uf2_path, "rb").read()
    assert len(data) > 0 and len(data) % 512 == 0, f"Invalid UF2 size: {len(data)}"
    num_blocks = len(data) // 512
    uf2_payload = bytearray()
    for off in range(0, len(data), 512):
        m0, m1, _fl, _addr, psz, bno, nblk, fid = struct.unpack_from("<IIIIIIII", data, off)
        mend, = struct.unpack_from("<I", data, off + 508)
        assert m0 == 0x0A324655 and m1 == 0x9E5D5157 and mend == 0x0AB16F30, f"Bad UF2 magic at block {off//512}"
        assert fid == expected_family, f"Unexpected UF2 family 0x{fid:08X} (expected 0x{expected_family:08X})"
        assert bno == off // 512 and nblk == num_blocks and psz <= 476
        uf2_payload.extend(data[off + 32 : off + 32 + psz])
    uf2_blob = bytes(uf2_payload)
    check_markers(f"{board} UF2", uf2_blob)
    assert home_bytes not in uf2_blob, f"Local HOME path {home_bytes!r} leaked into {uf2_path}"
    summary_parts.append(f"UF2({len(data)}B, {num_blocks} blks, family=0x{expected_family:08X})")

    ota_path = os.path.join(out_dir, f"{prefix}-ota.zip")
    if arch.startswith("nrf52"):
        assert os.path.isfile(ota_path), f"Missing expected nRF52 OTA zip: {ota_path}"
        with zipfile.ZipFile(ota_path, "r") as zf:
            for name in zf.namelist():
                assert home_bytes not in zf.read(name), f"Local HOME path {home_bytes!r} leaked into OTA zip member {name}"
        summary_parts.append(f"OTA({os.path.getsize(ota_path)}B)")
elif arch.startswith("esp32"):
    for suffix in (".bin", ".factory.bin"):
        bin_path = os.path.join(out_dir, f"{prefix}{suffix}")
        assert os.path.isfile(bin_path), f"Missing expected ESP32 binary: {bin_path}"
        bdata = open(bin_path, "rb").read()
        check_markers(f"{board} {suffix}", bdata)
        assert home_bytes not in bdata, f"Local HOME path {home_bytes!r} leaked into {bin_path}"
        summary_parts.append(f"{suffix}({len(bdata)}B)")
else:
    bin_path = os.path.join(out_dir, f"{prefix}.bin")
    assert os.path.isfile(bin_path), f"Missing expected binary: {bin_path}"
    bdata = open(bin_path, "rb").read()
    check_markers(f"{board} .bin", bdata)
    assert home_bytes not in bdata, f"Local HOME path {home_bytes!r} leaked into {bin_path}"
    summary_parts.append(f".bin({len(bdata)}B)")

mode_label = "headless" if is_headless else "BaseUI"
print(f"Verified {board} [{arch}, {mode_label}]: {', '.join(summary_parts)} — markers & zero HOME-path leak OK")
PYEOF
}

write_checksums() {
  (
    cd "$OUT_DIR"
    files=""
    for pattern in "firmware-*.uf2" "firmware-*-ota.zip" "firmware-*.bin" "firmware-*.hex" "littlefs-*.bin"; do
      for f in $pattern; do
        [ -f "$f" ] || continue
        files="$files
$f"
      done
    done
    sorted_files="$(printf '%s\n' "$files" | sed '/^$/d' | sort -u)"
    if [ -z "$sorted_files" ]; then
      echo "Error: No flashable firmware artifacts found in $OUT_DIR" >&2
      exit 1
    fi
    # shellcheck disable=SC2086
    sha256_gen $sorted_files > SHA256SUMS.txt
    sha256_check SHA256SUMS.txt
  )
}

[ -f "$PATCH_PATH" ] || { echo "Error: Patch file not found: $PATCH_PATH" >&2; exit 1; }

if [ "$CHECK_ONLY" = "1" ]; then
  echo "=== CheckOnly Mode ==="
  command -v pio >/dev/null 2>&1 || { echo "Error: pio not found in PATH" >&2; exit 1; }
  [ -d "$REPO/.git" ] || { echo "Error: Meshtastic checkout not found at $REPO" >&2; exit 1; }

  TMPCHK="$(mktemp -d "${TMPDIR:-/tmp}/kidlock-checkonly-XXXXXX")"
  cleanup_wt() {
    git -C "$REPO" worktree remove --force "$TMPCHK" >/dev/null 2>&1 || true
    rm -rf "$TMPCHK" >/dev/null 2>&1 || true
  }
  trap cleanup_wt EXIT

  git -C "$REPO" worktree add --detach "$TMPCHK" "$MESHTASTIC_TAG" >/dev/null 2>&1
  git -C "$TMPCHK" apply --check "$PATCH_PATH"
  echo "Patch cleanly applies to $MESHTASTIC_TAG"

  set -f
  for board in $BOARD_LIST; do
    info="$(resolve_board_info "$board" "$TMPCHK")"
    arch="$(echo "$info" | cut -d'|' -f1)"
    is_headless="$(echo "$info" | cut -d'|' -f3)"
    uf2_family="$(echo "$info" | cut -d'|' -f4)"
    verify_board_outputs "$board" "$arch" "$is_headless" "$uf2_family"
  done
  set +f

  if [ -f "$OUT_DIR/SHA256SUMS.txt" ]; then
    (cd "$OUT_DIR" && sha256_check SHA256SUMS.txt)
  fi
  echo "CHECK_ONLY_PASSED"
  exit 0
fi

# 1. Ensure PlatformIO is available
ensure_pio

# 2. Ensure clean upstream repo at MESHTASTIC_TAG and apply patch
mkdir -p "$(dirname "$REPO")"
if [ ! -d "$REPO/.git" ]; then
  git clone --depth 1 --branch "$MESHTASTIC_TAG" --recurse-submodules --shallow-submodules \
    https://github.com/meshtastic/firmware.git "$REPO"
fi
cd "$REPO"
git reset --hard HEAD
git clean -fd
if ! git rev-parse --verify -q "refs/tags/$MESHTASTIC_TAG" >/dev/null 2>&1; then
  git fetch --depth 1 origin "refs/tags/$MESHTASTIC_TAG:refs/tags/$MESHTASTIC_TAG"
fi
git checkout -f "$MESHTASTIC_TAG"
git submodule update --init --recursive --depth 1
git apply --check "$PATCH_PATH"
git apply "$PATCH_PATH"

# 3. Optional native simulation suite
if [ "$SKIP_SIM" != "1" ]; then
  echo "=== Running native Unity simulation tests ==="
  PLATFORMIO_BUILD_FLAGS="-D MESHTASTIC_KIDLOCK" pio test -e native -f test_kidlock -v
  PLATFORMIO_BUILD_FLAGS="-D MESHTASTIC_KIDLOCK" pio test -e native -f test_default
fi

# 4. Build each requested board target
SHORT_VER="$(printf '%s\n' "$MESHTASTIC_TAG" | sed -E 's/^v?([0-9]+\.[0-9]+\.[0-9]+).*/\1/')"
[ -n "$SHORT_VER" ] || { echo "Error: Could not parse MAJOR.MINOR.PATCH from tag: $MESHTASTIC_TAG" >&2; exit 2; }
mkdir -p "$OUT_DIR"
set -f
for board in $BOARD_LIST; do
  set +f
  info="$(resolve_board_info "$board" "$REPO")"
  arch="$(echo "$info" | cut -d'|' -f1)"
  build_script="$(echo "$info" | cut -d'|' -f2)"
  is_headless="$(echo "$info" | cut -d'|' -f3)"
  uf2_family="$(echo "$info" | cut -d'|' -f4)"

  echo "=== Building $board [$arch] via $build_script ==="
  if [ "$arch" = "rp2040" ] || [ "$arch" = "rp2350" ]; then
    # Upstream v2.7.26 rp2040.ini omits 'iLabs Hearth' from lib_ignore (fixed on upstream master for newer framework-arduinopico)
    python3 - <<'PYEOF'
import os
for ini in ("variants/rp2040/rp2040.ini", "variants/rp2350/rp2350.ini"):
    if os.path.isfile(ini):
        txt = open(ini, encoding="utf-8").read()
        if "iLabs Hearth" not in txt and "lib_ignore =" in txt:
            txt = txt.replace("lib_ignore =\n", "lib_ignore =\n  iLabs Hearth\n", 1)
            open(ini, "w", encoding="utf-8", newline="\n").write(txt)
PYEOF
  fi
  PLATFORMIO_BUILD_FLAGS="-D MESHTASTIC_KIDLOCK -ffile-prefix-map=$HOME=/build" \
    "./$build_script" "$board"

  rm -f "$OUT_DIR/firmware-${board}-${SHORT_VER}."* "$OUT_DIR/littlefs-${board}-${SHORT_VER}."*
  for f in release/firmware-"${board}-${SHORT_VER}."* release/littlefs-"${board}-${SHORT_VER}."*; do
    [ -f "$f" ] || continue
    cp -v "$f" "$OUT_DIR/"
  done

  verify_board_outputs "$board" "$arch" "$is_headless" "$uf2_family"
  set -f
done
set +f

write_checksums
echo "BUILD_AND_VERIFY_COMPLETE"
