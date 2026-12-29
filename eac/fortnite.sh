#!/bin/sh
# Start the Epic Games Launcher for Fortnite. The launcher's AppImage is kept
# on the Desktop and downloaded if missing. Run this as the user who plays,
# not as root.

URL=https://launcher-public-service-prod06.ol.epicgames.com/launcher/api/installer/download/EpicGamesLauncher-x86_64.AppImage

fail() {
    echo "$1" >&2
    if command -v kdialog >/dev/null 2>&1; then kdialog --error "$1" 2>/dev/null
    elif command -v zenity >/dev/null 2>&1; then zenity --error --text="$1" 2>/dev/null; fi
    exit 1
}

# Download the launcher, with a window that shows it; Cancel stops it
download() {
    if ! command -v zenity >/dev/null 2>&1 || [ -z "$WAYLAND_DISPLAY$DISPLAY" ]; then
        curl -fL -o "$launcher.part" "$URL"
        return
    fi
    curl -fL -o "$launcher.part" "$URL" &
    pid=$!
    while kill -0 $pid 2>/dev/null; do
        echo "# Downloading the Epic Games Launcher (only the first time)... $(( $(stat -c %s "$launcher.part" 2>/dev/null || echo 0) / 1048576 )) MB"
        sleep 1
    done | zenity --progress --pulsate --auto-close --title=Fortnite --width=450 2>/dev/null || kill $pid 2>/dev/null
    wait $pid
}

[ "$(id -u)" -ne 0 ] || fail "Run this as your normal user, not as root."

desktop=$(xdg-user-dir DESKTOP 2>/dev/null)
[ -n "$desktop" ] || desktop=$HOME/Desktop

# The newest version, if there are several
launcher=$(ls "$desktop"/EpicGamesLauncher-x86_64*.AppImage 2>/dev/null | sort -V | tail -n 1)
if [ -z "$launcher" ]; then
    launcher=$desktop/EpicGamesLauncher-x86_64.AppImage
    mkdir -p "$desktop"
    # A second click while it downloads must not start another one
    exec 9> "$launcher.lock"
    flock -n 9 || fail "The Epic Games Launcher is still downloading. Wait for its window to close."
    download && mv "$launcher.part" "$launcher" || {
        rm -f "$launcher.part" "$launcher.lock"
        fail "The Epic Games Launcher was not downloaded. Check the network and try again."
    }
    rm -f "$launcher.lock"
    exec 9>&-
fi
[ -x "$launcher" ] || chmod +x "$launcher"

# With two graphics cards, run the game on the NVIDIA one
if [ -r /proc/driver/nvidia/version ]; then
    export __NV_PRIME_RENDER_OFFLOAD=1
    export __VK_LAYER_NV_optimus=NVIDIA_only
    export DXVK_FILTER_DEVICE_NAME=NVIDIA
    export VKD3D_FILTER_DEVICE_NAME=NVIDIA
    export VKD3D_DISABLE_EXTENSIONS=VK_NV_raw_access_chains
fi

export LD_LIBRARY_PATH=/usr/local/libexec/eac-sysvinit/lib
exec "$launcher"
