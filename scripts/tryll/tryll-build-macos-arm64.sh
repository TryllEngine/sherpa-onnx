#!/usr/bin/env bash
# Tryll fork: build the macOS arm64 release package by hand.
#
# Same steps as the build-macos-arm64 job in .github/workflows/tryll-release.yaml.
# Use it when GitHub has no hosted macOS runner for the release tag.
# Steps for people and agents: scripts/tryll/README-macos.md.
#
# Usage (from the repo root, on an Apple Silicon Mac):
#   scripts/tryll/tryll-build-macos-arm64.sh v2.0.4-tryll.1
#
# Output, in the repo root:
#   sherpa-onnx-<tag>-osx-arm64-shared.tar.bz2
#   sherpa-onnx-<tag>-osx-arm64-shared.tar.bz2.sha256

[ -n "${BASH_VERSION:-}" ] || { echo "run with bash: bash $0 <tag>" >&2; exit 1; }
set -euo pipefail

# Note: no `grep -q` after a pipe below. With pipefail, grep -q exits early and
# the writer's SIGPIPE (141) would read as "no match".

TRYLL_TAG="${1:?usage: $0 <release tag, e.g. v2.0.4-tryll.1>}"
ORT_LIB=libonnxruntime.1.32.0.dylib
MIN_OS="14.0"
MARKERS="espeak_Initialize|espeak_TextToPhonemes|espeak-ng-data"
ORT_VERSION=1.32.0
ORT_TGZ_SHA256=8ddca23f532b9d4fbb279ba9b08dab6c0ac94fdc9aec2eb44a1db7049216c043

root="$(git rev-parse --show-toplevel)"
cd "$root"

err() { echo "ERROR: $*" >&2; exit 1; }

case "$root" in *" "*) err "checkout path has a space ($root); clone to a path without spaces";; esac

# Build like a clean CI runner: no local compiler or CMake overrides.
unset CC CXX CFLAGS CXXFLAGS LDFLAGS CPATH LIBRARY_PATH CMAKE_GENERATOR \
  CMAKE_PREFIX_PATH CMAKE_TOOLCHAIN_FILE CMAKE_ARGS
sw_vers
xcrun clang --version | head -n1 || true
cmake --version | head -n1 || true

# --- Preconditions ----------------------------------------------------------

[ "$(uname -s)" = Darwin ] || err "run this on macOS"
[ "$(uname -m)" = arm64 ] || err "run this on an Apple Silicon (arm64) Mac"
command -v cmake >/dev/null || err "cmake not found (brew install cmake)"
xcrun --find clang >/dev/null 2>&1 || err "Xcode command line tools not found (xcode-select --install)"

git rev-parse -q --verify "refs/tags/$TRYLL_TAG" >/dev/null \
  || err "tag $TRYLL_TAG not found; run: git fetch origin --tags"

# The package must be built from the tag's sources. Only this folder may differ.
if ! git diff --quiet "$TRYLL_TAG" HEAD -- . ':(exclude)scripts/tryll'; then
  git diff --stat "$TRYLL_TAG" HEAD -- . ':(exclude)scripts/tryll' >&2
  err "sources differ from $TRYLL_TAG (see above); check out branch tryll/v2.0.4 at the tag's sources"
fi
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  git status --short >&2
  err "working tree has uncommitted changes"
fi

work="$root/build-tryll-macos"   # git ignores build-*
rm -rf "$work"
mkdir -p "$work"

# --- ONNX Runtime (Microsoft's GitHub release; minos 14.0) -------------------

echo "== Fetch ONNX Runtime $ORT_VERSION"
tgz="$work/onnxruntime-osx-arm64-$ORT_VERSION.tgz"
curl -fSL -o "$tgz" "https://github.com/microsoft/onnxruntime/releases/download/v$ORT_VERSION/onnxruntime-osx-arm64-$ORT_VERSION.tgz"
echo "$ORT_TGZ_SHA256  $tgz" | shasum -a 256 -c -
tar xzf "$tgz" -C "$work"

pkg="$work/onnxruntime-osx-arm64-$ORT_VERSION"
ort="$work/ort-$ORT_VERSION"
mkdir -p "$ort/lib" "$ort/include"
cp "$pkg/lib/$ORT_LIB" "$ort/lib/$ORT_LIB"
# Since 1.25 Microsoft's install name is libonnxruntime.1.dylib. Tryll stages and
# verifies the library by its full version, so give it that name back. This must
# happen before the build: the linker records the install name. The edit breaks
# Microsoft's signature, hence the ad-hoc one (the Tryll release signs it again).
install_name_tool -id "@rpath/$ORT_LIB" "$ort/lib/$ORT_LIB"
codesign --force --sign - "$ort/lib/$ORT_LIB"
cp "$ort/lib/$ORT_LIB" "$ort/lib/libonnxruntime.dylib"
cp "$pkg"/include/*.h "$pkg"/include/*.inc "$ort/include/"
otool -D "$ort/lib/$ORT_LIB"

export SHERPA_ONNXRUNTIME_LIB_DIR="$ort/lib"
export SHERPA_ONNXRUNTIME_INCLUDE_DIR="$ort/include"

# --- Configure, build, install ----------------------------------------------

build="$work/build"
# Log messages embed __FILE__. Map the checkout path (sources, _deps, build
# dir: all inside it) to a neutral prefix so no local user path is shipped.
prefix_map="-ffile-prefix-map=$root=/sherpa-onnx"
echo "== Configure"
cmake -S . -B "$build" \
  -D CMAKE_C_FLAGS="$prefix_map" \
  -D CMAKE_CXX_FLAGS="$prefix_map" \
  -D CMAKE_BUILD_TYPE=Release \
  -D CMAKE_OSX_ARCHITECTURES=arm64 \
  -D CMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -D CMAKE_INSTALL_PREFIX="$build/install" \
  -D BUILD_SHARED_LIBS=ON \
  -D SHERPA_ONNX_ENABLE_TTS=ON \
  -D SHERPA_ONNX_ENABLE_PORTAUDIO=OFF \
  -D SHERPA_ONNX_ENABLE_BINARY=OFF \
  -D SHERPA_ONNX_ENABLE_PYTHON=OFF \
  -D SHERPA_ONNX_ENABLE_TESTS=OFF \
  -D SHERPA_ONNX_ENABLE_CHECK=OFF \
  -D SHERPA_ONNX_ENABLE_WEBSOCKET=OFF \
  -D SHERPA_ONNX_ENABLE_JNI=OFF \
  -D SHERPA_ONNX_ENABLE_GPU=OFF \
  -D SHERPA_ONNX_ENABLE_C_API=ON \
  -D SHERPA_ONNX_BUILD_C_API_EXAMPLES=OFF

echo "== Build and install"
cmake --build "$build" --config Release -j "$(sysctl -n hw.ncpu)"
cmake --install "$build" --config Release

lib="$build/install/lib"

# --- Licence gate -----------------------------------------------------------

echo "== Licence gate (no eSpeak / piper code in any dylib)"
shopt -s nullglob
libs=("$lib"/*.dylib)
[ ${#libs[@]} -gt 0 ] || err "no *.dylib under $lib"
fail=0
for f in "${libs[@]}"; do
  [ -L "$f" ] && continue
  echo "scan $f"
  if strings -a "$f" | grep -E "$MARKERS" >/dev/null; then
    echo "GPL eSpeak/piper marker found in $f:" >&2
    strings -a "$f" | grep -E "$MARKERS" | head -n 20 >&2 || true
    fail=1
  fi
done
[ $fail -eq 0 ] || err "licence gate failed"

# --- Check dylibs: arch, min OS, install names, rpath -----------------------

echo "== Check dylibs"
c="$lib/libsherpa-onnx-c-api.dylib"
o="$lib/$ORT_LIB"
for f in "$c" "$o"; do
  { [ -f "$f" ] && [ ! -L "$f" ]; } || err "$f is missing or a symlink"
done

# Reads all of otool's output (no early exit), so otool never gets SIGPIPE.
minos() {
  otool -l "$1" | awk '
    /LC_BUILD_VERSION/ {b=1}
    b && $1=="minos" && !d {print $2; d=1}
    /LC_VERSION_MIN_MACOSX/ {v=1}
    v && $1=="version" && !d {print $2; d=1}'
}
for f in "$c" "$o"; do
  archs="$(lipo -archs "$f")"
  [ "$archs" = arm64 ] || err "$f archs '$archs' (want arm64 only)"
  m="$(minos "$f")"
  [ -n "$m" ] || err "$f has no minos / LC_VERSION_MIN_MACOSX"
  [ "$(printf '%s\n%s\n' "$m" "$MIN_OS" | sort -V | tail -n1)" = "$MIN_OS" ] \
    || err "$f minos $m is above $MIN_OS"
  echo "$f: archs=$archs minos=$m id=$(otool -D "$f" | tail -n1)"
done

self_id="$(otool -D "$c" | tail -n1)"
otool -L "$c"
bad=0
while read -r dep _; do
  case "$dep" in
    "$self_id"|/usr/lib/*|/System/*) ;;
    "@rpath/$ORT_LIB") ;;
    *) echo "unexpected dependency of $c: $dep" >&2; bad=1 ;;
  esac
done < <(otool -L "$c" | tail -n +2)
[ $bad -eq 0 ] || err "unexpected dependencies"
otool -L "$c" | grep -F "@rpath/$ORT_LIB" >/dev/null || err "$c does not load @rpath/$ORT_LIB"

if ! otool -l "$c" | grep -A2 LC_RPATH | grep "path @loader_path " >/dev/null; then
  install_name_tool -add_rpath @loader_path "$c"
  codesign --force --sign - "$c"
fi
otool -l "$c" | grep -A2 LC_RPATH

# The only rpath allowed is @loader_path (no build-machine folders).
rpaths="$(otool -l "$c" | awk '/LC_RPATH/{r=1} r && $1=="path"{print $2; r=0}')"
[ "$rpaths" = "@loader_path" ] || err "$c rpaths must be only @loader_path, got: $(echo $rpaths)"

# No local paths in the shipped sherpa library (user name, checkout, temp dirs).
leaks="$(strings -a "$c" | grep -F -e "$root" -e "$HOME" -e "/private/tmp/" -e "/Users/" || true)"
if [ -n "$leaks" ]; then
  echo "$leaks" | head -n 20 >&2
  err "$c contains local paths (see above)"
fi

# --- Package ----------------------------------------------------------------

echo "== Package"
dst="sherpa-onnx-${TRYLL_TAG}-osx-arm64-shared"
[ ! -e "$dst.tar.bz2" ] || err "$dst.tar.bz2 already exists; move it away first (never re-upload a pinned asset)"
rm -rf "$dst" "$dst.tar.bz2.sha256"
mkdir -p "$dst/lib" "$dst/include" "$dst/licenses"
cp "$c" "$dst/lib/"
cp "$o" "$dst/lib/"
cp -R "$build/install/include/sherpa-onnx" "$dst/include/"
test -f "$dst/include/sherpa-onnx/c-api/c-api.h"
cp LICENSE "$dst/LICENSE"
cp "$pkg/LICENSE" "$dst/licenses/onnxruntime-LICENSE"
if [ -f "$pkg/ThirdPartyNotices.txt" ]; then
  cp "$pkg/ThirdPartyNotices.txt" "$dst/licenses/onnxruntime-ThirdPartyNotices.txt"
fi

# No macOS ._* files, xattrs or local user names in the tarball.
COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata --uid 0 --gid 0 \
  --uname root --gname wheel -cjf "$dst.tar.bz2" "$dst"
rm -rf "$dst"
if tar tjf "$dst.tar.bz2" | grep -E '(^|/)\._' >/dev/null; then
  err "$dst.tar.bz2 contains macOS ._* files"
fi
shasum -a 256 "$dst.tar.bz2" | tee "$dst.tar.bz2.sha256"

echo
echo "DONE: $root/$dst.tar.bz2"
echo "Next: upload it to release $TRYLL_TAG (scripts/tryll/README-macos.md, step 4)."
