#!/usr/bin/env bash
# Mabi-on-Mac — P0 inventory probe (macOS, Apple Silicon target; read-only).
#
# Run on the Mac that will be the target:
#   scripts/p0_probe.sh                           # P0 inventory only
#   scripts/p0_probe.sh --wine /path/to/wine      # + P1 gate: 64-bit and 32-bit cmd in a temp prefix
#   scripts/p0_probe.sh --wine /path/to/wine --keep   # keep the throwaway prefix for inspection
#
# Prints "key  value" lines. Exit 0 unless --wine was given and the gate failed.
# Covers plan §7 P0/P1: OS, hardware, Metal/GPU, Rosetta, Wine/CrossOver/Whisky, Vulkan/MoltenVK,
# and (with --wine) the 32-bit launcher / 64-bit client emulation gate.

set -u

wine_bin=""
keep=0
while [ $# -gt 0 ]; do
  case "$1" in
    --wine) wine_bin="${2:-}"; shift 2 ;;
    --wine=*) wine_bin="${1#--wine=}"; shift ;;
    --keep) keep=1; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "p0_probe: unknown argument: $1" >&2; exit 2 ;;
  esac
done

say() { printf '%-24s %s\n' "$1" "$2"; }
have() { command -v "$1" >/dev/null 2>&1; }

say host.os "$(sw_vers -productName 2>/dev/null || uname -s)"
say host.os_version "$(sw_vers -productVersion 2>/dev/null || echo unknown)"
say host.os_build "$(sw_vers -buildVersion 2>/dev/null || echo unknown)"
say host.arch "$(uname -m)"
say host.kernel "$(uname -r)"
say host.cpu "$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo unknown)"
mem=$(sysctl -n hw.memsize 2>/dev/null || echo 0)
say host.mem_bytes "$mem"
say host.mem_gib "$(awk -v b="$mem" 'BEGIN { printf "%.1f", b / 1073741824 }')"
say host.ncpu "$(sysctl -n hw.ncpu 2>/dev/null || echo unknown)"
say host.vm_present "$(sysctl -n kern.hv_vmm_present 2>/dev/null || echo unknown)"

# GPU / Metal
if have system_profiler; then
  system_profiler SPDisplaysDataType 2>/dev/null |
    grep -E 'Chipset Model|Metal|Vendor|VRAM' |
    while IFS= read -r line; do say gpu "$line"; done
fi

# Rosetta 2 (x86-64 translation) — the plan's P1 gate must not rely on it
if arch -x86_64 /usr/bin/true >/dev/null 2>&1; then
  say rosetta.present yes
else
  say rosetta.present no
fi
if [ -e /usr/libexec/rosetta/oahd ]; then say rosetta.oahd yes; else say rosetta.oahd no; fi

# Wine / FEX / Metal stacks that may already be installed
for app in "/Applications/CrossOver.app" "/Applications/Whisky.app" \
           "/Applications/Game Porting Toolkit.app" "/Applications/Hadron.app" \
           "/Applications/Wine Stable.app" "/Applications/Wine Development.app"; do
  [ -e "$app" ] && say app "$app"
done
if [ -z "$wine_bin" ] && have wine; then wine_bin=$(command -v wine); fi
say wine.path "${wine_bin:-none}"
if [ -n "$wine_bin" ] && [ -x "$wine_bin" ]; then
  say wine.version "$("$wine_bin" --version 2>&1 | head -1)"
  if have codesign; then
    ent=$(codesign -d --entitlements - "$wine_bin" 2>&1 |
          grep -E 'allow-jit|allow-unsigned-executable-memory|disable-library-validation' |
          head -5 | tr -s ' ' | tr '\n' ' ')
    say wine.entitlements "${ent:-none reported}"
  fi
fi

# Vulkan / MoltenVK libraries
for d in /usr/local/lib /opt/homebrew/lib "$HOME/.wine/lib"; do
  [ -d "$d" ] || continue
  for f in "$d"/libvulkan*.dylib "$d"/libMoltenVK*.dylib; do
    [ -e "$f" ] || continue
    say vulkan.lib "$f"
  done
done
if have vulkaninfo; then
  say vulkaninfo "$(vulkaninfo --summary 2>/dev/null | grep -m1 -E 'deviceName|driverName' || echo present)"
fi

# P1 gate: run the Wine build's 64-bit and 32-bit cmd in a throwaway prefix.
if [ -n "$wine_bin" ]; then
  rc=0
  if [ ! -x "$wine_bin" ]; then
    say gate.wine "FAIL (not executable: $wine_bin)"
    exit 1
  fi
  pfx=$(mktemp -d "${TMPDIR:-/tmp}/mabi-mac-p0.XXXXXX")
  say gate.prefix "$pfx"
  WINEPREFIX="$pfx" WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml=" \
    "$wine_bin" cmd /c echo ARCH=%PROCESSOR_ARCHITECTURE% >"$pfx.out64" 2>&1
  out64=$(tr -d '\r' <"$pfx.out64" | tail -1)
  if echo "$out64" | grep -q 'ARCH='; then say gate.cmd64 "PASS ($out64)"; else say gate.cmd64 "FAIL ($out64)"; rc=1; fi

  WINEPREFIX="$pfx" WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml=" \
    "$wine_bin" 'C:\windows\syswow64\cmd.exe' /c echo ARCH=%PROCESSOR_ARCHITECTURE% >"$pfx.out32" 2>&1
  out32=$(tr -d '\r' <"$pfx.out32" | tail -1)
  if echo "$out32" | grep -q 'ARCH='; then say gate.cmd32 "PASS ($out32)"; else say gate.cmd32 "FAIL ($out32)"; rc=1; fi

  # FEX/WoW64 emulator DLLs the wine build ships (plan §2)
  for d in "$pfx/drive_c/windows/system32" "$pfx/drive_c/windows/syswow64"; do
    [ -d "$d" ] || continue
    for n in libarm64ecfex.dll libwow64fex.dll wowbox64.dll; do
      [ -e "$d/$n" ] && say gate.emulator "$d/$n"
    done
  done

  if have wineserver; then wineserver -k >/dev/null 2>&1 || true; fi
  rm -f "$pfx.out64" "$pfx.out32"
  if [ "$keep" -eq 1 ]; then say gate.prefix_kept "$pfx"; else rm -rf "$pfx"; fi
  exit "$rc"
fi
