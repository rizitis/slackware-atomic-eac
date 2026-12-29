#!/bin/bash
# ==============================================================================
# ImmutableSlack Builder v8.0 (Slackware -current, x86_64 or i686, FULL LOCAL EDITION)
# Profiles:
#   - desktop (default): ALL Slackware64 series (a, ap, d, e, f, k, kde, l, n, t, tcl, x, xap, xfce, y)
#   - minimal          : Lean CLI/Server
#   - eac              : the desktop for Fortnite: CachyOS's signed EAC kernel and
#                        systemd-boot (UEFI only, no GRUB), NVIDIA driver (eac/image.sh)
# Options:
#   - DEFAULT_USER (default: slackuser) - desktop profile only
#   - USER_PASS    (no default) - password of DEFAULT_USER, needed for desktop
#   - ROOT_PASS    (no default) - root password; at least one of ROOT_PASS,
#                  ROOT_AUTHORIZED_KEYS (with keys only, root has no password)
#   - CLEAN_ENV    (default: 1 - cleans previous work/output dirs automatically)
#   - ONLY_ROOT_IMG(default: 0 - if 1, builds only _.disk.image for fast A/B updates)
#   - SSH_ROOT_PASSWORD (default: no - if yes, root may log in over ssh with a password)
#   - ROOT_AUTHORIZED_KEYS (default: empty - public key file copied to /root/.ssh/authorized_keys)
#   - UPDATE_PUBKEY (default: empty - minisign public key for atomic-pull, a file
#                    or the key itself, put in /usr/share/slackware-atomic/update.pub;
#                    without it atomic-pull refuses to run on the image)
#   - custom_pkgs/users.sh (optional): groupadd/useradd lines from SBo READMEs,
#     run in the image chroot before the custom packages are installed
#   - FIRMWARE     (default: "rtl_nic bnx2 tigon amd-ucode" - minimal profile only:
#                  directories or files under /lib/firmware taken from the
#                  tree's kernel-firmware package; the desktop has all of it)
#   - TEST_EXTRA_USER (default: empty - for testing: an extra user added to the image,
#                      same password as USER_PASS, to check the user merge after an update)
# ==============================================================================
set -euo pipefail

# --- Configuration ---
# Settings shared by all the tools: slackware-atomic.conf at the top of the
# repository (copy slackware-atomic.conf.example and edit it once). Only
# the names below are read from it; a value given on the command line wins.
ATOMIC_CONF="$(cd "$(dirname "$0")/.." && pwd)/slackware-atomic.conf"
if [ -f "$ATOMIC_CONF" ]; then
    for _v in LOCAL_REPO ROOT_PASS SSH_ROOT_PASSWORD ROOT_AUTHORIZED_KEYS DEFAULT_USER USER_PASS UPDATE_PUBKEY FIRMWARE; do
        [ -n "${!_v+x}" ] && continue
        _val=$(. "$ATOMIC_CONF" > /dev/null 2>&1; [ -n "${!_v+x}" ] && printf 'x%s' "${!_v}") || true
        [ -n "$_val" ] && printf -v "$_v" '%s' "${_val#x}"
    done
    unset _v _val
fi
if [ -z "${LOCAL_REPO:-}" ]; then
    echo "ERROR: LOCAL_REPO is not set (your slackware64 or slackware directory, the one with PACKAGES.TXT)."
    echo "  Once: cp slackware-atomic.conf.example slackware-atomic.conf"
    echo "  at the top of the repository, and set LOCAL_REPO in it."
    exit 1
fi
PROFILE="${PROFILE:-desktop}"
# eac is the desktop with other kernel, boot and drivers:
EAC=no
if [ "$PROFILE" = eac ]; then
    EAC=yes
    PROFILE=desktop
fi
FIRMWARE="${FIRMWARE-rtl_nic bnx2 tigon amd-ucode}"
for fw in $FIRMWARE; do
    case "$fw" in
        /*|*..*|*[!A-Za-z0-9._/+-]*)
            echo "ERROR: FIRMWARE: '$fw' must be a path under /lib/firmware, like rtl_nic or i915"
            exit 1 ;;
    esac
done
WORK_DIR="${WORK_DIR:-$(pwd)/work_immutableslack}"
OUT_DIR="${OUT_DIR:-$(pwd)/output_immutableslack}"
CUSTOM_DIR="${CUSTOM_DIR:-$(pwd)/custom_pkgs}"
FILES_DIR="$(cd "$(dirname "$0")" && pwd)/files"
CLEAN_ENV="${CLEAN_ENV:-1}"
ONLY_ROOT_IMG="${ONLY_ROOT_IMG:-0}"
SSH_ROOT_PASSWORD="${SSH_ROOT_PASSWORD:-no}"
ROOT_AUTHORIZED_KEYS="${ROOT_AUTHORIZED_KEYS:-}"
TEST_EXTRA_USER="${TEST_EXTRA_USER:-}"

DEFAULT_USER="${DEFAULT_USER:-slackuser}"
USER_PASS="${USER_PASS:-}"
ROOT_PASS="${ROOT_PASS:-}"
# minisign public key for atomic-pull (empty: atomic-pull refuses to run):
UPDATE_PUBKEY="${UPDATE_PUBKEY:-}"
# Build time, in the image (/usr/share/slackware-atomic/build) and next to
# the root image (.build): atomic-pull takes only a newer build.
BUILD_EPOCH=$(date +%s)

for d in "$WORK_DIR" "$OUT_DIR"; do
    case "$d" in
        ""|/|/home|/root|/tmp|/usr|/var|/etc|/mnt|/opt)
            echo "ERROR: refusing to use '$d' as a work/output directory."
            exit 1
            ;;
    esac
done
# An update image should be built from scratch: CLEAN_ENV=0 installs new
# package versions next to the old ones (installpkg), and with a new
# kernel the initrd is made for the old one, so the slot does not boot.
if [ "$ONLY_ROOT_IMG" = "1" ] && [ "$CLEAN_ENV" != "1" ]; then
    echo "WARNING: ONLY_ROOT_IMG=1 with CLEAN_ENV=0. If the tree has new package"
    echo "  versions, they are installed next to the old ones, and with a new"
    echo "  kernel the update image will not boot. CLEAN_ENV=1 builds it from"
    echo "  scratch (give it its own OUT_DIR to keep the current output)."
    printf "Go on with CLEAN_ENV=0? [yes/no]: "
    read -r _ans || _ans=no
    [ "$_ans" = yes ] || { echo "Nothing done."; exit 1; }
fi
for f in rc.immutable slack-atomic atomic-update atomic-map.sh atomic-disk.sh atomic-boot.sh atomic-sdboot.sh slot-rollback atomic-install atomic-pull atomic-etc atomic-netinstall atomic-delta slack-atomic.cron atomic-pull.conf; do
    if [ ! -f "$FILES_DIR/$f" ]; then
        echo "ERROR: $FILES_DIR/$f not found."
        exit 1
    fi
done
# No default passwords: an image must not come with a password everyone
# knows (the desktop profile starts sshd, and password login is open).
if [ -z "$ROOT_PASS" ] && [ -z "$ROOT_AUTHORIZED_KEYS" ]; then
    echo "ERROR: set ROOT_PASS or ROOT_AUTHORIZED_KEYS (or both): the image has no default root password."
    echo "  Set it in slackware-atomic.conf, or on the command line."
    exit 1
fi
if [ "$PROFILE" = "desktop" ] && [ -z "$USER_PASS" ]; then
    echo "ERROR: set USER_PASS (password of $DEFAULT_USER, the desktop user): it has no default."
    echo "  Set it in slackware-atomic.conf, or on the command line."
    exit 1
fi
if [ -n "$ROOT_AUTHORIZED_KEYS" ] && [ ! -f "$ROOT_AUTHORIZED_KEYS" ]; then
    echo "ERROR: ROOT_AUTHORIZED_KEYS file not found: $ROOT_AUTHORIZED_KEYS"
    exit 1
fi
# UPDATE_PUBKEY: a minisign public key file, or the key itself (the
# second line of that file).
# (a key is base64, so it may hold "/" too; it never starts with one)
if [ -n "$UPDATE_PUBKEY" ] && [ ! -f "$UPDATE_PUBKEY" ] &&
   ! [[ "$UPDATE_PUBKEY" =~ ^[A-Za-z0-9+][A-Za-z0-9+/]{39,}={0,2}$ ]]; then
    echo "ERROR: UPDATE_PUBKEY is neither a file nor a minisign public key: $UPDATE_PUBKEY"
    exit 1
fi

# Partition sizes. Default slots: 30 GB (desktop), 2.5 GB (minimal).
# The full disk is two slots plus 10 GB (desktop) or 1 GB (minimal) for
# the EFI partition and /persist (grown later to the end of the disk).
if [ "$PROFILE" = "desktop" ]; then
    ROOT_PART_MB="${ROOT_PART_MB:-30720}"
    _EXTRA_MB=10240
else
    ROOT_PART_MB="${ROOT_PART_MB:-2560}"
    _EXTRA_MB=1024
fi
case "$ROOT_PART_MB" in
    ''|*[!0-9]*) echo "ERROR: ROOT_PART_MB must be a number of MB, not '$ROOT_PART_MB'."; exit 1 ;;
esac
# Slot B can be smaller, for a disk that will not get updates:
SLOT_B_MB="${SLOT_B_MB:-$ROOT_PART_MB}"
case "$SLOT_B_MB" in
    ''|*[!0-9]*) echo "ERROR: SLOT_B_MB must be a number of MB, not '$SLOT_B_MB'."; exit 1 ;;
esac
IMG_SIZE_MB="${IMG_SIZE_MB:-$((ROOT_PART_MB + SLOT_B_MB + _EXTRA_MB))}"
if [ $EAC = yes ]; then
    # the kernel and initrd of both slots are on it
    EFI_PART_MB="${EFI_PART_MB:-2048}"
fi
EFI_PART_MB="${EFI_PART_MB:-256}"
for _v in ROOT_PART_MB IMG_SIZE_MB EFI_PART_MB; do
    case "${!_v}" in
        ''|*[!0-9]*) echo "ERROR: $_v must be a number of MB, not '${!_v}'."; exit 1 ;;
    esac
done
if [ "$ONLY_ROOT_IMG" != "1" ] && [ "$IMG_SIZE_MB" -lt $((2 + EFI_PART_MB + ROOT_PART_MB + SLOT_B_MB + 512)) ]; then
    echo "ERROR: IMG_SIZE_MB ($IMG_SIZE_MB) is too small for slots of ${ROOT_PART_MB} and ${SLOT_B_MB} MB;"
    echo "  it needs at least $((2 + EFI_PART_MB + ROOT_PART_MB + SLOT_B_MB + 512)) (with 512 MB for /persist)."
    exit 1
fi

ROOTFS="$WORK_DIR/rootfs"
PKG_LIST_FILE="$WORK_DIR/selected_packages.txt"

if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: Please run this script as root (sudo)."
    exit 1
fi

# Host tools the build needs (everything else runs inside the image chroot):
MISSING_TOOLS=""
for t in python3 installpkg chroot du truncate mkfs.ext4 tune2fs e2label sha512sum \
         parted losetup mkfs.vfat mount umount sed awk; do
    PATH="$PATH:/sbin:/usr/sbin" command -v "$t" >/dev/null 2>&1 || MISSING_TOOLS="$MISSING_TOOLS $t"
done
if [ -n "$MISSING_TOOLS" ]; then
    echo "ERROR: missing on the host:$MISSING_TOOLS"
    exit 1
fi

if [ ! -f "$LOCAL_REPO/PACKAGES.TXT" ]; then
    echo "ERROR: Local repository index not found at $LOCAL_REPO/PACKAGES.TXT"
    exit 1
fi
# The tree's series directory: slackware64 (x86_64) or slackware (i686).
if grep -q '^PACKAGE LOCATION: *\./slackware64/' "$LOCAL_REPO/PACKAGES.TXT"; then
    SLACK_DIR=slackware64; LIBDIR=lib64
elif grep -q '^PACKAGE LOCATION: *\./slackware/' "$LOCAL_REPO/PACKAGES.TXT"; then
    SLACK_DIR=slackware; LIBDIR=lib
else
    echo "ERROR: $LOCAL_REPO/PACKAGES.TXT has no ./slackware64/ or ./slackware/ packages."
    exit 1
fi
export SLACK_DIR
if [ $EAC = yes ]; then
    [ "$SLACK_DIR" = slackware64 ] || { echo "ERROR: PROFILE=eac needs a slackware64 tree."; exit 1; }
    . "$(cd "$(dirname "$0")/.." && pwd)/eac/image.sh"
    eac_check
fi
EAC_PKGS="$(cd "$(dirname "$0")/.." && pwd)/eac/packages"
export EAC EAC_PKGS

echo "=================================================================="
if [ "$PROFILE" = "desktop" ]; then
    echo " ImmutableSlack v9.1 | Profile: $([ $EAC = yes ] && echo eac || echo $PROFILE) | User: $DEFAULT_USER"
else
    echo " ImmutableSlack v9.1 | Profile: $PROFILE"
fi
echo " Local Repo: $LOCAL_REPO ($SLACK_DIR)"
if [ "$ONLY_ROOT_IMG" = "1" ]; then
    echo " Slot image: ${ROOT_PART_MB}MB (must be the slot size of the system that gets it)"
    echo " Mode: ONLY_ROOT_IMG=1 (Fast A/B Update Image Only)"
else
    echo " Root Partitions: A ${ROOT_PART_MB}MB, B ${SLOT_B_MB}MB | Full Disk: ${IMG_SIZE_MB}MB"
fi
echo "=================================================================="

# --- Cleanup trap ---
LOOP_DEV=""
cleanup() {
    set +e
    umount -lf "$ROOTFS/boot/efi" "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/dev/pts" "$ROOTFS/dev" 2>/dev/null || true
    umount -lf "$WORK_DIR/mnt_root/boot/efi" "$WORK_DIR/mnt_root" "$WORK_DIR/mnt_efi" "$WORK_DIR/mnt_persist" 2>/dev/null || true
    if [ -n "$LOOP_DEV" ]; then
        losetup -d "$LOOP_DEV" 2>/dev/null || true
    fi
}
trap cleanup EXIT

# ==============================================================================
# [0/6] Clean Previous Build Environment
# ==============================================================================
if [ "$CLEAN_ENV" = "1" ]; then
    echo "=== [0/6] Cleaning previous build environment ==="
    umount -lf "$ROOTFS/boot/efi" "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/dev/pts" "$ROOTFS/dev" 2>/dev/null || true
    umount -lf "$WORK_DIR/mnt_root/boot/efi" "$WORK_DIR/mnt_root" "$WORK_DIR/mnt_efi" "$WORK_DIR/mnt_persist" 2>/dev/null || true
    for ld in $(losetup -j "$OUT_DIR/_.disk.full" 2>/dev/null | cut -d: -f1); do
        losetup -d "$ld" 2>/dev/null || true
    done
    rm -rf "$WORK_DIR" "$OUT_DIR"
fi

mkdir -p "$WORK_DIR" "$OUT_DIR" "$ROOTFS"

# ==============================================================================
# [1/6] Select Packages from Local Slackware64 Tree (100% Offline)
# ==============================================================================
echo "=== [1/6] Reading local package index ($PROFILE) ==="

if [ "$PROFILE" = "desktop" ]; then
    python3 - "$LOCAL_REPO/PACKAGES.TXT" "$PKG_LIST_FILE" << 'PYEOF'
import os
import sys

packages_txt = sys.argv[1]
out_file = sys.argv[2]

series = {
    "a",
    "ap",
    "d",
    "e",
    "f",
    "k",
    "kde",
    "l",
    "n",
    "t",
    "tcl",
    "x",
    "xap",
    "xfce",
    "y",
}
target_series = {os.environ["SLACK_DIR"] + "/" + x for x in series}

skip = {"lilo", "elilo", "slackpkg"}
# EAC image: only the packages of eac/packages
want = None
if os.environ.get("EAC") == "yes":
    with open(os.environ["EAC_PKGS"]) as f:
        want = {n for line in f for n in line.split("#", 1)[0].split()}
skipped = []
entries = []
found = set()
with open(packages_txt, "r", encoding="utf-8", errors="ignore") as f:
    cur_fn = None
    cur_loc = None
    for line in f:
        line = line.strip()
        if line.startswith("PACKAGE NAME:"):
            cur_fn = line.split(":", 1)[1].strip()
        elif line.startswith("PACKAGE LOCATION:"):
            cur_loc = line.split(":", 1)[1].strip().lstrip("./")
            if cur_fn and cur_loc in target_series:
                # Boot uses GRUB only: leave out lilo and elilo (the lilo
                # package also adds a geninitrd hook that runs lilo).
                # No slackpkg: the root is read-only and updates are whole
                # images; a failed upgradepkg could still write the package
                # database on the /var overlay, which then hides the one of
                # the next images.
                name = cur_fn.rsplit("-", 3)[0]
                if want is not None:
                    if name in want:
                        entries.append(f"{cur_loc}|{cur_fn}")
                        found.add(name)
                elif name in skip:
                    skipped.append(cur_fn)
                else:
                    entries.append(f"{cur_loc}|{cur_fn}")
            cur_fn = None
            cur_loc = None

if want is not None and want - found:
    print("ERROR: eac/packages: not in the tree (PACKAGES.TXT): " + " ".join(sorted(want - found)))
    sys.exit(1)

with open(out_file, "w") as out:
    for e in entries:
        out.write(e + "\n")

print(f"[100% FULL LOCAL] Selected {len(entries)} packages across series: " + ", ".join(sorted(s.split("/")[1] for s in target_series)) + ".")
if skipped:
    print(f"Left out ({len(skipped)}): " + " ".join(skipped))
PYEOF
else
    # Package names as in the tree (PACKAGES.TXT). The build stops if a
    # name is not found. Libraries were added by checking the image with
    # ldd (see the "missing libraries" audit below).
    MINIMAL_PKGS=(
        aaa_base aaa_glibc-solibs aaa_libraries aaa_terminfo acl acpid attr bash bin
        bzip2 coreutils cpio cpufrequtils cryptsetup dbus dcron devs dialog dracut
        diffutils dosfstools e2fsprogs elvis etc eudev file findutils gawk gettext
        glibc-zoneinfo gptfdisk grep grub gzip hdparm hostname hwdata infozip inotify-tools
        iproute2 iputils jfsutils kbd kernel-generic kmod less
        logrotate lvm2 mcelog mdadm mkinitrd mlocate nano ncurses net-tools network-scripts
        ntfs-3g openssl-solibs os-prober pam parted patch pciutils pcmciautils pkgtools
        procps-ng quota rpm2tgz sed shadow sharutils smartmontools
        sysfsutils sysklogd sysvinit sysvinit-functions sysvinit-scripts tar time
        tree usbutils util-linux which xfsprogs xz zlib zstd
        dmidecode lm_sensors lsof man-db man-pages mc screen sudo tmux vim
        gcc-gfortran perl python3
        brotli cyrus-sasl dbus-glib expat fribidi fuse3 glib2 gmp gnutls gpgme
        harfbuzz icu4c jansson json-c keyutils libaio libarchive libassuan libcap
        libcap-ng libedit libevent libffi libfido2 libgcrypt libgpg-error libidn2
        libmnl libndp libnetfilter_conntrack libnfnetlink nghttp2 nghttp3
        ngtcp2 libnl3 libnsl libpcap libpsl libseccomp libsigsegv libsodium
        libssh2 libtasn1 libtirpc libtraceevent libtracefs libunistring libusb
        libuv libxml2 libyaml lz4 lzo mpfr nettle npth p11-kit
        pcre pcre2 popt readline sqlite talloc tdb tevent utf8proc
        elogind libpwquality cracklib lzlib liburing inih userspace-rcu xxHash
        libcbor libnftnl libksba jemalloc lmdb libmaxminddb lua libnl libdaemon utempter
        avahi bind bluez ca-certificates curl dhcpcd ethtool gnupg2 ipset iptables
        iw nfs-utils nmap ntp openssh openssl
        openvpn rpcbind rsync samba tcp_wrappers traceroute wget wireless_tools wpa_supplicant
        wireless-regdb
    )
    python3 - "$LOCAL_REPO/PACKAGES.TXT" "$PKG_LIST_FILE" "${MINIMAL_PKGS[@]}" << 'PYEOF'
import os
import sys

packages_txt, out_file = sys.argv[1], sys.argv[2]
requested = set(sys.argv[3:])

pkg_index = {}
with open(packages_txt, "r", encoding="utf-8", errors="ignore") as f:
    cur_name, cur_loc = None, None
    for line in f:
        line = line.strip()
        if line.startswith("PACKAGE NAME:"):
            full_fn = line.split(":", 1)[1].strip()
            parts = full_fn.rsplit("-", 3)
            cur_name = parts[0] if len(parts) >= 4 else full_fn
        elif line.startswith("PACKAGE LOCATION:"):
            cur_loc = line.split(":", 1)[1].strip().lstrip("./")
            if cur_name and cur_loc:
                if cur_name not in pkg_index or cur_loc.startswith(os.environ["SLACK_DIR"] + "/"):
                    pkg_index[cur_name] = (cur_loc, full_fn)
            cur_name, cur_loc = None, None

unknown = sorted(n for n in requested if n not in pkg_index)
if unknown:
    print("ERROR: not in the tree (PACKAGES.TXT): " + " ".join(unknown))
    sys.exit(1)

with open(out_file, "w") as out:
    for name in sorted(requested):
        loc, fn = pkg_index[name]
        out.write(f"{loc}|{fn}\n")
PYEOF
fi

TOTAL_PKGS=$(wc -l < "$PKG_LIST_FILE")
COUNT=0
while IFS='|' read -r loc fn; do
    [ -z "$fn" ] && continue
    COUNT=$((COUNT + 1))
    subdir="${loc#$SLACK_DIR/}"
    local_pkg="$LOCAL_REPO/$subdir/$fn"
    if [ ! -f "$local_pkg" ]; then
        echo "  [WARN] Package not found locally: $local_pkg"
        continue
    fi
    pkg_base="${fn%.t?z}"
    if [ ! -f "$ROOTFS/var/log/packages/$pkg_base" ]; then
        printf "[%d/%d] Installing: %s/%s\n" "$COUNT" "$TOTAL_PKGS" "$subdir" "$fn"
        ROOT="$ROOTFS" /sbin/installpkg --terse "$local_pkg" >/dev/null
    fi
done < "$PKG_LIST_FILE"

# Firmware (minimal only; the desktop has all of kernel-firmware): only
# the parts named in FIRMWARE. makepkg keeps the
# package's symlinks in install/doinst.sh, so the ones inside the chosen
# parts are made here too.
if [ "$PROFILE" != "desktop" ] && [ -n "$FIRMWARE" ]; then
    shopt -s nullglob
    FW_PKGS=("$LOCAL_REPO"/a/kernel-firmware-*.t?z)
    shopt -u nullglob
    if [ ${#FW_PKGS[@]} -ne 1 ]; then
        echo "ERROR: expected one kernel-firmware package in $LOCAL_REPO/a, found ${#FW_PKGS[@]}."
        exit 1
    fi
    FW_TMP="$WORK_DIR/firmware"
    rm -rf "$FW_TMP"
    mkdir -p "$FW_TMP"
    FW_MEMBERS=()
    for fw in $FIRMWARE; do
        fw="${fw%/}"
        FW_MEMBERS+=("lib/firmware/$fw")
    done
    echo "Firmware from $(basename "${FW_PKGS[0]}"): $FIRMWARE"
    if ! tar -xf "${FW_PKGS[0]}" -C "$FW_TMP" install/doinst.sh "${FW_MEMBERS[@]}"; then
        echo "ERROR: FIRMWARE: not all of '$FIRMWARE' are in kernel-firmware."
        echo "       Names are relative to /lib/firmware, e.g. rtl_nic, i915, intel/ice"
        exit 1
    fi
    python3 - "$FW_TMP/install/doinst.sh" "$FW_TMP/links.sh" "${FW_MEMBERS[@]}" <<'PYEOF'
import os, re, sys
src, out, keep = sys.argv[1], sys.argv[2], sys.argv[3:]
pat = re.compile(r'^\( cd (\S+) ; (rm -rf|ln -sf) (\S+ )?(\S+) \)$')
def wanted(path):
    return any(path == k or path.startswith(k + "/") for k in keep)
# A link is made if it is inside a chosen part, or if it points into one
# (e.g. lib/firmware/1534-2-0x8.bin -> ti/audio/tas2783/1534-2-0x8.bin).
lines = []
targets = {}
with open(src) as f:
    for line in f:
        m = pat.match(line.rstrip("\n"))
        if not m:
            continue
        lines.append((line, m))
        if m.group(2) == "ln -sf":
            target = os.path.normpath(os.path.join(m.group(1), m.group(3).strip()))
            targets[m.group(1) + "/" + m.group(4)] = target
with open(out, "w") as o:
    for line, m in lines:
        link = m.group(1) + "/" + m.group(4)
        if wanted(link) or wanted(targets.get(link, "")):
            if not wanted(m.group(1)):
                o.write("mkdir -p " + m.group(1) + "\n")
            o.write(line)
PYEOF
    rm -rf "$FW_TMP/install"
    cp -a "$FW_TMP/lib" "$ROOTFS/"
    (cd "$ROOTFS" && sh "$FW_TMP/links.sh")
    echo "  $(du -sh "$FW_TMP/lib/firmware" | cut -f1), $(grep -c 'ln -sf' "$FW_TMP/links.sh" || true) symlinks"
    mkdir -p "$ROOTFS/usr/share/slackware-atomic"
    {
        echo "$(basename "${FW_PKGS[0]}")"
        for fw in $FIRMWARE; do echo "${fw%/}"; done
    } > "$ROOTFS/usr/share/slackware-atomic/firmware.txt"
    rm -rf "$FW_TMP"
fi

# The desktop user is made before users.sh, so that users.sh can add it
# to groups ("$DEFAULT_USER" is set for the script):
if [ "$PROFILE" = "desktop" ]; then
    chroot "$ROOTFS" /bin/bash -c "id '${DEFAULT_USER}' >/dev/null 2>&1 || useradd -m -G wheel,audio,video,plugdev,netdev -s /bin/bash '${DEFAULT_USER}'"
    chroot "$ROOTFS" /bin/bash -c "echo '${DEFAULT_USER}:${USER_PASS}' | chpasswd"
    if [ -n "$TEST_EXTRA_USER" ]; then
        chroot "$ROOTFS" /bin/bash -c "id '${TEST_EXTRA_USER}' >/dev/null 2>&1 || useradd -m -G audio,video,plugdev,netdev -s /bin/bash '${TEST_EXTRA_USER}'"
        chroot "$ROOTFS" /bin/bash -c "echo '${TEST_EXTRA_USER}:${USER_PASS}' | chpasswd"
    fi
fi

# Users and groups that custom packages need (from the SBo READMEs) must
# exist in the image before installpkg runs their doinst.sh. Write each
# line so it can run again (CLEAN_ENV=0 keeps the rootfs), for example:
#   grep -q '^foo:' /etc/group || groupadd -g 280 foo
#   usermod -aG foo "$DEFAULT_USER"
if [ -f "$CUSTOM_DIR/users.sh" ]; then
    echo "Running $CUSTOM_DIR/users.sh in the image..."
    install -m 0700 "$CUSTOM_DIR/users.sh" "$ROOTFS/tmp/immutableslack-users.sh"
    US_USER=""
    [ "$PROFILE" = "desktop" ] && US_USER="$DEFAULT_USER"
    if ! chroot "$ROOTFS" /usr/bin/env DEFAULT_USER="$US_USER" /bin/bash -e /tmp/immutableslack-users.sh; then
        rm -f "$ROOTFS/tmp/immutableslack-users.sh"
        echo "ERROR: $CUSTOM_DIR/users.sh failed."
        exit 1
    fi
    rm -f "$ROOTFS/tmp/immutableslack-users.sh"
fi

# Custom packages are installed inside the image chroot, not with ROOT=:
# installpkg runs doinst.sh with the host's tools and users, so
# "chown foo:foo" in a doinst.sh would use the host's /etc/passwd
# (fails, or gives the host's uid) instead of the user from users.sh.
if [ -d "$CUSTOM_DIR" ]; then
    shopt -s nullglob
    CPKGS=("$CUSTOM_DIR"/*.t?z)
    shopt -u nullglob
    if [ ${#CPKGS[@]} -gt 0 ]; then
        mount --bind /dev "$ROOTFS/dev"
        mount -t proc proc "$ROOTFS/proc"
        mount --bind /sys "$ROOTFS/sys"
        for cpkg in "${CPKGS[@]}"; do
            cname=$(basename "$cpkg")
            echo "Installing custom package: $cname"
            cp "$cpkg" "$ROOTFS/tmp/$cname"
            chroot "$ROOTFS" /sbin/installpkg --terse "/tmp/$cname"
            rm -f "$ROOTFS/tmp/$cname"
        done
        umount "$ROOTFS/sys" "$ROOTFS/proc" "$ROOTFS/dev"
    fi
fi

if [ $EAC = yes ]; then
    eac_install "$ROOTFS"
fi

# ==============================================================================
# [1.5/6] Post-Install Commands, Machine Identities & ldd Audit
# ==============================================================================
echo "=== [1.5/6] Running post-install commands & ldd audit ==="

# ------------------------------------------------------------------------------
# Post-install commands. installpkg with ROOT= runs each doinst.sh before
# the later packages are in the image, so its "chroot ." commands can fail
# (output to /dev/null). ca-certificates: no bundle at all. The Slackware
# installer runs such commands once, after all packages; same here, from a
# fixed list. The doinst.sh scripts are not run again: dbus and openssh
# would leave an empty rc.messagebus / rc.sshd.
# ------------------------------------------------------------------------------
echo "Running post-install commands..."
cat > "$ROOTFS/tmp/atomic-postinst.sh" <<'EOF'
PATH=/usr/sbin:/usr/bin:/sbin:/bin
run() { echo "  $*"; "$@" >/dev/null 2>&1 || echo "    (exit $?)"; }
have() { [ -x "$1" ]; }
in_group() { id -nG "$1" 2>/dev/null | tr ' ' '\n' | grep -qx "$2"; }
addgrp() { id "$1" >/dev/null 2>&1 || return 0; in_group "$1" "$2" || run usermod -a -G "$2" "$1"; }

have /sbin/ldconfig && run /sbin/ldconfig
have /usr/sbin/update-ca-certificates && run update-ca-certificates --fresh
have /usr/bin/glib-compile-schemas && [ -d /usr/share/glib-2.0/schemas ] && run glib-compile-schemas /usr/share/glib-2.0/schemas
if have /usr/bin/gio-querymodules; then
    for d in /usr/lib64/gio/modules /usr/lib64/gtk-4.0/4.0.0/media /usr/lib64/gtk-4.0/4.0.0/printbackends \
             /usr/lib/gio/modules /usr/lib/gtk-4.0/4.0.0/media /usr/lib/gtk-4.0/4.0.0/printbackends; do
        [ -d "$d" ] && run gio-querymodules "$d"
    done
fi
if have /usr/bin/update-gdk-pixbuf-loaders; then
    run update-gdk-pixbuf-loaders
elif have /usr/bin/gdk-pixbuf-query-loaders; then
    run gdk-pixbuf-query-loaders --update-cache
fi
have /usr/bin/update-gtk-immodules && run update-gtk-immodules
have /usr/bin/update-mime-database && [ -d /usr/share/mime ] && run update-mime-database /usr/share/mime
have /usr/bin/update-desktop-database && [ -d /usr/share/applications ] && run update-desktop-database /usr/share/applications
have /usr/bin/fc-cache && run fc-cache -f
if have /usr/bin/gtk-update-icon-cache; then
    for d in /usr/share/icons/*; do
        [ -d "$d" ] && run gtk-update-icon-cache -f -t "$d"
    done
fi
# file: /etc/file/magic.mgc
have /usr/bin/file && [ -d /etc/file/magic ] && ( cd /etc/file && run file --compile )
have /usr/bin/dot && run dot -c
if have /usr/bin/mktexlsr; then
    run mktexlsr
    if have /usr/bin/updmap-sys; then
        echo "  updmap-sys --syncwithtrees"
        printf 'y\n' | updmap-sys --syncwithtrees >/dev/null 2>&1 || echo "    (exit $?)"
        run updmap-sys
    fi
    have /usr/bin/fmtutil-sys && run fmtutil-sys --all
fi
have /usr/sbin/cups-genppdupdate && run cups-genppdupdate
if have /usr/sbin/postfix; then
    run postfix upgrade-configuration
    have /usr/bin/newaliases && run newaliases
fi
# Users (etc and pulseaudio doinst.sh):
if id sddm >/dev/null 2>&1; then
    [ "$(grep '^sddm:' /etc/passwd | cut -d: -f6)" = /var/lib/sddm ] || run usermod -d /var/lib/sddm sddm
    addgrp sddm video
fi
addgrp colord lp
if id pulse >/dev/null 2>&1; then
    addgrp pulse audio
    addgrp root audio
fi
exit 0
EOF
mount --bind /dev "$ROOTFS/dev"
mount -t proc proc "$ROOTFS/proc"
mount --bind /sys "$ROOTFS/sys"
chroot "$ROOTFS" /bin/sh /tmp/atomic-postinst.sh
umount "$ROOTFS/sys" "$ROOTFS/proc" "$ROOTFS/dev"
rm -f "$ROOTFS/tmp/atomic-postinst.sh"

# "chroot ." commands in the image's doinst.sh scripts that the list above
# does not know (a new Slackware package, or a changed one). Custom packages
# are skipped: they were installed inside the chroot, after all others.
CUSTOM_BASES=" "
shopt -s nullglob
for cpkg in "$CUSTOM_DIR"/*.t?z; do
    cb=$(basename "$cpkg"); CUSTOM_BASES+="${cb%.t?z} "
done
shopt -u nullglob
for s in "$ROOTFS"/var/lib/pkgtools/scripts/*; do
    [ -f "$s" ] || continue
    sname=$(basename "$s")
    case "$CUSTOM_BASES" in *" $sname "*) continue ;; esac
    while IFS= read -r line; do
        cmd=${line#*chroot . }; cmd=${cmd%% *}; cmd=${cmd##*/}
        line=${line#"${line%%[![:space:]]*}"}
        case "$cmd" in
            ldconfig|update-ca-certificates|glib-compile-schemas|gio-querymodules|\
            update-gdk-pixbuf-loaders|gdk-pixbuf-query-loaders|update-gtk-immodules|\
            update-mime-database|update-desktop-database|fc-cache|gtk-update-icon-cache|\
            file|dot|mktexlsr|updmap-sys|fmtutil-sys|cups-genppdupdate|postfix|newaliases|\
            usermod|rm|rndc-confgen|chown|dbus-uuidgen) ;;
            bash) case "$line" in *rc.sshd*) ;; *) echo "[WARN] unknown post-install command in $sname: $line" ;; esac ;;
            *) echo "[WARN] unknown post-install command in $sname: $line" ;;
        esac
    done < <(grep -E '^[^#]*chroot \. ' "$s" || true)
done

# Machine identities: made on first boot (rc.messagebus, rc.sshd / ssh-keygen),
# never in the image, or every machine written from it would share them.
rm -f "$ROOTFS/etc/machine-id" "$ROOTFS/var/lib/dbus/machine-id" "$ROOTFS/etc/rndc.key" "$ROOTFS"/etc/ssh/ssh_host_*

if [ ! -s "$ROOTFS/etc/ssl/certs/ca-certificates.crt" ]; then
    echo "ERROR: no /etc/ssl/certs/ca-certificates.crt in the image (https would not work)."
    exit 1
fi
echo "CA certificates: $(find "$ROOTFS/etc/ssl/certs" -maxdepth 1 -name '*.0' | wc -l)"

FINAL_MISSING=$(chroot "$ROOTFS" /bin/bash -c 'ldd /usr/bin/* /usr/sbin/* /usr/libexec/* 2>/dev/null | grep "=> not found" | awk "{print \$1}" | sort -u' || true)
if [ -n "$FINAL_MISSING" ]; then
    echo "[WARN] Remaining missing libraries (optional/3rd-party):"
    echo "$FINAL_MISSING"
else
    echo "[OK] 100% Clean! Zero missing shared libraries."
fi
if [ $EAC = yes ]; then
    eac_audit "$ROOTFS"
fi

# ==============================================================================
# [2/6] Immutable SysVinit (rc.S), OverlayFS & Persistent State (/persist)
# ==============================================================================
echo "=== [2/6] Configuring Immutable SysVinit (rc.S) & /persist ==="

echo "immutableslack" > "$ROOTFS/etc/HOSTNAME"
echo "127.0.0.1 localhost immutableslack" > "$ROOTFS/etc/hosts"

if [ -n "$ROOT_PASS" ]; then
    chroot "$ROOTFS" /bin/bash -c "echo 'root:${ROOT_PASS}' | chpasswd"
else
    # Key only: no password login for root.
    chroot "$ROOTFS" /usr/bin/passwd -l root >/dev/null
fi

if [ "$SSH_ROOT_PASSWORD" = "yes" ] && [ -f "$ROOTFS/etc/ssh/sshd_config" ]; then
    sed -i 's/^#*PermitRootLogin.*/PermitRootLogin yes/' "$ROOTFS/etc/ssh/sshd_config"
    sed -i 's/^#*PasswordAuthentication.*/PasswordAuthentication yes/' "$ROOTFS/etc/ssh/sshd_config"
fi

if [ -n "$ROOT_AUTHORIZED_KEYS" ]; then
    mkdir -p -m 0700 "$ROOTFS/root/.ssh"
    install -m 0600 "$ROOT_AUTHORIZED_KEYS" "$ROOTFS/root/.ssh/authorized_keys"
fi

# SSH host keys are made on first boot by rc.immutable, not here,
# so machines built from the same image do not share them.

mkdir -p "$ROOTFS/persist" "$ROOTFS/boot/efi" "$ROOTFS/opt"

# Packages built by the user go to /usr/local: Python does not look
# there by default (pkg-config does, via pkgconf's /etc/profile.d/pkgconfig.sh).
for sp in "$ROOTFS"/usr/$LIBDIR/python3.*/site-packages; do
    [ -d "$sp" ] || continue
    pyver=$(basename "$(dirname "$sp")")
    printf '%s\n' "/usr/local/$LIBDIR/$pyver/site-packages" "/usr/local/lib/$pyver/site-packages" > "$sp/usr-local.pth"
done

# No line for /: the same image runs from slot A or B, and fsck took
# the device from this line, so slot B checked slot A at every boot.
# rc.S checks the device mounted on / instead (see below).
# No lines for /persist and /boot/efi either: rc.immutable mounts them
# from the disk the system booted from (by label, mount -a could take
# the partition of another disk with the same label).
cat << 'EOF' > "$ROOTFS/etc/fstab"
proc                 /proc      proc     defaults                       0 0
sysfs                /sys       sysfs    defaults                       0 0
devpts               /dev/pts   devpts   gid=5,mode=620                 0 0
tmpfs                /dev/shm   tmpfs    defaults                       0 0
tmpfs                /tmp       tmpfs    defaults,mode=1777             0 0
EOF

# Fail the build if an rc script does not look like we expect.
expect_once() {
    local n
    n=$(grep -c -- "$2" "$1" || true)
    if [ "$n" != "1" ]; then
        echo "ERROR: expected exactly one match of '$2' in $1, found $n."
        exit 1
    fi
}

install -D -m 0755 "$FILES_DIR/rc.immutable" "$ROOTFS/usr/libexec/immutableslack/rc.immutable"
install -D -m 0755 "$FILES_DIR/atomic-update" "$ROOTFS/usr/sbin/atomic-update"
install -D -m 0644 "$FILES_DIR/atomic-map.sh" "$ROOTFS/usr/share/slackware-atomic/atomic-map.sh"
install -D -m 0644 "$FILES_DIR/atomic-disk.sh" "$ROOTFS/usr/share/slackware-atomic/atomic-disk.sh"
install -D -m 0644 "$FILES_DIR/atomic-boot.sh" "$ROOTFS/usr/share/slackware-atomic/atomic-boot.sh"
install -D -m 0644 "$FILES_DIR/atomic-sdboot.sh" "$ROOTFS/usr/share/slackware-atomic/atomic-sdboot.sh"
# One tool for the user, slack-atomic; what it runs is in
# /usr/libexec/slackware-atomic (atomic-update stays in /usr/sbin: the
# build host calls it over ssh).
install -D -m 0755 "$FILES_DIR/slack-atomic" "$ROOTFS/usr/sbin/slack-atomic"
for f in slot-rollback atomic-install atomic-pull atomic-etc atomic-netinstall atomic-delta; do
    install -D -m 0755 "$FILES_DIR/$f" "$ROOTFS/usr/libexec/slackware-atomic/$f"
done
install -D -m 0755 "$FILES_DIR/slack-atomic.cron" "$ROOTFS/etc/cron.daily/slack-atomic"
install -D -m 0644 "$FILES_DIR/atomic-pull.conf" "$ROOTFS/etc/atomic-pull.conf"
mkdir -p "$ROOTFS/usr/share/slackware-atomic"
echo "$BUILD_EPOCH" > "$ROOTFS/usr/share/slackware-atomic/build"
rm -f "$ROOTFS/usr/share/slackware-atomic/update.pub"
if [ -f "$UPDATE_PUBKEY" ]; then
    install -m 0644 "$UPDATE_PUBKEY" "$ROOTFS/usr/share/slackware-atomic/update.pub"
elif [ -n "$UPDATE_PUBKEY" ]; then
    printf 'untrusted comment: minisign public key\n%s\n' "$UPDATE_PUBKEY" \
        > "$ROOTFS/usr/share/slackware-atomic/update.pub"
    chmod 0644 "$ROOTFS/usr/share/slackware-atomic/update.pub"
fi

RC_S="$ROOTFS/etc/rc.d/rc.S"
RC_M="$ROOTFS/etc/rc.d/rc.M"
RC_6="$ROOTFS/etc/rc.d/rc.6"
RCI=/usr/libexec/immutableslack/rc.immutable

# rc.S: set up /persist and the overlays right after /proc and /sys:
# (each edit is skipped if already there, for CLEAN_ENV=0 rebuilds)
if ! grep -q "^$RCI start\$" "$RC_S"; then
expect_once "$RC_S" '^# The efivarfs filesystem is used for reading and writing EFI variables, such$'
sed -i "/^# The efivarfs filesystem is used for reading and writing EFI variables, such\$/i\\
# ImmutableSlack: mount /persist, /boot/efi and the /etc, /var overlays:\\
$RCI start\\
" "$RC_S"
fi
expect_once "$RC_S" "^$RCI start\$"

# rc.S: the root stays read-only, do not remount it read-write:
if ! grep -q '^ *: # ImmutableSlack: root stays read-only$' "$RC_S"; then
expect_once "$RC_S" '^ *echo "Remounting root device with read-write enabled."$'
sed -i '/^ *echo "Remounting root device with read-write enabled."$/{
s/echo "Remounting root device with read-write enabled."/echo "Root device stays read-only (ImmutableSlack)."/
n
s|^\( *\)/sbin/mount -w -v -o remount /$|\1: # ImmutableSlack: root stays read-only|
}' "$RC_S"
fi
expect_once "$RC_S" '^ *: # ImmutableSlack: root stays read-only$'

# rc.S: check the root device that is really mounted, not the fstab one:
if ! grep -q '^ *# ImmutableSlack: check the mounted root device$' "$RC_S"; then
expect_once "$RC_S" '^ */sbin/fsck $FORCEFSCK -C -a /$'
sed -i 's|^\( *\)/sbin/fsck $FORCEFSCK -C -a /$|\1# ImmutableSlack: check the mounted root device\
\1/sbin/fsck $FORCEFSCK -C -a $(/bin/findmnt -n -o SOURCE /)|' "$RC_S"
fi
expect_once "$RC_S" '^ */sbin/fsck $FORCEFSCK -C -a $(/bin/findmnt -n -o SOURCE /)$'

# /persist and /boot/efi have fsck pass 0 in fstab, so the rc.S
# "fsck -A" never touches them; rc.immutable checks /persist itself.
# (v4.0 used /etc/fastboot here, but something removes it on first boot.)
rm -f "$ROOTFS/etc/fastboot"

# rc.M: v4.0 called "rc.immutable boot-ok" here; remove its lines (and
# ours below, for CLEAN_ENV=0 rebuilds) if this
# rootfs was kept from an older build (CLEAN_ENV=0).
sed -i "\|^# ImmutableSlack: confirm this slot to GRUB:\$|d; \|^$RCI boot-ok\$|d" "$RC_M"
# rc.M: a new slot that GRUB was trying has started, make it the
# default (atomic-boot.sh), before rc.local:
sed -i "\|^# ImmutableSlack: a new slot GRUB was trying has started, make it the default:\$|d" "$RC_M"
expect_once "$RC_M" '^# Start the local setup procedure.$'
sed -i "/^# Start the local setup procedure.\$/i\\
# ImmutableSlack: a new slot GRUB was trying has started, make it the default:\\
$RCI boot-ok\\
" "$RC_M"
expect_once "$RC_M" "^$RCI boot-ok\$"

# rc.6: leave /persist read-only BEFORE "umount -a". After it, /persist
# is gone from the mount table but its filesystem stays open under the
# /etc overlay, so it was never closed cleanly.
sed -i "\|^ *$RCI stop\$|d" "$RC_6"
expect_once "$RC_6" '^ */bin/umount -v -a -t no,proc,sysfs,devtmpfs,fuse.gvfsd-fuse,tmpfs$'
sed -i "/^ *\/bin\/umount -v -a -t no,proc,sysfs,devtmpfs,fuse.gvfsd-fuse,tmpfs\$/i\\
  $RCI stop" "$RC_6"
expect_once "$RC_6" "^ *$RCI stop\$"

chmod +x "$ROOTFS/etc/rc.d/rc.sshd" 2>/dev/null || true
chmod +x "$ROOTFS/etc/rc.d/rc.messagebus" 2>/dev/null || true
chmod +x "$ROOTFS/etc/rc.d/rc.acpid" 2>/dev/null || true
chmod +x "$ROOTFS/etc/rc.d/rc.networkmanager" 2>/dev/null || true

if [ "$PROFILE" = "desktop" ]; then
    sed -i 's/^id:3:initdefault:/id:4:initdefault:/' "$ROOTFS/etc/inittab"
    if [ -f "$ROOTFS/etc/X11/xinit/xinitrc.xfce" ]; then
        cp "$ROOTFS/etc/X11/xinit/xinitrc.xfce" "$ROOTFS/etc/X11/xinit/xinitrc"
        chmod +x "$ROOTFS/etc/X11/xinit/xinitrc"
    fi
    mkdir -p "$ROOTFS/etc/sddm.conf.d"
    cat << 'EOF' > "$ROOTFS/etc/sddm.conf.d/immutableslack.conf"
[Users]
MaximumUid=60000
MinimumUid=1000
EOF
    if [ $EAC = yes ]; then
        eac_desktop "$ROOTFS"
    fi
else
    # No NetworkManager in the minimal profile: let rc.inet1 bring up
    # eth0 with DHCP (change it on the system for a static address; the
    # change stays in the /etc overlay).
    RC_INET1_CONF="$ROOTFS/etc/rc.d/rc.inet1.conf"
    if ! grep -q '^USE_DHCP\[0\]="yes"$' "$RC_INET1_CONF"; then
        expect_once "$RC_INET1_CONF" '^USE_DHCP\[0\]=""$'
        sed -i 's/^USE_DHCP\[0\]=""$/USE_DHCP[0]="yes"/' "$RC_INET1_CONF"
    fi
    expect_once "$RC_INET1_CONF" '^USE_DHCP\[0\]="yes"$'
fi


KVERS=($(ls "$ROOTFS/lib/modules"))
if [ ${#KVERS[@]} -ne 1 ]; then
    echo "ERROR: expected one kernel in /lib/modules of the image, found: ${KVERS[*]:-none}"
    exit 1
fi
KVER=${KVERS[0]}
echo "Generating initrd.gz for kernel $KVER..."
# dracut needs /proc, /sys and /dev in the chroot; they are unmounted
# again before the rootfs is copied into the image.
mount --bind /dev "$ROOTFS/dev"
mount -t proc proc "$ROOTFS/proc"
mount --bind /sys "$ROOTFS/sys"
# dracut, not hostonly: all disk drivers (USB, NVMe, SATA, SD, ...), so
# the disk boots on any machine. rd.fsck=0 on the GRUB line: rc.S checks
# the root, as before.
if [ $EAC = yes ]; then
    eac_initrd "$ROOTFS"
elif ! chroot "$ROOTFS" /usr/bin/dracut --force --no-hostonly --kver "$KVER" --omit "plymouth dmsquash-live" /boot/initrd.gz; then
    echo "ERROR: dracut failed. Is dracut in the image (MINIMAL_PKGS)?"
    exit 1
fi
umount "$ROOTFS/sys" "$ROOTFS/proc" "$ROOTFS/dev"

. "$FILES_DIR/atomic-boot.sh"
. "$FILES_DIR/atomic-sdboot.sh"
if [ $EAC = yes ]; then
    echo "Boot: CachyOS's systemd-boot, no GRUB"
else
# GRUB comes from the tree (installed in the image), not from the host:
if ! chroot "$ROOTFS" /bin/sh -c 'PATH=/usr/sbin:/usr/bin:/sbin:/bin; command -v grub-mkimage && command -v grub-editenv' >/dev/null \
   || ! ls -d "$ROOTFS"/usr/lib*/grub/x86_64-efi >/dev/null 2>&1 \
   || ! ls -d "$ROOTFS"/usr/lib*/grub/i386-pc >/dev/null 2>&1; then
    echo "ERROR: grub (x86_64-efi, i386-pc) is not installed in the image. Check the grub package in LOCAL_REPO."
    exit 1
fi

# GRUB in two stages (atomic-boot.sh): stage 2 and its menu in the
# image (/boot/grub-slot), stage 1 files for the disk in
# /usr/share/slackware-atomic/stage1. Made with the tree's GRUB.
ab_build "$ROOTFS" "ImmutableSlack ($PROFILE)" || { echo "ERROR: making the GRUB images failed."; exit 1; }
echo "GRUB (stage 1 and 2): $(cat "$ROOTFS/usr/share/slackware-atomic/stage1/grub-version")"
fi

# The machine identities must still be absent (see the post-install step):
for f in etc/machine-id var/lib/dbus/machine-id etc/rndc.key; do
    if [ -e "$ROOTFS/$f" ] || [ -L "$ROOTFS/$f" ]; then
        echo "ERROR: /$f is in the image; it must be made on each machine."
        exit 1
    fi
done
if compgen -G "$ROOTFS/etc/ssh/ssh_host_*" >/dev/null; then
    echo "ERROR: SSH host keys are in the image; they must be made on each machine."
    exit 1
fi

# ==============================================================================
# [3/6] Create Root Filesystem Image (_.disk.image)
# ==============================================================================
echo "=== [3/6] Creating Read-Only RootFS Image ==="

ACTUAL_MB=$(du -sm "$ROOTFS" | awk '{print $1}')
echo "Actual rootfs size: ${ACTUAL_MB} MB (Partition limit: ${ROOT_PART_MB} MB)"

if [ "$ACTUAL_MB" -ge "$ROOT_PART_MB" ]; then
    echo "ERROR: ROOTFS (${ACTUAL_MB}MB) exceeds ROOT_PART_MB (${ROOT_PART_MB}MB)."
    exit 1
fi

ROOT_IMG="$OUT_DIR/_.disk.image"
rm -f "$ROOT_IMG" "$ROOT_IMG.sha256" "$ROOT_IMG.sha512"
truncate -s "${ROOT_PART_MB}M" "$ROOT_IMG"
# Neutral label: the slot label (A or B) is set when the image is written
# to a slot, so a half-written slot never carries a valid slot label.
mkfs.ext4 -F -L SLACK_ROOT_NEW "$ROOT_IMG" >/dev/null

mkdir -p "$WORK_DIR/mnt_root"
mount -o loop "$ROOT_IMG" "$WORK_DIR/mnt_root"
cp -a "$ROOTFS/." "$WORK_DIR/mnt_root/"
sync
umount "$WORK_DIR/mnt_root"

if ! tune2fs -O read-only "$ROOT_IMG" >/dev/null; then
    echo "ERROR: could not set the read-only feature on $ROOT_IMG."
    exit 1
fi

echo "Computing checksum of _.disk.image..."
( cd "$OUT_DIR" && sha512sum _.disk.image > _.disk.image.sha512 )
SUM_FILE="$ROOT_IMG.sha512"
if [ "$SLACK_DIR" = slackware ]; then
    # i686: sha512 is slow on a 32-bit CPU (about half the speed of
    # sha256), and atomic-update reads the whole slot back with it.
    # atomic-send-update uses the .sha256 when it is there.
    ( cd "$OUT_DIR" && sha256sum _.disk.image > _.disk.image.sha256 )
    SUM_FILE="$ROOT_IMG.sha256"
fi
echo "$BUILD_EPOCH" > "$ROOT_IMG.build"

if [ "$ONLY_ROOT_IMG" = "1" ]; then
    echo "=== [6/6] COMPLETED SUCCESSFULLY (ONLY_ROOT_IMG=1)! ==="
    ls -lh "$OUT_DIR/"
    echo ""
    echo "Deploy this update image to a running ImmutableSlack system"
    echo "(from the top of the repository, as your user): ./atomic send"
    exit 0
fi

# ==============================================================================
# [4/6] Assemble Full A/B Partitioned Disk Image (_.disk.full)
# ==============================================================================
echo "=== [4/6] Creating Full A/B Disk Image (BIOS boot + EFI + Root A + Root B + Persist) ==="

FULL_IMG="$OUT_DIR/_.disk.full"
rm -f "$FULL_IMG" "$FULL_IMG.sha512"
truncate -s "${IMG_SIZE_MB}M" "$FULL_IMG"

# 1-2 MiB: BIOS boot partition (number 5) for GRUB i386-pc. It is made
# last so that partitions 1-4 keep their numbers, and partition 4 stays
# the last one on the disk (it can still be grown, as ./atomic usb does).
P1_END=$((2 + EFI_PART_MB))
P2_END=$((P1_END + ROOT_PART_MB))
P3_END=$((P2_END + SLOT_B_MB))

parted -s "$FULL_IMG" mklabel gpt
parted -s "$FULL_IMG" mkpart primary fat32 2MiB "${P1_END}MiB"
parted -s "$FULL_IMG" set 1 esp on
parted -s "$FULL_IMG" mkpart primary ext4 "${P1_END}MiB" "${P2_END}MiB"
parted -s "$FULL_IMG" mkpart primary ext4 "${P2_END}MiB" "${P3_END}MiB"
parted -s "$FULL_IMG" mkpart primary ext4 "${P3_END}MiB" 100%
parted -s "$FULL_IMG" mkpart primary 1MiB 2MiB
parted -s "$FULL_IMG" set 5 bios_grub on
# GPT partition names never change when an image is written into a slot,
# atomic-update uses them to find the target partition:
parted -s "$FULL_IMG" name 1 EFI
parted -s "$FULL_IMG" name 2 SLACK_ROOT_A
parted -s "$FULL_IMG" name 3 SLACK_ROOT_B
parted -s "$FULL_IMG" name 4 SLACK_PERSIST
parted -s "$FULL_IMG" name 5 BIOS

LOOP_DEV=$(losetup --find --show --partscan "$FULL_IMG")
sleep 1

mkfs.vfat -F32 -n EFI "${LOOP_DEV}p1" >/dev/null
dd if="$ROOT_IMG" of="${LOOP_DEV}p2" bs=4M status=none
e2label "${LOOP_DEV}p2" SLACK_ROOT_A
mkfs.ext4 -F -L SLACK_ROOT_B "${LOOP_DEV}p3" >/dev/null
mkfs.ext4 -F -L SLACK_PERSIST "${LOOP_DEV}p4" >/dev/null

# ==============================================================================
# [5/6] Install GRUB Bootloader (UEFI and BIOS) with A/B Boot Slots & grubenv
# ==============================================================================
mkdir -p "$WORK_DIR/mnt_efi"
mount "${LOOP_DEV}p1" "$WORK_DIR/mnt_efi"
if [ $EAC = yes ]; then
echo "=== [5/6] Installing systemd-boot (UEFI) with A/B Boot Slots ==="
sb_new_esp "$ROOTFS" "$WORK_DIR/mnt_efi" ||
    { echo "ERROR: installing systemd-boot failed."; exit 1; }
find "$WORK_DIR/mnt_efi" -type f -printf '  %P (%s bytes)\n'
else
echo "=== [5/6] Installing GRUB (UEFI and BIOS) with A/B Boot Slots ==="
# GRUB stage 1 (UEFI and BIOS) and a new grubenv (saved_entry=0), from
# the files ab_build made above. Stage 2 is in the slot.
ab_install_stage1 "$ROOTFS/usr/share/slackware-atomic/stage1" "$WORK_DIR/mnt_efi" "$LOOP_DEV" "${LOOP_DEV}p5" ||
    { echo "ERROR: installing GRUB stage 1 failed."; exit 1; }
echo "GRUB stage 1 on the disk image: $(cat "$WORK_DIR/mnt_efi/EFI/BOOT/grub/stage1.done")"
fi
sync
umount "$WORK_DIR/mnt_efi"

losetup -d "$LOOP_DEV"
LOOP_DEV=""

# The sum of the whole disk image: atomic-publish-update --disk checks it,
# so what is published is what was built (not changed since, e.g. by
# qemu-boot keep).
echo "Computing the sha512 sum of _.disk.full..."
( cd "$OUT_DIR" && sha512sum _.disk.full > _.disk.full.sha512 )

# ==============================================================================
# [6/6] Summary
# ==============================================================================
echo "=== [6/6] COMPLETED SUCCESSFULLY! ==="
ls -lh "$OUT_DIR/"
echo ""
[ "$PROFILE" = "desktop" ] && echo "User: ${DEFAULT_USER}"
echo "To boot it in QEMU:"
echo "  ./atomic test   (from the top of the repository, as your user)"
