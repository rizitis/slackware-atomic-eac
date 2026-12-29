# image.sh: the EAC parts of the ImmutableSlack image (PROFILE=eac).
# Sourced by ImmutableSlack/immutableslack.sh, runs as root.
#
#   eac_check           before the build: everything is here and fits
#   eac_install ROOTFS  kernel, NVIDIA driver, anti-cheat service, tools
#   eac_desktop ROOTFS  Xfce on Wayland, started without a login
#   eac_initrd ROOTFS   the initrd, once everything else is in the image
#
# Uses from the builder: FILES_DIR, WORK_DIR, DEFAULT_USER.

EAC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EAC_STAGING="$EAC_DIR/eac-boot/staging"

eac_die() { echo "ERROR: $*"; exit 1; }

# Exactly one signature, from CachyOS: with a second one (sbctl) Easy
# Anti-Cheat refuses the file.
eac_signed() {
    local n
    sbverify --cert "$EAC_CA" "$1" >/dev/null 2>&1 || eac_die "$1 is not signed by the CachyOS EAC CA."
    n=$(sbverify --list "$1" 2>/dev/null | grep -c '^signature' || true)
    [ "$n" -eq 1 ] || eac_die "$1 has $n signatures, it must have exactly one."
}

eac_check() {
    local runs rels t p
    for t in sbverify modinfo cmp; do
        PATH="$PATH:/sbin:/usr/sbin" command -v $t >/dev/null || eac_die "$t not found on the host (sbverify: package sbsigntools)."
    done
    [ -f "$EAC_STAGING/EAC-STAGING-INFO" ] || eac_die "$EAC_STAGING is not ready: ./atomic build fetches it (eac/eac-boot/fetch-cachyos-eac)."
    rels=("$EAC_STAGING"/usr/lib/modules/*-cachyos-eac)
    [ ${#rels[@]} -eq 1 ] && [ -d "${rels[0]}" ] || eac_die "expected one kernel in $EAC_STAGING/usr/lib/modules."
    EAC_MODDIR=${rels[0]}
    EAC_KREL=${EAC_MODDIR##*/}
    EAC_CA="$EAC_STAGING/usr/share/cachyos-eac/cachyos-eac-ca.crt"
    EAC_SDBOOT="$EAC_STAGING/usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed"
    for t in "$EAC_MODDIR/vmlinuz" "$EAC_SDBOOT" "$EAC_CA" "$EAC_MODDIR/extramodules/nvidia.ko.zst"; do
        [ -f "$t" ] || eac_die "$t not found: fetch the CachyOS files again."
    done
    eac_signed "$EAC_MODDIR/vmlinuz"
    eac_signed "$EAC_SDBOOT"
    # rc.M runs DKMS at boot; with headers it would build unsigned modules
    [ ! -e "$EAC_MODDIR/build/include" ] || eac_die "$EAC_MODDIR has kernel headers."

    runs=("$EAC_DIR"/nvidia/NVIDIA-Linux-x86_64-*.run)
    [ ${#runs[@]} -eq 1 ] && [ -f "${runs[0]}" ] || eac_die "expected one NVIDIA-Linux-x86_64-VERSION.run in eac/nvidia/."
    EAC_RUN=${runs[0]}
    EAC_NV=${EAC_RUN##*-x86_64-}
    EAC_NV=${EAC_NV%.run}
    t=$(modinfo -F version "$EAC_MODDIR/extramodules/nvidia.ko.zst")
    [ "$t" = "$EAC_NV" ] || eac_die "CachyOS's NVIDIA modules are for driver $t, eac/nvidia/ has $EAC_NV. They must be the same."
    for p in sbctl sbsigntools; do
        compgen -G "$CUSTOM_DIR/$p-*.t?z" >/dev/null || eac_die "no $p package in $CUSTOM_DIR."
    done
    # Without it the system refuses every update from the server:
    compgen -G "$CUSTOM_DIR/minisign-*.t?z" >/dev/null || eac_die "no minisign package in $CUSTOM_DIR."
    echo "EAC kernel $EAC_KREL and its boot manager: signed by CachyOS, one signature each"
    echo "NVIDIA driver and modules: $EAC_NV"
}

# The adapter's programs belong to the image: /usr/local is on /persist
# and is filled only once, so they would never be updated there.
# (Epic's own service stays in /usr/local/bin.)
eac_put() {
    sed 's|/usr/local/libexec/eac-sysvinit|/usr/libexec/eac-sysvinit|g' "$2" > "$3" || return 1
    chmod "$1" "$3"
    chown root:root "$3"
}

eac_install() {
    local r=$1 x f
    echo "=== EAC: kernel $EAC_KREL"
    rm -rf "$r/lib/modules/$EAC_KREL"
    mkdir -p "$r/lib/modules" "$r/boot/eac"
    cp -dR --preserve=mode,timestamps "$EAC_MODDIR" "$r/lib/modules/$EAC_KREL"
    chown -R root:root "$r/lib/modules/$EAC_KREL"
    rm -f "$r/lib/modules/$EAC_KREL/build" "$r/lib/modules/$EAC_KREL/source"
    chroot "$r" /sbin/depmod "$EAC_KREL"
    install -m 0644 "$EAC_MODDIR/vmlinuz" "$r/boot/eac/vmlinuz"
    install -m 0644 "$EAC_SDBOOT" "$r/boot/eac/systemd-bootx64.efi"
    cmp "$EAC_MODDIR/vmlinuz" "$r/boot/eac/vmlinuz" && cmp "$EAC_SDBOOT" "$r/boot/eac/systemd-bootx64.efi" ||
        eac_die "copying the kernel into the image failed."
    install -D -m 0644 "$EAC_CA" "$r/usr/share/cachyos-eac/cachyos-eac-ca.crt"
    install -D -m 0644 "$EAC_STAGING/usr/share/cachyos-eac/cachyos-eac-ca.der" "$r/usr/share/cachyos-eac/cachyos-eac-ca.der"
    install -D -m 0644 "$EAC_STAGING/var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der" "$r/var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der"

    echo "=== EAC: NVIDIA $EAC_NV (programs and libraries; the modules are CachyOS's)"
    x="$r/tmp/nvidia"
    rm -rf "$x"
    sh "$EAC_RUN" --extract-only --target "$x" >/dev/null || eac_die "unpacking $EAC_RUN failed."
    mount --bind /dev "$r/dev"
    mount -t proc proc "$r/proc"
    mount --bind /sys "$r/sys"
    if ! chroot "$r" /bin/sh -c 'cd /tmp/nvidia && ./nvidia-installer --silent --no-kernel-modules \
            --no-dkms --no-x-check --no-nouveau-check --no-check-for-alternate-installs --no-runlevel-check \
            --no-install-libglvnd --no-install-compat32-libs --no-rebuild-initramfs --no-systemd \
            --no-distro-scripts --no-backup --skip-depmod --log-file-name=/tmp/nvidia-installer.log'; then
        tail -n 40 "$r/tmp/nvidia-installer.log" 2>/dev/null || true
        eac_die "the NVIDIA installer failed."
    fi
    umount "$r/sys" "$r/proc" "$r/dev"
    # The open modules need the GSP firmware of the same version:
    if ! compgen -G "$r/lib/firmware/nvidia/$EAC_NV/gsp_*.bin" >/dev/null; then
        mkdir -p "$r/lib/firmware/nvidia/$EAC_NV"
        cp "$x"/firmware/gsp_*.bin "$r/lib/firmware/nvidia/$EAC_NV/" || eac_die "no GSP firmware in the NVIDIA package."
    fi
    rm -rf "$x" "$r/tmp/nvidia-installer.log"
    for f in usr/lib64/libnvidia-glcore.so.$EAC_NV usr/bin/nvidia-smi usr/bin/nvidia-modprobe; do
        [ -e "$r/$f" ] || eac_die "/$f is not in the image after the NVIDIA installer."
    done
    mkdir -p "$r/etc/modprobe.d"
    cat > "$r/etc/modprobe.d/slackware-eac.conf" << 'CONF'
# NVIDIA's own driver, not the kernel's (without an NVIDIA card nothing
# of this is loaded)
blacklist nouveau
blacklist nova_core
blacklist nova_drm
options nvidia_drm modeset=1
CONF

    echo "=== EAC: anti-cheat service (eac-sysvinit), eac-check, eac-setup, Fortnite launcher"
    f="$r/usr/libexec/eac-sysvinit"
    mkdir -p "$f/bin" "$f/lib" "$r/etc/default" "$r/var/lib/eac-sysvinit" "$r/usr/lib/systemd/system" "$r/usr/share/applications"
    [ -e "$r/lib64/libelogind.so.0" ] || eac_die "no /lib64/libelogind.so.0 in the image."
    eac_put 0755 "$EAC_DIR/eac-sysvinit/eac-activate" "$f/eac-activate"
    eac_put 0755 "$EAC_DIR/eac-sysvinit/systemctl" "$f/bin/systemctl"
    eac_put 0755 "$EAC_DIR/eac-sysvinit/systemd-run" "$f/bin/systemd-run"
    ln -sfn /lib64/libelogind.so.0 "$f/lib/libsystemd.so.0"
    eac_put 0755 "$EAC_DIR/eac-sysvinit/rc.eac" "$r/etc/rc.d/rc.eac"
    eac_put 0644 "$EAC_DIR/eac-sysvinit/easyanticheat_eos.conf" "$r/etc/default/easyanticheat_eos"
    : > "$r/var/lib/eac-sysvinit/enabled"
    eac_put 0755 "$EAC_DIR/eac-check-image" "$r/usr/sbin/eac-check"
    eac_put 0755 "$EAC_DIR/eac-setup" "$r/usr/sbin/eac-setup"
    eac_put 0755 "$EAC_DIR/fortnite.sh" "$r/usr/bin/fortnite"
    cat > "$r/usr/share/applications/fortnite.desktop" << 'DESK'
[Desktop Entry]
Type=Application
Name=Fortnite
Comment=Epic Games Launcher
Exec=/usr/bin/fortnite
Icon=applications-games
Categories=Game;
DESK
    # Proton keeps many files open:
    mkdir -p "$r/etc/security/limits.d"
    echo "$DEFAULT_USER hard nofile 524288" > "$r/etc/security/limits.d/90-fortnite.conf"

    if ! grep -q 'rc.eac start' "$r/etc/rc.d/rc.local" 2>/dev/null; then
        [ -f "$r/etc/rc.d/rc.local" ] || printf '#!/bin/sh\n' > "$r/etc/rc.d/rc.local"
        cat >> "$r/etc/rc.d/rc.local" << 'RC'

# Easy Anti-Cheat service, for Fortnite:
if [ -x /etc/rc.d/rc.eac -a -f /var/lib/eac-sysvinit/enabled ]; then
  /etc/rc.d/rc.eac start
fi
RC
    fi
    chmod 0755 "$r/etc/rc.d/rc.local"

    # The mark of an EAC image (atomic-sdboot.sh, sb_image):
    mkdir -p "$r/usr/share/slackware-atomic"
    printf 'KERNEL_RELEASE=%s\nNVIDIA_VERSION=%s\n' "$EAC_KREL" "$EAC_NV" > "$r/usr/share/slackware-atomic/eac"
}

# eac/packages may miss something: list every program,
# library and plugin that misses a library, with the package it comes from.
eac_audit() {
    local r=$1 out="$WORK_DIR/eac-missing-libraries.txt" f l p
    echo "EAC: looking for programs and libraries that miss a library (a few minutes)..."
    chroot "$r" /bin/bash -c 'find /usr/lib64 /lib64 /usr/libexec /usr/bin /usr/sbin /bin /sbin -type f \( -name "*.so" -o -name "*.so.*" -o -path "/usr/libexec/*" -o -path "*bin/*" \) -print0 2>/dev/null |
        xargs -0 -r -n 100 ldd 2>/dev/null |
        awk "/^\// { f = \$1; sub(/:\$/, \"\", f) } /=> not found/ { print \$1, f }" | sort -u' > "$out" || true
    if [ -s "$out" ]; then
        echo "[WARN] missing libraries (library: a file that needs it, its package):"
        awk '!seen[$1]++' "$out" | while read -r l f; do
            p=$(grep -lx -- "${f#/}" "$r"/var/log/packages/* 2>/dev/null | head -n 1 || true)
            echo "  $l: $f  (${p##*/})"
        done
        cp "$out" "$OUT_DIR/"
    else
        echo "[OK] no program, library or plugin misses a library."
    fi
    # Programs that the session or D-Bus starts by itself
    for f in "$r"/etc/xdg/autostart/*.desktop "$r"/usr/share/dbus-1/services/*.service "$r"/usr/share/dbus-1/system-services/*.service; do
        [ -f "$f" ] || continue
        p=$(sed -n 's/^\(Try\)\{0,1\}Exec=//p' "$f" | sed 's/^"//; s/[" ].*//' | sort -u)
        # ... and what they call by full path, if they are scripts
        for l in $p; do
            if [ -f "$r$l" ] && head -c 2 "$r$l" | grep -aq '^#!'; then
                p="$p $(grep -av '^ *#' "$r$l" | grep -aoE '/usr/s?bin/[A-Za-z0-9._+-]+' | sort -u | tr '\n' ' ' || true)"
            fi
        done
        for l in $p; do
            chroot "$r" /bin/sh -c 'PATH=/usr/sbin:/usr/bin:/sbin:/bin; command -v "$1"' sh "$l" >/dev/null ||
                echo "[WARN] ${f#"$r"} starts $l, which is not in the image"
        done
    done
}

# The desktop starts by itself, without a password: init runs eac-desktop
# in place of rc.4 (the login manager, SDDM, needs Qt).
eac_desktop() {
    local r=$1 f
    [ -x "$r/usr/bin/labwc" ] || eac_die "no labwc in the image."
    grep -q -- '--wayland' "$r/usr/bin/startxfce4" || eac_die "startxfce4 of the image has no --wayland."
    grep -qs 'pam_elogind' "$r/etc/pam.d/login" "$r/etc/pam.d/system-auth" "$r/etc/pam.d/postlogin" ||
        eac_die "/etc/pam.d/login has no pam_elogind: the desktop could not use the screen."
    install -m 0755 "$EAC_DIR/eac-desktop" "$r/usr/libexec/eac-desktop"
    grep -q '^x1:4:respawn:' "$r/etc/inittab" || eac_die "/etc/inittab has no x1 line for runlevel 4."
    sed -i "s|^x1:4:respawn:.*|x1:4:respawn:/usr/libexec/eac-desktop $DEFAULT_USER|" "$r/etc/inittab"
    printf '%s\n' '# The desktop, on the terminal that eac-desktop logs in:' \
        '[ "$(tty)" = /dev/tty7 ] && exec /usr/libexec/eac-desktop' > "$r/etc/profile.d/zz-eac-desktop.sh"
    chmod 0755 "$r/etc/profile.d/zz-eac-desktop.sh"
    # startxfce4 reads the keyboard layout from here; without it, it is "en",
    # which does not exist
    [ -e "$r/etc/vconsole.conf" ] || echo 'XKBLAYOUT=us' > "$r/etc/vconsole.conf"
    # Xfce has no cursor theme by default; GTK programs that bring their own
    # GTK 3 (Epic's launcher) then stop with "Failed to load cursor theme"
    f="$r/etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml"
    [ -d "$r/usr/share/icons/Adwaita/cursors" ] || eac_die "no Adwaita cursors in the image."
    [ -f "$f" ] || eac_die "no xsettings.xml in the image."
    sed -i -e '/name="CursorThemeName"/s|value="[^"]*"|value="Adwaita"|' -e '/name="CursorThemeSize"/s|value="[^"]*"|value="24"|' "$f"
    grep -q 'name="CursorThemeName".*value="Adwaita"' "$f" || eac_die "xsettings.xml has no CursorThemeName."
    # On Wayland the network icon needs --indicator
    f="$r/etc/xdg/autostart/nm-applet.desktop"
    [ -f "$f" ] || eac_die "no nm-applet.desktop in the image."
    sed -i 's|^Exec=nm-applet *$|Exec=nm-applet --indicator|' "$f"
    grep -q '^Exec=.*--indicator' "$f" || eac_die "nm-applet.desktop has another Exec line: $(grep '^Exec' "$f")"
}

eac_initrd() {
    local r=$1 m=$1/usr/lib/dracut/modules.d/90slackslot n
    [ -d "$r/usr/lib/dracut/modules.d" ] || eac_die "no dracut in the image."
    mkdir -p "$m"
    install -m 0755 "$FILES_DIR"/dracut/90slackslot/*.sh "$m/"
    chroot "$r" /usr/bin/dracut --force --no-hostonly --no-uefi --kver "$EAC_KREL" --add slackslot \
        --omit "plymouth dmsquash-live" /boot/eac/initrd || eac_die "dracut failed."
    [ "$(od -An -tx1 -N2 "$r/boot/eac/initrd" | tr -d ' \n')" != 4d5a ] || eac_die "dracut made an EFI program, not an initrd."
    n=$(chroot "$r" /usr/bin/lsinitrd /boot/eac/initrd 2>/dev/null | grep -c 'slackslot' || true)
    [ "$n" -ge 2 ] || eac_die "the initrd has no slackslot hooks: the system could not find its root."
    chmod 0644 "$r/boot/eac/initrd"
    echo "EAC initrd: $(( $(stat -c %s "$r/boot/eac/initrd") / 1024 / 1024 )) MB"
}
