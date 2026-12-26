#!/usr/bin/env bash
# scripts/mabi-prefix-build.sh — provision a Mabinogi Wine prefix on macOS with the verified
# working combo (Mabi-on-arm docs/razer-edge-working-combo.md §1–§2), for the Mabi-on-Mac runner
# built by build/wine-arm64-macos.sh.
#
#   scripts/mabi-prefix-build.sh --runner DIR [--prefix DIR] [--cache DIR] [--check]
#
# No Nexon binaries are downloaded or bundled. After it succeeds, install the Nexon launcher
# under the same prefix yourself (see docs/macos-experimental.md), then patch its app.asar with
# the launcher patches from Mabi-on-arm/android/nexon-launcher-patches/.
#
# What it does:
#   1. wineboot -u the prefix
#   2. Microsoft DirectX June 2010 (18 DLLs, x64+x86)  -> system32 / syswow64
#   3. Microsoft VC++ 2010 SP1 runtime (16 DLLs)        -> system32 / syswow64
#   4. DXVK 1.10.3 (x64 + x32)                          -> system32 / syswow64
#   5. DllOverrides = native,builtin for the 30 redistributable names
#   6. Nexon prerequisite + Installer product keys (5/5, both registry views)
#   7. Registry environment FEX_SMCCHECKS=none, HODLL=libwow64fex.dll
#
# Requires: macOS, cabextract (brew install cabextract), curl, shasum, tar; a runner dir with
# bin/wine, bin/wineboot. No root.

set -u

RUNNER=""
PREFIX="$HOME/Games/mabinogi/prefix"
CACHE="$HOME/Library/Caches/mabi-on-mac"
CHECK=0
FAILS=0

while [ $# -gt 0 ]; do
    case "$1" in
        --runner) RUNNER="${2:-}"; shift 2 ;;
        --prefix) PREFIX="${2:-}"; shift 2 ;;
        --cache)  CACHE="${2:-}"; shift 2 ;;
        --check)  CHECK=1; shift ;;
        -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

ok()   { echo "  ok    $*"; }
fail() { echo "  FAIL  $*"; FAILS=$((FAILS + 1)); }
note() { echo "  ..    $*"; }

# ---- inputs ----------------------------------------------------------------------------------
[ "$(uname -s)" = Darwin ] || { echo "this script is for macOS"; exit 2; }
[ -n "$RUNNER" ] || { echo "need --runner DIR (extracted build/wine-arm64-macos.sh output)"; exit 2; }
WINE="$RUNNER/bin/wine"
WINEBOOT="$RUNNER/bin/wineboot"
[ -x "$WINE" ] || { echo "no wine at $WINE"; exit 2; }
[ -x "$WINEBOOT" ] || { echo "no wineboot at $WINEBOOT"; exit 2; }

W="$PREFIX/drive_c/windows"
DX_NAMES="d3dx9_43 d3dx10_43 d3dx11_43 d3dcsx_43 d3dcompiler_43 xaudio2_7 xactengine3_7 xapofx1_5 xinput1_3"
VC_NAMES="msvcr100 msvcp100 vcomp100 mfc100 mfc100u mfcm100 mfcm100u atl100"
DXVK_NAMES="d3d10 d3d10_1 d3d10core d3d11 d3d9 dxgi"
OVERRIDES="d3d8 d3d9 d3d10core d3d11 dxgi d3dx9_43 d3dx10_43 d3dx11_43 d3dcsx_43 d3dcompiler_43 \
xaudio2_7 xactengine3_7 xapofx1_5 xinput1_3 msvcr100 msvcp100 vcomp100 mfc100 mfc100u mfcm100 \
mfcm100u atl100 msvcp140 vcruntime140 vcruntime140_1 concrt140 vccorlib140 msvcp80 msvcr80 \
msvcp90 msvcr90"

# ---- --check: report the prefix, change nothing ----------------------------------------------
if [ "$CHECK" -eq 1 ]; then
    echo "prefix: $PREFIX"
    for n in $DX_NAMES $VC_NAMES $DXVK_NAMES; do
        printf '  %-16s system32:%-14s syswow64:%s\n' "$n" \
            "$([ -f "$W/system32/$n.dll" ] && echo present || echo absent)" \
            "$([ -f "$W/syswow64/$n.dll" ] && echo present || echo absent)"
    done
    "$WINE" reg query 'HKCU\Software\Wine\DllOverrides' 2>/dev/null | grep -c 'native,builtin' | xargs echo "DllOverrides native,builtin entries:"
    "$WINE" reg query 'HKLM\System\ControlSet001\Control\Session Manager\Environment' 2>/dev/null |
        grep -E 'FEX_SMCCHECKS|HODLL' | sed 's/^/  /'
    exit 0
fi

command -v cabextract >/dev/null 2>&1 || { echo "cabextract missing: brew install cabextract"; exit 2; }
command -v curl >/dev/null 2>&1 || { echo "curl missing"; exit 2; }
mkdir -p "$CACHE" "$CACHE/vc2010"

export WINEPREFIX="$PREFIX" WINEDEBUG=-all

# ---- 1. prefix -------------------------------------------------------------------------------
if [ ! -f "$PREFIX/system.reg" ]; then
    echo "==> wineboot -u $PREFIX"
    mkdir -p "$PREFIX"
    "$WINEBOOT" -u >/dev/null 2>&1
fi

# ---- downloads -------------------------------------------------------------------------------
fetch() { # fetch <name> <url> <sha256> <dest>
    local name=$1 url=$2 sha=$3 dest=$4 got
    if [ ! -f "$dest" ]; then
        echo "==> downloading $name"
        curl -fsSL --retry 3 -o "$dest.part" "$url" || { fail "$name download"; rm -f "$dest.part"; return 1; }
        mv "$dest.part" "$dest"
    fi
    got=$(shasum -a 256 "$dest" | awk '{print $1}')
    if [ "$got" = "$sha" ]; then ok "$name sha256 verified"
    else fail "$name sha256 ($got != $sha)"; return 1; fi
}

DX_URL='https://download.microsoft.com/download/8/4/A/84A35BF1-DAFE-4AE8-82AF-AD2AE20B6B14/directx_Jun2010_redist.exe'
DX_SHA='053f76dcbb28802e23341b6a787e3b0791c0fa5c8d4d011b1044172dbf89c73b'
VC86_URL='https://download.microsoft.com/download/1/6/5/165255E7-1014-4D0A-B094-B6A430A6BFFC/vcredist_x86.exe'
VC86_SHA='99dce3c841cc6028560830f7866c9ce2928c98cf3256892ef8e6cf755147b0d8'
VC64_URL='https://download.microsoft.com/download/1/6/5/165255E7-1014-4D0A-B094-B6A430A6BFFC/vcredist_x64.exe'
VC64_SHA='f3b7a76d84d23f91957aa18456a14b4e90609e4ce8194c5653384ed38dada6f3'
DXVK_URL='https://github.com/doitsujin/dxvk/releases/download/v1.10.3/dxvk-1.10.3.tar.gz'
DXVK_SHA='8d1a3c912761b450c879f98478ae64f6f6639e40ce6848170a0f6b8596fd53c6'

# ---- 2. DirectX June 2010 (18 DLLs) ----------------------------------------------------------
DX_PKG="$CACHE/directx_Jun2010_redist.exe"
DX_CABS="$CACHE/dx-cabs"
if fetch directx_Jun2010_redist.exe "$DX_URL" "$DX_SHA" "$DX_PKG"; then
    if [ ! -d "$DX_CABS" ] || ! ls "$DX_CABS"/*.cab >/dev/null 2>&1; then
        echo "==> unpacking DirectX cabinets"
        rm -rf "$DX_CABS"; mkdir -p "$DX_CABS"
        cabextract -q -d "$DX_CABS" "$DX_PKG" >/dev/null 2>&1 || fail "cabextract on $DX_PKG"
    fi
    place_dx() { # place_dx <name> <x86|x64> <syswow64|system32>
        local n=$1 suf=$2 tree=$3 cab ent hit dst out found=0
        out=$(mktemp -d)
        for cab in "$DX_CABS"/*_"${suf}".cab; do
            [ -f "$cab" ] || continue
            ent=$(cabextract -q -l "$cab" 2>/dev/null |
                  awk -v want="$n.dll" 'tolower($NF) == tolower(want) { print $NF; exit }')
            [ -n "$ent" ] || continue
            rm -f "$out"/*.dll 2>/dev/null
            cabextract -q -F "$ent" -d "$out" "$cab" >/dev/null 2>&1 || continue
            hit="$out/$ent"; [ -f "$hit" ] || continue
            dst="$W/$tree/$n.dll"
            rm -f "$dst"
            cp "$hit" "$dst" && chmod 644 "$dst" || { fail "$n.dll copy"; break; }
            if cmp -s "$hit" "$dst"; then ok "$n.dll -> $tree ($(wc -c <"$dst" | tr -d ' ') B)"
            else fail "$n.dll verify"; fi
            found=1; break
        done
        rm -rf "$out"
        [ "$found" = 1 ] || fail "$n.dll ($suf) not found in *_${suf}.cab"
    }
    for n in $DX_NAMES; do
        place_dx "$n" x86 syswow64
        place_dx "$n" x64 system32
    done
fi

# ---- 3. VC++ 2010 SP1 runtime (16 DLLs) ------------------------------------------------------
extract_exe() { # extract_exe <exe> <outdir>  — cabextract first, 7z fallback
    local exe=$1 out=$2 z
    rm -rf "$out"; mkdir -p "$out"
    cabextract -q -d "$out" "$exe" >/dev/null 2>&1
    if [ -f "$out/vc_red.cab" ]; then return 0; fi
    if command -v 7z >/dev/null 2>&1; then z=7z
    elif command -v 7za >/dev/null 2>&1; then z=7za
    else return 1; fi
    "$z" x -y -o"$out" "$exe" >/dev/null 2>&1
    [ -f "$out/vc_red.cab" ]
}

vc_install() { # vc_install <x86|x64> <syswow64|system32>
    local arch=$1 tree=$2 exe src_dir red svc n src dst
    case "$arch" in
        x86) exe="$CACHE/vcredist_x86.exe"; fetch vcredist_x86.exe "$VC86_URL" "$VC86_SHA" "$exe" || return 1 ;;
        x64) exe="$CACHE/vcredist_x64.exe"; fetch vcredist_x64.exe "$VC64_URL" "$VC64_SHA" "$exe" || return 1 ;;
    esac
    src_dir="$CACHE/vc2010/x-$arch"
    extract_exe "$exe" "$src_dir" || { fail "extract $exe"; return 1; }
    red="$CACHE/vc2010/$arch"
    if [ ! -d "$red" ] || ! ls "$red"/F_CENTRAL_* >/dev/null 2>&1; then
        rm -rf "$red"; mkdir -p "$red"
        cabextract -q -d "$red" "$src_dir/vc_red.cab" >/dev/null 2>&1 || { fail "cabextract vc_red.cab ($arch)"; return 1; }
    fi
    for n in $VC_NAMES; do
        src="$red/F_CENTRAL_${n}_${arch}"
        dst="$W/$tree/$n.dll"
        if [ ! -f "$src" ]; then fail "$n.dll ($arch): no F_CENTRAL_${n}_${arch} in vc_red.cab"; continue; fi
        rm -f "$dst"
        cp "$src" "$dst" && chmod 644 "$dst" || { fail "$n.dll copy ($arch)"; continue; }
        if cmp -s "$src" "$dst"; then ok "$n.dll -> $tree ($(wc -c <"$dst" | tr -d ' ') B)"
        else fail "$n.dll verify ($arch)"; fi
    done
}
vc_install x86 syswow64
vc_install x64 system32

# ---- 4. DXVK 1.10.3 (x64 + x32) --------------------------------------------------------------
DXVK_TGZ="$CACHE/dxvk-1.10.3.tar.gz"
DXVK_DIR="$CACHE/dxvk-1.10.3"
if fetch dxvk-1.10.3.tar.gz "$DXVK_URL" "$DXVK_SHA" "$DXVK_TGZ"; then
    [ -d "$DXVK_DIR" ] || tar -xzf "$DXVK_TGZ" -C "$CACHE" 2>/dev/null
    for f in $DXVK_NAMES; do
        for pair in "x64:system32" "x32:syswow64"; do
            a=${pair%%:*}; t=${pair##*:}
            src="$DXVK_DIR/$a/$f.dll"; dst="$W/$t/$f.dll"
            if [ ! -f "$src" ]; then fail "dxvk $a/$f.dll missing"; continue; fi
            rm -f "$dst"
            cp "$src" "$dst" && chmod 644 "$dst" || { fail "dxvk $f.dll -> $t"; continue; }
            if cmp -s "$src" "$dst"; then ok "dxvk $f.dll -> $t"; else fail "dxvk $f.dll verify ($t)"; fi
        done
    done
fi

# ---- 5-7. registry ---------------------------------------------------------------------------
echo "==> registry"
wine_reg() { "$WINE" reg add "$@" >/dev/null 2>&1; }

for n in $OVERRIDES; do
    if wine_reg 'HKCU\Software\Wine\DllOverrides' /v "$n" /t REG_SZ /d 'native,builtin' /f; then
        ok "override $n = native,builtin"
    else fail "override $n"; fi
done

if wine_reg 'HKCU\Software\Nexon Launcher\Prerequisites\directx' /f; then ok "prereq directx key"; else fail "prereq directx key"; fi
if wine_reg 'HKCU\Software\Nexon\NGS\NGService\0' /f; then ok "prereq NGService key"; else fail "prereq NGService key"; fi

for view in 'Software\Classes\Installer\Products' 'Software\Wow6432Node\Classes\Installer\Products'; do
    if wine_reg "HKLM\\$view\\1926E8D15D0BCE53481466615F760A7F" /v ProductName /t REG_SZ \
        /d 'Microsoft Visual C++ 2010  x86 Redistributable' /f; then
        ok "Installer product x86 in $view"
    else fail "Installer product x86 in $view"; fi
    if wine_reg "HKLM\\$view\\1D5E3C0FEDA1E123187686FED06E995A" /v ProductName /t REG_SZ \
        /d 'Microsoft Visual C++ 2010   x64 Redistributable' /f; then
        ok "Installer product x64 in $view"
    else fail "Installer product x64 in $view"; fi
done

ENV_KEY='HKLM\System\ControlSet001\Control\Session Manager\Environment'
if wine_reg "$ENV_KEY" /v FEX_SMCCHECKS /t REG_SZ /d none /f; then ok "env FEX_SMCCHECKS = none"; else fail "env FEX_SMCCHECKS"; fi
if wine_reg "$ENV_KEY" /v HODLL /t REG_SZ /d libwow64fex.dll /f; then ok "env HODLL = libwow64fex.dll"; else fail "env HODLL"; fi

# ---- summary ---------------------------------------------------------------------------------
echo
if [ "$FAILS" -eq 0 ]; then
    echo "prefix provisioned: $PREFIX"
    echo "next: WINEPREFIX=\"$PREFIX\" \"$WINE\" NexonLauncherSetup.exe /S   (then patch the launcher; docs/macos-experimental.md)"
else
    echo "$FAILS check(s) failed"
    exit 1
fi
