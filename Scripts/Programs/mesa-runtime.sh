#!/data/data/com.termux/files/usr/bin/bash
# ============================================================================
#  mesa-runtime.sh - build Mesa 26.3.2 for the Termux glibc bridge and pin it
#  into ~/games/_runtime, so box64/glibc games keep a working GL + Vulkan
#  stack no matter what a Termux update does to the system Mesa.
#
#  WHY THIS EXISTS
#    The glibc Mesa package (24.2.6) can't give box64 OpenGL games a GLX
#    visual - they die with "Couldn't find matching GLX visual". Mesa 26.3.2
#    built with classic DRI GLX fixes it. This script does that build once and
#    copies the result into ~/games/_runtime; every game launcher loads from
#    there if it exists, so a later `pkg upgrade` can't take it away.
#
#  WHAT IT PRODUCES
#    ~/games/_runtime/lib                 GL client stack + libgallium + Turnip
#    ~/games/_runtime/dri                 the zink DRI driver
#    ~/games/_runtime/freedreno_icd.json  Vulkan ICD -> the pinned Turnip
#
#  Takes ~10-15 min: a shallow clone and a few hundred compiles. Safe to
#  re-run; it rebuilds and re-copies.
# ============================================================================

set -eu

PREFIX_DIR="/data/data/com.termux/files/usr"
GLIBC="$PREFIX_DIR/glibc"
SRC="$HOME/mesa"
RT="$HOME/games/_runtime"
TAG="mesa-26.3.2"

echo "==> Installing build dependencies"
# Native host build tools.
pkg install -y git ninja bison flex
# glibc dev packages Mesa links against. If meson later stops on a missing
# dependency (e.g. xshmfence, xxf86vm, zstd, expat), install the matching
# <name>-glibc package and re-run - these are the ones needed here.
pkg install -y libdrm-glibc libglvnd-glibc mesa-glibc \
    libx11-glibc libxcb-glibc libxext-glibc libxrandr-glibc libxfixes-glibc \
    zlib-glibc mesa-vulkan-icd-freedreno-glibc vulkan-icd-loader-glibc

echo "==> Bootstrapping meson + mako in the glibc Python"
# The glibc Python ships without pip; ensurepip installs it from bundled
# wheels (no download). meson drives the build, mako generates code.
glibc-runner --shell 'python3 -m ensurepip --upgrade'
glibc-runner --shell 'python3 -m pip install meson mako'

echo "==> Getting Mesa $TAG"
if [ ! -d "$SRC/.git" ]; then
    git clone --depth 1 --branch "$TAG" \
        https://gitlab.freedesktop.org/mesa/mesa.git "$SRC"
else
    git -C "$SRC" fetch --depth 1 origin tag "$TAG"
    git -C "$SRC" checkout "$TAG"
fi

echo "==> Configuring (DRI GLX, zink, glvnd - no LLVM, keep the system Turnip)"
# PKG_CONFIG_LIBDIR forces the glibc .pc files, so the build uses glibc
# headers, not Termux's native (Bionic) ones.
rm -rf "$SRC/build-glibc"
glibc-runner --shell "cd '$SRC' && PKG_CONFIG_LIBDIR=$GLIBC/lib/pkgconfig meson setup build-glibc --prefix=$GLIBC --libdir=lib -Dbuildtype=release -Dgallium-drivers=zink -Dvulkan-drivers= -Dglx=dri -Degl=enabled -Dgbm=enabled -Dglvnd=true -Dplatforms=x11 -Dllvm=disabled -Dshared-glapi=enabled"

echo "==> Building (this is the long part)"
glibc-runner --shell "cd '$SRC' && ninja -C build-glibc"

echo "==> Installing into the glibc tree"
glibc-runner --shell "cd '$SRC' && meson install -C build-glibc"

echo "==> Pinning the GL stack into $RT"
mkdir -p "$RT/lib" "$RT/dri"
cp -a "$GLIBC"/lib/libGL.so* "$GLIBC"/lib/libGLX* "$GLIBC"/lib/libGLdispatch* \
      "$GLIBC"/lib/libEGL* "$GLIBC"/lib/libGLESv* "$RT/lib/"
cp -a "$GLIBC"/lib/libgbm.so* "$GLIBC"/lib/libgallium-*.so "$RT/lib/"
cp -a "$GLIBC"/lib/dri/libdril_dri.so "$RT/dri/"
ln -sf libdril_dri.so "$RT/dri/zink_dri.so"

echo "==> Pinning the Turnip Vulkan driver"
cp -a "$GLIBC"/lib/libvulkan_freedreno.so "$RT/lib/"
cat > "$RT/freedreno_icd.json" << ICD
{
    "ICD": {
        "api_version": "1.4.354",
        "library_arch": "64",
        "library_path": "$RT/lib/libvulkan_freedreno.so"
    },
    "file_format_version": "1.0.1"
}
ICD

echo
echo "Done. Pinned Mesa + Turnip are in $RT"
echo "Game launchers that check for it will use it automatically."
