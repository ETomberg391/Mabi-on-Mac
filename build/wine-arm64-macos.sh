#!/bin/bash
# build/wine-arm64-macos.sh — build the Mabi-on-Mac ARM64 macOS Wine runner.
#
# Base: upstream Wine 12.0-rc3 (wine-mirror/wine, tag wine-12.0-rc3)
# Patches, in order:
#   1. Mach9 FEX-on-macOS series (23 patches), from iagodpassos/wine-macos-arm64 tag v12.0-rc3
#      (Mach9, Alexander Theißen) — Wine running x86/x86-64 through FEX on ARM64 macOS
#   2. our h5 NGS/BlackCipher compatibility set, patches/wine-h5/*.patch (6 files:
#      identity, SMBIOS, env, LFH, rc3 smbios-compat, macOS smbios-identity)
# Emulators: FEX (athei/FEX at the pinned Mach9 commit) as libwow64fex (x86/WoW64) and
# libarm64ecfex (x86-64/ARM64EC)
#
# MUST run on an Apple Silicon Mac, macOS 27+ (Wine's ARM64 loader floor), with Xcode Command
# Line Tools and Homebrew:  brew install bison freetype gnutls pkg-config cmake ninja git xz
#
# Usage: build/wine-arm64-macos.sh [--clean]
# Output: dist/mabi-wine-12.0rc3-arm64-macos-h5.tar.xz (+ .sha256)
#
# NOTE: the produced loader is ad-hoc signed. Running 32-bit (PE32) code — the Nexon launcher is
# PE32 — needs the restricted com.apple.developer.cross-architecture-support entitlement on the
# loader, which can only come from a provisioning profile (see docs/macos-experimental.md §4).

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

CLEAN=0
[ "${1:-}" = "--clean" ] && CLEAN=1

WINE_TAG=wine-12.0-rc3
WINE_REPO=https://github.com/wine-mirror/wine.git
MACH9_TAG=v12.0-rc3
MACH9_REPO=https://github.com/iagodpassos/wine-macos-arm64.git
FEX_COMMIT=a51beb137fe357bd724a40a4fb5077601fed89fa
FEX_REPO=https://github.com/athei/FEX.git
LLVM_MINGW_VERSION=20261202
LLVM_MINGW_SHA256=cbf33e0d169989c45f250c01e22f6db85471def1c53474a9b408419de2f2e4fa
LIBINOTIFY_VERSION=20240724
LIBINOTIFY_SHA256=5cc3fb7af407b17b7daa871cc98bb882716c4b5c296fadfb66bfe86c37cc599c
MACOS_FLOOR=27.0

NAME=mabi-wine-12.0rc3-arm64-macos-h5
CACHE=${MABI_MAC_CACHE:-$HOME/Library/Caches/mabi-on-mac}
WORK="$ROOT/work"
SRC="$WORK/src"
OUT="$WORK/out"
DIST="$ROOT/dist"
STAGE="$OUT/stage"
export MACOSX_DEPLOYMENT_TARGET="$MACOS_FLOOR"

step() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# ---- platform -------------------------------------------------------------------------------
[ "$(uname -s)" = Darwin ] || die "run on macOS"
[ "$(uname -m)" = arm64 ] || die "run on Apple Silicon (uname -m: $(uname -m))"

for c in git make pkg-config clang brew curl xz; do
    command -v "$c" >/dev/null 2>&1 || die "missing tool: $c"
done
BREW=$(brew --prefix)
BISON="$BREW/opt/bison/bin/bison"
[ -x "$BISON" ] || die "bison >= 3 missing: brew install bison"
for pkg in freetype gnutls; do
    [ -e "$BREW/opt/$pkg/lib/lib$pkg.dylib" ] || die "missing $pkg: brew install $pkg"
done

if [ "$CLEAN" -eq 1 ]; then
    step "clean: removing $OUT"
    rm -rf "$OUT"
fi
mkdir -p "$CACHE" "$SRC" "$OUT" "$DIST"

# ---- llvm-mingw (PE toolchain) --------------------------------------------------------------
MINGW_DIR="$CACHE/llvm-mingw-$LLVM_MINGW_VERSION-ucrt-macos-universal"
if [ ! -x "$MINGW_DIR/bin/aarch64-w64-mingw32-clang" ]; then
    step "llvm-mingw $LLVM_MINGW_VERSION"
    tarball="$CACHE/llvm-mingw-$LLVM_MINGW_VERSION-ucrt-macos-universal.tar.xz"
    curl -fsSL -o "$tarball" \
        "https://github.com/mstorsjo/llvm-mingw/releases/download/$LLVM_MINGW_VERSION/llvm-mingw-$LLVM_MINGW_VERSION-ucrt-macos-universal.tar.xz" \
        || die "llvm-mingw download failed"
    echo "$LLVM_MINGW_SHA256  $tarball" | shasum -a 256 -c --status || die "llvm-mingw sha256 mismatch"
    tar -xJf "$tarball" -C "$CACHE" || die "llvm-mingw extract failed"
fi
for triple in aarch64-w64-mingw32 arm64ec-w64-mingw32; do
    [ -x "$MINGW_DIR/bin/$triple-clang" ] || die "llvm-mingw in $MINGW_DIR has no $triple target"
done

# ---- wine source + Mach9 + h5 patches --------------------------------------------------------
WINE_SRC="$SRC/wine"
if [ ! -d "$WINE_SRC/.git" ]; then
    step "cloning wine $WINE_TAG"
    git clone -q --depth 1 --branch "$WINE_TAG" "$WINE_REPO" "$WINE_SRC" || die "wine clone failed"
fi
git -C "$WINE_SRC" reset -q --hard
git -C "$WINE_SRC" clean -fdxq

MACH9_DIR="$SRC/mach9-patches"
if [ ! -d "$MACH9_DIR/.git" ]; then
    step "cloning Mach9 patch series $MACH9_TAG"
    git clone -q --depth 1 --branch "$MACH9_TAG" "$MACH9_REPO" "$MACH9_DIR" || die "mach9 patches clone failed"
fi
for p in "$MACH9_DIR"/patches/wine/*.patch; do
    git -C "$WINE_SRC" apply --whitespace=nowarn "$p" || die "Mach9 patch failed: $(basename "$p")"
done
step "Mach9 patches applied: $(ls "$MACH9_DIR"/patches/wine/*.patch | wc -l | tr -d ' ')"

for p in "$ROOT"/patches/wine-h5/*.patch; do
    git -C "$WINE_SRC" apply --whitespace=nowarn "$p" || die "h5 patch failed: $(basename "$p")"
done
step "h5 patches applied: $(ls "$ROOT"/patches/wine-h5/*.patch | wc -l | tr -d ' ')"

# ---- FEX (x86 WoW64 + x86-64 ARM64EC) --------------------------------------------------------
FEX_SRC="$SRC/FEX"
FEX_DIST="$OUT/fex"
if [ ! -d "$FEX_SRC/.git" ]; then
    step "fetching FEX $FEX_COMMIT"
    mkdir -p "$FEX_SRC"
    git init -q "$FEX_SRC"
    git -C "$FEX_SRC" remote add origin "$FEX_REPO"
fi
git -C "$FEX_SRC" fetch -q --depth 1 origin "$FEX_COMMIT" || die "FEX fetch failed"
git -C "$FEX_SRC" checkout -q --detach FETCH_HEAD
git -C "$FEX_SRC" submodule update --init --recursive --depth 1
if git -C "$FEX_SRC" submodule status --recursive | grep -q '^[-+U]'; then
    die "FEX submodules do not match $FEX_COMMIT"
fi

export PATH="$PATH:$MINGW_DIR/bin"
for target in wow64 arm64ec; do
    case $target in
        wow64)   triple=aarch64-w64-mingw32 ;;
        arm64ec) triple=arm64ec-w64-mingw32 ;;
    esac
    step "FEX $target ($triple)"
    cmake -S "$FEX_SRC" -B "$OUT/fex-build/$target" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE="$FEX_SRC/Data/CMake/toolchain_mingw.cmake" \
        -DMINGW_TRIPLE="$triple" \
        -DCMAKE_INSTALL_LIBDIR="lib/wine/aarch64-windows" \
        -DENABLE_LTO=False -DENABLE_ASSERTIONS=False -DENABLE_JEMALLOC_GLIBC_ALLOC=False \
        -DBUILD_TESTING=False -DTUNE_ARCH=generic -DTUNE_CPU=none -DRANGES_NATIVE=OFF \
        -DENABLE_CCACHE=OFF >/dev/null
    cmake --build "$OUT/fex-build/$target" >/dev/null
done

step "FEX unixlib (Apple clang, arm64)"
cmake -S "$FEX_SRC/Source/Windows/UnixLib" -B "$OUT/fex-build/unixlib" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_FLOOR" \
    -DCMAKE_INSTALL_LIBDIR="lib/wine/aarch64-unix" >/dev/null
cmake --build "$OUT/fex-build/unixlib" >/dev/null

rm -rf "$OUT/fex-install"
for t in wow64 arm64ec unixlib; do
    DESTDIR="$OUT/fex-install" cmake --install "$OUT/fex-build/$t" --prefix / >/dev/null
done
mkdir -p "$FEX_DIST/aarch64-windows" "$FEX_DIST/aarch64-unix"
for f in aarch64-windows/libwow64fex.dll aarch64-windows/libarm64ecfex.dll \
         aarch64-unix/libwow64fex.so aarch64-unix/libarm64ecfex.so; do
    [ -f "$OUT/fex-install/lib/wine/$f" ] || die "FEX install has no lib/wine/$f"
    cp "$OUT/fex-install/lib/wine/$f" "$FEX_DIST/$f"
done
git -C "$FEX_SRC" rev-parse HEAD > "$FEX_DIST/COMMIT"

# ---- libinotify-kqueue (ReadDirectoryChangesW) -----------------------------------------------
DEPS="$OUT/deps"
if [ ! -f "$DEPS/lib/libinotify.a" ]; then
    step "libinotify-kqueue $LIBINOTIFY_VERSION"
    tarball="$CACHE/libinotify-$LIBINOTIFY_VERSION.tar.gz"
    [ -f "$tarball" ] || curl -fsSL -o "$tarball" \
        "https://github.com/libinotify-kqueue/libinotify-kqueue/releases/download/$LIBINOTIFY_VERSION/libinotify-$LIBINOTIFY_VERSION.tar.gz" \
        || die "libinotify download failed"
    echo "$LIBINOTIFY_SHA256  $tarball" | shasum -a 256 -c --status || die "libinotify sha256 mismatch"
    rm -rf "$OUT/libinotify"
    mkdir -p "$OUT/libinotify"
    tar -xzf "$tarball" -C "$OUT/libinotify" --strip-components 1
    (
        cd "$OUT/libinotify"
        ./configure --quiet --prefix="$DEPS" --disable-shared --enable-static CC="clang -arch arm64"
        make -j"$(sysctl -n hw.ncpu)" >/dev/null
        make install >/dev/null
    )
fi
[ -f "$DEPS/lib/libinotify.a" ] || die "libinotify-kqueue not installed in $DEPS"

# ---- configure + make + install --------------------------------------------------------------
WINE_BUILD="$OUT/wine-build"
mkdir -p "$WINE_BUILD"

OPTIONS=(
    --with-coreaudio --with-freetype --with-gnutls --with-opencl --without-opengl
    --with-pcsclite PCSCLITE_LIBS="-framework PCSC"
    --with-inotify INOTIFY_CFLAGS="-I$DEPS/include" INOTIFY_LIBS="-L$DEPS/lib -linotify"
    --without-alsa --without-capi --without-cups --without-dbus --without-ffmpeg
    --without-fontconfig --without-gettext --without-gphoto --without-gssapi
    --without-gstreamer --without-hwloc --without-krb5
    --without-netapi --without-oss --without-pcap --without-pulse --without-sane
    --without-sdl --without-udev --without-usb --without-v4l2 --without-va
    --without-vulkan --without-wayland --without-x --without-xcomposite
    --without-xcursor --without-xfixes --without-xinerama --without-xinput
    --without-xinput2 --without-xrandr --without-xrender --without-xshape
    --without-xshm --without-xxf86vm
)

cd "$WINE_BUILD"
if [ ! -f Makefile ]; then
    step "configure"
    "$WINE_SRC/configure" \
        --prefix="$STAGE" \
        --host=aarch64-apple-darwin \
        --disable-tests \
        --enable-archs=arm64ec,aarch64,i386 \
        --with-mingw="$MINGW_DIR/bin/clang" \
        "${OPTIONS[@]}" \
        CC="clang -arch arm64" \
        BISON="$BISON" \
        PKG_CONFIG_PATH="$BREW/lib/pkgconfig" \
        CPPFLAGS="-I$BREW/include" \
        LDFLAGS="-L$BREW/lib" \
        CODESIGN_IDENTITY=- PROVISIONING_PROFILE= \
        || die "configure failed (see $WINE_BUILD/config.log)"
fi
grep -q '^#define HAVE_SYS_INOTIFY_H 1' "$WINE_BUILD/include/config.h" || die "inotify not detected"
grep -q '^INOTIFY_LIBS = .*-linotify' "$WINE_BUILD/Makefile" || die "configure did not pick up libinotify"

step "make"
make -j"$(sysctl -n hw.ncpu)" || die "make failed"

step "stage"
rm -rf "$STAGE"
make install >/dev/null

# ---- FEX into the stage ----------------------------------------------------------------------
cp "$FEX_DIST/aarch64-windows/libwow64fex.dll" "$STAGE/lib/wine/aarch64-windows/"
cp "$FEX_DIST/aarch64-windows/libarm64ecfex.dll" "$STAGE/lib/wine/aarch64-windows/"
cp "$FEX_DIST/aarch64-windows/libwow64fex.dll" "$STAGE/lib/wine/aarch64-windows/xtajit.dll"
cp "$FEX_DIST/aarch64-windows/libarm64ecfex.dll" "$STAGE/lib/wine/aarch64-windows/xtajit64.dll"
cp "$FEX_DIST/aarch64-unix/libwow64fex.so" "$FEX_DIST/aarch64-unix/libarm64ecfex.so" \
   "$STAGE/lib/wine/aarch64-unix/"

[ -f "$STAGE/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine" ] \
    || die "make install did not leave the loader in wine.app"

# ---- package ---------------------------------------------------------------------------------
step "package $NAME"
tar -cJf "$DIST/$NAME.tar.xz" -C "$STAGE" . || die "tar failed"
shasum -a 256 "$DIST/$NAME.tar.xz" | awk '{print $1}' > "$DIST/$NAME.tar.xz.sha256"

step "done: $DIST/$NAME.tar.xz"
echo "  sha256: $(cat "$DIST/$NAME.tar.xz.sha256")"
echo "  wine:   $("$STAGE/bin/wine" --version 2>/dev/null || echo '(loader not runnable unsigned; see note)')"
cat <<'EOF'

NOTE: the loader is ad-hoc signed. To run 32-bit (PE32) code — the Nexon launcher is PE32 —
macOS requires the restricted com.apple.developer.cross-architecture-support entitlement on
the loader (it can only come from a Developer ID provisioning profile) and for 4K-page /
custom x18 support. See docs/macos-experimental.md §4 (Signing) and §"Verification".
EOF
