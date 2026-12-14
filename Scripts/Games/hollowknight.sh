#!/data/data/com.termux/files/usr/bin/bash
# Hollow Knight (GOG Linux build, Unity 6)
#
# Usage: hollowknight.sh /path/to/hollow_knight_installer.sh
#
# Hollow Knight is x86_64, so it runs under box64 with the glibc bridge and
# renders through Vulkan on Turnip. It's a Unity 6 build, which has one
# Android-specific wall worth explaining.
#
# THE UDEV WALL (and why the shim is built the way it is)
#
#   Unity 6's Linux player uses a statically-linked SDL2 for its window. At
#   startup SDL asks udev for device hotplug by opening a NETLINK_KOBJECT_UEVENT
#   socket, and Android denies that socket (EACCES). SDL treats that as fatal,
#   bails on video init, and no window ever appears ("window backend (null)"
#   in the log, then a crash).
#
#   The fix is a tiny LD_PRELOAD shim, fakeudev.so, that catches that one
#   socket() call and swaps the blocked uevent netlink for the allowed routing
#   netlink. libudev gets a real, bindable socket, SDL's init finishes, and
#   the window comes up.
#
#   The shim is built NATIVE (aarch64, the glibc gcc) and preloaded with the
#   plain LD_PRELOAD, not BOX64_LD_PRELOAD. box64 wraps libudev with the host's
#   own copy, so the socket() call we catch lives on the native side of the
#   bridge, where a normal LD_PRELOAD reaches it. An x86_64 shim in
#   BOX64_LD_PRELOAD would never see it. The same shim clears the same wall in
#   any other native Unity Linux game.

set -eu

DEST="$HOME/games/hollowknight"
G="/data/data/com.termux/files/usr/glibc"
INSTALLER="${1:-}"

if [ -z "$INSTALLER" ] || [ ! -f "$INSTALLER" ]; then
    cat << 'USAGE'
Usage: hollowknight.sh /path/to/hollow_knight_installer.sh

You need the GOG Linux installer for Hollow Knight. Download it from your
GOG library on a desktop and copy the .sh file across.
USAGE
    exit 1
fi

echo "==> Installing packaged dependencies"
pkg install -y glibc-runner box64-glibc unzip pulseaudio
pkg install -y mesa-vulkan-icd-freedreno-glibc vulkan-icd-loader-glibc
pkg install -y libx11-glibc libxext-glibc libxcursor-glibc libxi-glibc
pkg install -y libxrandr-glibc libxfixes-glibc libxkbcommon-glibc libdrm-glibc

echo "==> Extracting the GOG installer"
mkdir -p "$DEST/game"
unzip -o "$INSTALLER" -d "$DEST/game" || true

BIN="$DEST/game/data/noarch/game/Hollow Knight"
[ -f "$BIN" ] || { echo "Hollow Knight binary not found after extracting."; exit 1; }
chmod +x "$BIN"

echo "==> Building the udev netlink shim (native aarch64)"
[ -x "$G/bin/gcc" ] || pkg install -y gcc-glibc
cat > "$DEST/fakeudev.c" << 'CEOF'
/* Android blocks the netlink socket udev uses for device hotplug (EACCES),
   and Unity's SDL treats that as fatal - so no window ever opens. We preload
   this, catch that one socket() call, and swap the blocked uevent netlink for
   the allowed routing netlink. libudev gets a real socket and SDL carries on.

   Built native (glibc gcc) and preloaded with LD_PRELOAD, not BOX64_LD_PRELOAD:
   box64 wraps libudev with the host's copy, so this socket() call lives on the
   native side of the bridge, where a plain LD_PRELOAD can reach it. */

#define _GNU_SOURCE
#include <sys/socket.h>
#include <linux/netlink.h>
#include <dlfcn.h>

static int (*real_socket)(int, int, int);   /* the real libc socket() */

int socket(int domain, int type, int protocol) {
    if (!real_socket)
        real_socket = dlsym(RTLD_NEXT, "socket");   /* look it up once */

    /* the blocked uevent netlink -> the allowed routing netlink */
    if (domain == AF_NETLINK && protocol == NETLINK_KOBJECT_UEVENT)
        protocol = NETLINK_ROUTE;

    return real_socket(domain, type, protocol);
}
CEOF

glibc-runner --shell "$G/bin/gcc -shared -fPIC '$DEST/fakeudev.c' -o '$DEST/fakeudev.so' -ldl"

echo "==> Writing launcher"
cat > "$DEST/run.sh" << 'EOF'
#!/data/data/com.termux/files/usr/bin/bash
# Hollow Knight (Unity 6) - x86_64 under box64, Vulkan on Turnip, Termux:X11.
# fakeudev.so is preloaded so SDL's udev init survives Android's blocked
# netlink socket. Mesa (softpipe) is pinned in ~/games/_runtime for the window
# while Turnip does the real rendering. Start Termux:X11 first.
# box64 warns "cannot pre-load fakeudev.so" - harmless. The shim loads into box64 itself, not the x86_64 guest.
G="/data/data/com.termux/files/usr/glibc"
D="$HOME/games/hollowknight"
RT="$HOME/games/_runtime"
BIN="$D/game/data/noarch/game/Hollow Knight"

echo "Launching Hollow Knight (Vulkan, X11 session)"

glibc-runner --shell "pulseaudio-start >/dev/null 2>&1; \
export DISPLAY=:0; \
unset WAYLAND_DISPLAY; \
export XDG_SESSION_TYPE=x11; \
export XDG_RUNTIME_DIR=/data/data/com.termux/files/usr/tmp; \
export SDL_VIDEODRIVER=x11; \
export VK_ICD_FILENAMES=$G/share/vulkan/icd.d/freedreno_icd.aarch64.json; \
export TU_DEBUG=noconform; \
export SDL_AUDIODRIVER=pulseaudio; \
export LD_LIBRARY_PATH=$RT/lib:\$LD_LIBRARY_PATH; \
export LIBGL_DRIVERS_PATH=$RT/dri; \
export LIBGL_ALWAYS_SOFTWARE=1; \
export LD_PRELOAD=$D/fakeudev.so; \
box64 '$BIN' -force-vulkan -screen-fullscreen 0 -screen-width 1280 -screen-height 720"
EOF
chmod +x "$DEST/run.sh"

cat << 'EOF'

Hollow Knight installed to ~/games/hollowknight

It needs the pinned Mesa runtime for the window (softpipe GL). If you don't
have it yet:
  bash setup.sh install Programs mesa-runtime

Start Termux:X11, then:
  ~/games/hollowknight/run.sh
EOF
