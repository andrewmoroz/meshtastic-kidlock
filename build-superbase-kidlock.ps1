<#
.SYNOPSIS
    Builds and verifies the MUZI_KIDLOCK Meshtastic firmware (.uf2 & -ota.zip)
    for the Muzi Works SuperBase (muzi-base) inside WSL2 Ubuntu-24.04.

.PARAMETER WslDistro
    WSL2 distribution name (default: Ubuntu-24.04).

.PARAMETER MeshtasticTag
    Upstream Meshtastic firmware git tag (default: v2.7.26.54e0d8d).

.PARAMETER SkipSim
    Skip native Linux Unity simulation tests (test_kidlock + test_default) and
    live meshtasticd PhoneAPI check.

.PARAMETER CheckOnly
    Verify prerequisites, patch cleanliness, and existing output UF2/ELF integrity
    without recompiling.
#>
[CmdletBinding()]
param(
    [string]$WslDistro = "Ubuntu-24.04",
    [string]$MeshtasticTag = "v2.7.26.54e0d8d",
    [switch]$SkipSim,
    [switch]$CheckOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$scriptRoot = (Resolve-Path -LiteralPath $PSScriptRoot).ProviderPath
$patchWin   = Join-Path $scriptRoot "patches\muzi-kidlock-v2.7.26.patch"
$outWin     = Join-Path $scriptRoot "out"

if (-not (Test-Path -LiteralPath $patchWin)) {
    throw "Patch file not found: $patchWin"
}
if (-not (Test-Path -LiteralPath $outWin)) {
    [System.IO.Directory]::CreateDirectory($outWin) | Out-Null
}

function ConvertTo-WslPath([string]$WinPath) {
    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($WinPath)
    if ($resolved -match '^([A-Za-z]):\\(.*)$') {
        $drive = $Matches[1].ToLowerInvariant()
        $rest  = ($Matches[2] -replace '\\', '/')
        return "/mnt/$drive/$rest"
    }
    throw "Unsupported path for WSL conversion: $resolved"
}

$patchWsl = ConvertTo-WslPath $patchWin
$outWsl   = ConvertTo-WslPath $outWin

function Invoke-WslBash([string]$ScriptBody, [string[]]$ScriptArgs) {
    $lf = $ScriptBody -replace "`r`n", "`n"
    $tmpWin = Join-Path ([System.IO.Path]::GetTempPath()) ("superbase-kidlock-" + [System.Guid]::NewGuid().ToString("N") + ".sh")
    try {
        [System.IO.File]::WriteAllText($tmpWin, $lf, (New-Object System.Text.UTF8Encoding($false)))
        $tmpWsl = ConvertTo-WslPath $tmpWin

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "wsl.exe"
        $argList = @("-d", $WslDistro, "--", "bash", $tmpWsl) + $ScriptArgs
        $escaped = $argList | ForEach-Object {
            if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
        }
        $psi.Arguments = ($escaped -join " ")
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true

        $proc = [System.Diagnostics.Process]::Start($psi)
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $proc.WaitForExit()
        if ($outTask.Result) { Write-Host $outTask.Result.TrimEnd() }
        if ($errTask.Result) { Write-Warning $errTask.Result.TrimEnd() }
        if ($proc.ExitCode -ne 0) {
            throw "WSL build step failed with exit code $($proc.ExitCode)"
        }
    } finally {
        if (Test-Path -LiteralPath $tmpWin) {
            Remove-Item -LiteralPath $tmpWin -Force -ErrorAction SilentlyContinue
        }
    }
}

$bashScript = @'
set -euo pipefail
export GIT_TERMINAL_PROMPT=0
export PATH="$HOME/.venvs/pio/bin:$HOME/.local/bin:$PATH"

TAG="$1"
PATCH_PATH="$2"
OUT_DIR="$3"
SKIP_SIM="$4"
CHECK_ONLY="$5"

REPO="$HOME/src/meshtastic-kidlock/firmware"

verify_outputs() {
  python3 - "$OUT_DIR" "$TAG" <<'PYEOF'
import glob, os, re, struct, sys
out_dir, tag = sys.argv[1], sys.argv[2]
m = re.match(r"^v?(\d+\.\d+\.\d+)", tag)
assert m, f"Could not parse MAJOR.MINOR.PATCH from tag: {tag}"
expected_ver = f"{m.group(1)}.kidlock"
uf2s = glob.glob(f"{out_dir}/firmware-muzi-base-*.uf2")
elfs = glob.glob(f"{out_dir}/firmware-muzi-base-*.elf")
assert len(uf2s) == 1, f"Expected 1 UF2 in {out_dir}, found {uf2s}"
assert len(elfs) == 1, f"Expected 1 ELF in {out_dir}, found {elfs}"
assert expected_ver in os.path.basename(uf2s[0]), f"Expected {expected_ver} in UF2 name, got {uf2s[0]}"
assert expected_ver in os.path.basename(elfs[0]), f"Expected {expected_ver} in ELF name, got {elfs[0]}"
data = open(uf2s[0], "rb").read()
assert len(data) > 0 and len(data) % 512 == 0
magic0, magic1, flags, target_addr, payload_size, block_no, num_blocks, family_id = struct.unpack_from("<IIIIIIII", data, 0)
magic_end, = struct.unpack_from("<I", data, 508)
assert magic0 == 0x0A324655 and magic1 == 0x9E5D5157 and magic_end == 0x0AB16F30
assert family_id == 0xADA52840, f"Unexpected UF2 family: 0x{family_id:08X}"
assert len(data) // 512 == num_blocks
uf2_payload = bytearray()
for off in range(0, len(data), 512):
    m0, m1, _fl, _addr, psz, bno, nblk, fid = struct.unpack_from("<IIIIIIII", data, off)
    mend, = struct.unpack_from("<I", data, off + 508)
    assert m0 == 0x0A324655 and m1 == 0x9E5D5157 and mend == 0x0AB16F30
    assert fid == 0xADA52840 and bno == off // 512 and nblk == num_blocks and psz <= 476
    uf2_payload.extend(data[off + 32 : off + 32 + psz])
uf2_blob = bytes(uf2_payload)
elf = open(elfs[0], "rb").read()
ver_marker = expected_ver.encode("ascii") + b"\x00"
home_bytes = os.path.expanduser("~").encode("utf-8")
for label, blob in (("ELF", elf), ("UF2", uf2_blob)):
    assert ver_marker in blob, f"Missing {ver_marker!r} in {label}"
    assert b"Ver: %.*s-kidlock\x00" in blob, f"Missing OLED kidlock version format in {label}"
    assert b"Settings locked\x00" in blob, f"Missing Settings locked in {label}"
    assert b"Send to #%s\x00" in blob, f"Missing Send to #%s in {label}"
    assert b"[-- Free Text --]\x00" in blob, f"Missing Free Text marker in {label}"
    assert b"[Select Destination]\x00" not in blob, f"Unexpected [Select Destination] in {label}"
    assert b"Mute Channel\x00" not in blob, f"Unexpected Mute Channel in {label}"
    assert b"User toggled Bluetooth\x00" not in blob, f"Unexpected User toggled Bluetooth in {label}"
assert home_bytes not in uf2_blob, f"Local HOME path {home_bytes!r} leaked into UF2"
zips = glob.glob(f"{out_dir}/firmware-muzi-base-*-ota.zip")
assert len(zips) == 1, f"Expected 1 OTA zip in {out_dir}, found {zips}"
import zipfile
with zipfile.ZipFile(zips[0], "r") as zf:
    for name in zf.namelist():
        assert home_bytes not in zf.read(name), f"Local HOME path {home_bytes!r} leaked into OTA zip member {name}"
print(f"Verified UF2 ({os.path.basename(uf2s[0])}, {len(data)} bytes, {num_blocks} blocks, family=0x{family_id:08X}) & ELF/UF2 markers OK")
PYEOF
  (cd "$OUT_DIR" && sha256sum -c SHA256SUMS.txt)
}

if [ "$CHECK_ONLY" = "1" ]; then
  echo "=== CheckOnly Mode ==="
  test -f "$PATCH_PATH"
  test -x "$HOME/.venvs/pio/bin/pio"
  test -d "$REPO/.git"
  TMPCHK="/tmp/kidlock-checkonly-wt"
  rm -rf "$TMPCHK"
  git -C "$REPO" worktree add --detach "$TMPCHK" "$TAG" >/dev/null 2>&1
  trap 'git -C "$REPO" worktree remove --force "$TMPCHK" >/dev/null 2>&1 || true' EXIT
  git -C "$TMPCHK" apply --check "$PATCH_PATH"
  echo "Patch cleanly applies to $TAG"
  verify_outputs
  echo "CHECK_ONLY_PASSED"
  exit 0
fi

# 1. Ensure uv + PlatformIO venv
if ! command -v uv >/dev/null 2>&1; then
  curl -LsSf https://astral.sh/uv/install.sh | sh
fi
if [ ! -x "$HOME/.venvs/pio/bin/pio" ]; then
  uv venv --python 3.12 "$HOME/.venvs/pio"
  uv pip install --python "$HOME/.venvs/pio/bin/python" --upgrade platformio meshtastic
fi

# 2. Ensure clean repo at TAG and apply patch
mkdir -p "$(dirname "$REPO")"
if [ ! -d "$REPO/.git" ]; then
  git clone --depth 1 --branch "$TAG" --recurse-submodules --shallow-submodules \
    https://github.com/meshtastic/firmware.git "$REPO"
fi
cd "$REPO"
git reset --hard HEAD
git clean -fd
git checkout -f "$TAG"
git submodule update --init --recursive --depth 1
git apply --check "$PATCH_PATH"
git apply "$PATCH_PATH"

# 3. Optional native simulation suite
if [ "$SKIP_SIM" != "1" ]; then
  echo "=== Running native Unity simulation tests ==="
  PLATFORMIO_BUILD_FLAGS="-D MUZI_KIDLOCK" pio test -e native -f test_kidlock -v
  PLATFORMIO_BUILD_FLAGS="-D MUZI_KIDLOCK" pio test -e native -f test_default
fi

# 4. Build SuperBase nRF52840 UF2 (scrub builder $HOME from __FILE__/debug paths)
echo "=== Building muzi-base MUZI_KIDLOCK firmware ==="
PLATFORMIO_BUILD_FLAGS="-D MUZI_KIDLOCK -ffile-prefix-map=$HOME=/build" ./bin/build-nrf52.sh muzi-base

mkdir -p "$OUT_DIR"
rm -f "$OUT_DIR"/firmware-muzi-base-*
cp -v release/firmware-muzi-base-* "$OUT_DIR/"
(cd "$OUT_DIR" && sha256sum firmware-muzi-base-*.uf2 firmware-muzi-base-*-ota.zip > SHA256SUMS.txt)
verify_outputs
echo "BUILD_AND_VERIFY_COMPLETE"
'@

Invoke-WslBash -ScriptBody $bashScript -ScriptArgs @(
    $MeshtasticTag,
    $patchWsl,
    $outWsl,
    $(if ($SkipSim) { "1" } else { "0" }),
    $(if ($CheckOnly) { "1" } else { "0" })
)
