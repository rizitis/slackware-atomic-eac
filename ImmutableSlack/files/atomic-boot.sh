# atomic-boot.sh: GRUB in two stages, and the boot counter.
# Sourced by the builders (ab_build, ab_install_stage1), atomic-update,
# atomic-install, nano-install (ab_install_stage1), slot-rollback, and
# rc.immutable / rc.nano (ab_boot_ok).
#
# Stage 1 is on the EFI partition (BOOTX64.EFI, BOOTIA32.EFI) and in the
# BIOS boot partition (core.img, with boot.img in the MBR), and reads
# EFI/BOOT/grub/stage1.cfg. It is written once and never by an update.
# It reads grubenv, picks the slot, and starts the GRUB inside that slot
# (stage 2, /boot/grub-slot), from the disk it was itself read from.
# Stage 2 and its grub.cfg come with each image, so a new image brings
# its own GRUB and menu, checked by the image sum like the rest.
#
# grubenv (EFI/BOOT/grub/grubenv):
#   saved_entry  0 or 1, the slot that works (A or B)
#   try_entry    a new slot to try; GRUB counts try_count down 3, 2, 1
#                and then goes back to saved_entry (try_failed is set)
#   ab_boot_ok   at the end of a boot: makes the running slot the
#                default if it was the one tried
#
# Needs bash. Stage 1 expects partition 1 = EFI, 2 = slot A, 3 = slot B,
# and the BIOS boot partition at sector 2048 (1 MiB), as all the disks
# made by these tools have it.

AB_ENV_REL=EFI/BOOT/grub/grubenv
AB_BIOS_START=2048
AB_TRIES=3

# ---------------------------------------------------------------- build

# ab_le N COUNT: N as COUNT bytes, little endian
ab_le() {
  local n=$1 c=$2 i
  for ((i = 0; i < c; i++)); do
    printf "\\$(printf %03o $(( (n >> (8 * i)) & 255 )))"
  done
}

# ab_mkimage ROOTFS FORMAT OUT PREFIX CFG MODULES...: grub-mkimage of
# the tree, in the image chroot. OUT and CFG are paths in the chroot.
ab_mkimage() {
  local root=$1 fmt=$2 out=$3 prefix=$4 cfg=$5
  shift 5
  chroot "$root" /usr/bin/grub-mkimage -O "$fmt" -o "$out" -p "$prefix" -c "$cfg" "$@"
}

# ab_build ROOTFS TITLE: make stage 2 in ROOTFS/boot/grub-slot and the
# stage 1 files in ROOTFS/usr/share/slackware-atomic/stage1, with the
# GRUB of the tree. Run before the root image is made.
ab_build() {
  local root=$1 title=$2 lib s n tmp=/tmp/atomic-boot.$$ sectors
  local slot=/boot/grub-slot st1=/usr/share/slackware-atomic/stage1
  local mods="part_gpt part_msdos fat ext2 normal configfile linux regexp probe loadenv echo test sleep halt reboot gzio"
  local mods_efi="$mods chain all_video" mods_pc="$mods biosdisk linux16"
  local ia32=no
  lib=$(ls -d "$root"/usr/lib*/grub 2> /dev/null | head -n 1)
  [ -d "$lib/x86_64-efi" ] && [ -d "$lib/i386-pc" ] || { echo "atomic-boot: no grub x86_64-efi and i386-pc in $root" >&2; return 1; }
  # 32-bit UEFI only for an i686 image (no /lib64), as before:
  [ -d "$lib/i386-efi" ] && [ ! -d "$root/lib64" ] && ia32=yes
  rm -rf "$root$slot" "$root$st1" "$root$tmp"
  mkdir -p "$root$slot" "$root$st1" "$root$tmp"

  # Stage 2: one GRUB per slot, so it knows which slot it is in. These
  # few lines run before normal mode (no if, no functions).
  for s in A B; do
    n=2; [ $s = B ] && n=3
    cat > "$root$tmp/s2$s.cfg" << EOF
regexp --set=1:bootdisk '^([^,]+),' "\$root"
set slotpart=gpt$n
set slot=$s
export bootdisk slotpart slot
normal (\$bootdisk,\$slotpart)$slot/grub.cfg
EOF
    ab_mkimage "$root" x86_64-efi $slot/grub$s.efi $slot $tmp/s2$s.cfg $mods_efi || return 1
    ab_mkimage "$root" i386-pc $tmp/core$s.img $slot $tmp/s2$s.cfg $mods_pc || return 1
    cat "$lib/i386-pc/lnxboot.img" "$root$tmp/core$s.img" > "$root$slot/grub$s.lnx"
    if [ $ia32 = yes ]; then
      ab_mkimage "$root" i386-efi $slot/grub$s-ia32.efi $slot $tmp/s2$s.cfg $mods_efi || return 1
    fi
  done
  sed "s|@TITLE@|$title|g" > "$root$slot/grub.cfg" << 'EOF'
# Stage 2 of GRUB, inside the slot (see atomic-boot.sh). grubA or grubB
# set bootdisk, slotpart and slot, then read this file. It comes with
# the image, so a new image brings its own menu.
set timeout=10
set default=0
if [ "$slot" = A ]; then set otherpart=gpt3; set other=B; else set otherpart=gpt2; set other=A; fi
if [ "$grub_platform" = efi ]; then
  if [ "$grub_cpu" = i386 ]; then set otherimg=grub$other-ia32.efi; else set otherimg=grub$other.efi; fi
else
  set otherimg=grub$other.lnx
fi
probe --part-uuid --set=slotuuid ($bootdisk,$slotpart)
export bootdisk slotpart slot slotuuid otherpart other otherimg

menuentry "@TITLE@ - Slot $slot" {
    linux ($bootdisk,$slotpart)/boot/vmlinuz-generic root=PARTUUID=$slotuuid ro rd.fsck=0 panic=10
    initrd ($bootdisk,$slotpart)/boot/initrd.gz
}

menuentry "@TITLE@ - Slot $other (the other slot)" {
    if [ -f ($bootdisk,$otherpart)/boot/grub-slot/$otherimg ]; then
        if [ "$grub_platform" = efi ]; then
            chainloader ($bootdisk,$otherpart)/boot/grub-slot/$otherimg
        else
            linux16 ($bootdisk,$otherpart)/boot/grub-slot/$otherimg
        fi
    else
        # an image made before stage 2: its kernel directly
        probe --part-uuid --set=otheruuid ($bootdisk,$otherpart)
        linux ($bootdisk,$otherpart)/boot/vmlinuz-generic root=PARTUUID=$otheruuid ro rd.fsck=0 panic=10
        initrd ($bootdisk,$otherpart)/boot/initrd.gz
    fi
    boot
}
EOF

  # Stage 1. The prefix is a directory that does not exist, so GRUB
  # never loads modules of another version from the EFI partition.
  cat > "$root$tmp/s1.cfg" << 'EOF'
set bootdev=$root
export bootdev
normal ($root)/EFI/BOOT/grub/stage1.cfg
EOF
  ab_mkimage "$root" x86_64-efi $st1/BOOTX64.EFI /EFI/BOOT/stage1 $tmp/s1.cfg $mods_efi || return 1
  if [ $ia32 = yes ]; then
    ab_mkimage "$root" i386-efi $st1/BOOTIA32.EFI /EFI/BOOT/stage1 $tmp/s1.cfg $mods_efi || return 1
  fi
  ab_mkimage "$root" i386-pc $st1/core.img "(,gpt1)/EFI/BOOT/stage1" $tmp/s1.cfg $mods_pc || return 1

  # BIOS: what grub-bios-setup does, for a BIOS boot partition at
  # sector AB_BIOS_START. core.img: the sectors after its first one
  # (blocklist at the end of that sector). boot.img: where core.img is,
  # and the boot drive check for hard disks off.
  sectors=$(( ($(stat -c %s "$root$st1/core.img") + 511) / 512 ))
  [ $sectors -le 2048 ] || { echo "atomic-boot: core.img is $sectors sectors, more than 1 MiB" >&2; return 1; }
  { ab_le $((AB_BIOS_START + 1)) 8; ab_le $((sectors - 1)) 2; } |
    dd of="$root$st1/core.img" bs=1 seek=$((0x200 - 12)) conv=notrunc status=none
  head -c 440 "$lib/i386-pc/boot.img" > "$root$st1/mbr.bin"
  ab_le $AB_BIOS_START 8 | dd of="$root$st1/mbr.bin" bs=1 seek=$((0x5c)) conv=notrunc status=none
  printf '\220\220' | dd of="$root$st1/mbr.bin" bs=1 seek=$((0x66)) conv=notrunc status=none

  cat > "$root$st1/stage1.cfg" << 'EOF'
# Stage 1 of GRUB, on the EFI partition (see atomic-boot.sh in the
# image). Written once, never by an update. Picks the slot from grubenv
# and starts the GRUB inside it, from the disk this file was read from.
regexp --set=1:disk '^([^,]+),' "$bootdev"
set env=($disk,gpt1)/EFI/BOOT/grub/grubenv
set saved_entry=0
load_env --file $env saved_entry try_entry try_count try_failed
set slot=$saved_entry
if [ -n "$try_entry" ]; then
  if   [ "$try_count" = 3 ]; then set try_count=2; set slot=$try_entry
  elif [ "$try_count" = 2 ]; then set try_count=1; set slot=$try_entry
  elif [ "$try_count" = 1 ]; then set try_count=0; set slot=$try_entry
  else set try_failed=$try_entry; set try_entry=; set try_count=
  fi
  save_env --file $env try_entry try_count try_failed
fi
set default=$slot
if [ "$slot" = 1 ]; then set fallback=0; else set fallback=1; fi
set timeout=0
if [ "$grub_platform" = efi ]; then
  if [ "$grub_cpu" = i386 ]; then set sfx=-ia32.efi; else set sfx=.efi; fi
else
  set sfx=.lnx
fi
export disk sfx

menuentry "Slot A" {
    if [ -f ($disk,gpt2)/boot/grub-slot/grubA$sfx ]; then
        if [ "$grub_platform" = efi ]; then
            chainloader ($disk,gpt2)/boot/grub-slot/grubA$sfx
        else
            linux16 ($disk,gpt2)/boot/grub-slot/grubA$sfx
        fi
    else
        # an image made before stage 2: its kernel directly
        probe --part-uuid --set=u ($disk,gpt2)
        linux ($disk,gpt2)/boot/vmlinuz-generic root=PARTUUID=$u ro rd.fsck=0 panic=10
        initrd ($disk,gpt2)/boot/initrd.gz
    fi
    boot
}

menuentry "Slot B" {
    if [ -f ($disk,gpt3)/boot/grub-slot/grubB$sfx ]; then
        if [ "$grub_platform" = efi ]; then
            chainloader ($disk,gpt3)/boot/grub-slot/grubB$sfx
        else
            linux16 ($disk,gpt3)/boot/grub-slot/grubB$sfx
        fi
    else
        probe --part-uuid --set=u ($disk,gpt3)
        linux ($disk,gpt3)/boot/vmlinuz-generic root=PARTUUID=$u ro rd.fsck=0 panic=10
        initrd ($disk,gpt3)/boot/initrd.gz
    fi
    boot
}
EOF
  sed -n 's/^grub_version=//p' "$lib/x86_64-efi/modinfo.sh" | tr -d '"' > "$root$st1/grub-version"
  rm -rf "$root$tmp"
}

# -------------------------------------------------------------- install

# ab_env_new FILE: a new grubenv with saved_entry=0
ab_env_new() {
  local n
  printf '# GRUB Environment Block\nsaved_entry=0\n' > "$1"
  n=$(stat -c %s "$1")
  printf '%*s' $((1024 - n)) '' | tr ' ' '#' >> "$1"
}

# ab_has_stage1 ESPDIR: is stage 1 on this disk, all of it? stage1.done
# is written last by ab_install_stage1. Without it, the tools write only
# saved_entry, which old and new GRUB both read.
ab_has_stage1() {
  [ -f "$1/EFI/BOOT/grub/stage1.done" ]
}

# ab_bios_ok BIOSDEV CORE: the BIOS boot partition starts where boot.img
# looks for core.img, and core.img fits.
ab_bios_ok() {
  local p=${1##*/} start size
  start=$(cat /sys/class/block/$p/start 2> /dev/null)
  size=$(cat /sys/class/block/$p/size 2> /dev/null)
  if [ "$start" != $AB_BIOS_START ]; then
    echo "atomic-boot: $1 starts at sector ${start:-?}, not $AB_BIOS_START" >&2
    return 1
  fi
  if [ $(( ($(stat -c %s "$2") + 511) / 512 )) -gt "${size:-0}" ]; then
    echo "atomic-boot: core.img does not fit in $1" >&2
    return 1
  fi
}

# ab_install_stage1 SRC ESPDIR DISK BIOSDEV: write stage 1 from SRC (a
# stage1 directory of an image) to the EFI partition mounted on ESPDIR,
# the BIOS boot partition BIOSDEV and the MBR of DISK. Not atomic: the
# new files go next to the old ones and are renamed, BOOTX64.EFI last
# of the EFI files; then core.img, then the MBR code (the partition
# table and disk signature are kept), then stage1.done. An existing
# grubenv is kept.
ab_install_stage1() {
  local src=$1 esp=$2 disk=$3 bios=$4 f
  for f in stage1.cfg BOOTX64.EFI core.img mbr.bin; do
    [ -f "$src/$f" ] || { echo "atomic-boot: $src/$f not found" >&2; return 1; }
  done
  ab_bios_ok "$bios" "$src/core.img" || return 1
  mkdir -p "$esp/EFI/BOOT/grub" || return 1
  [ -f "$esp/$AB_ENV_REL" ] || ab_env_new "$esp/$AB_ENV_REL" || return 1
  cp "$src/stage1.cfg" "$esp/EFI/BOOT/grub/stage1.cfg.new" && sync &&
    mv -f "$esp/EFI/BOOT/grub/stage1.cfg.new" "$esp/EFI/BOOT/grub/stage1.cfg" || return 1
  for f in BOOTIA32.EFI BOOTX64.EFI; do
    [ -f "$src/$f" ] || continue
    cp "$src/$f" "$esp/EFI/BOOT/$f.new" && sync && mv -f "$esp/EFI/BOOT/$f.new" "$esp/EFI/BOOT/$f" || return 1
  done
  sync
  dd if="$src/core.img" of="$bios" bs=512 conv=fsync status=none || return 1
  dd if="$src/mbr.bin" of="$disk" bs=1 count=3 conv=notrunc,fsync status=none || return 1
  dd if="$src/mbr.bin" of="$disk" bs=1 skip=$((0x5a)) seek=$((0x5a)) count=$((440 - 0x5a)) conv=notrunc,fsync status=none || return 1
  sync
  cat "$src/grub-version" > "$esp/EFI/BOOT/grub/stage1.done" 2> /dev/null || : > "$esp/EFI/BOOT/grub/stage1.done"
  sync
}

# --------------------------------------------------------------- runtime

ab_name() { [ "$1" = 0 ] && echo A || echo B ; }

ab_log() {
  echo "atomic: $*"
  logger -t atomic "$*" 2> /dev/null
}

# ab_get ENV VAR: a value from grubenv
ab_get() {
  grub-editenv "$1" list | sed -n "s/^$2=//p"
}

# ab_boot_ok: called from rc.M at the end of a boot from disk. If GRUB
# was trying a new slot and that slot runs, it becomes the default; if
# another slot runs, the try is over (and logged).
ab_boot_ok() {
  local env=/boot/efi/$AB_ENV_REL cur try failed
  mountpoint -q /boot/efi && [ -f "$env" ] && ab_has_stage1 /boot/efi || return 0
  case "$(ad_slot)" in
    A) cur=0 ;;
    B) cur=1 ;;
    *) return 0 ;;
  esac
  failed=$(ab_get "$env" try_failed)
  if [ -n "$failed" ]; then
    grub-editenv "$env" set try_failed=
    ab_log "slot $(ab_name $failed) did not start in $AB_TRIES tries, GRUB went back to slot $(ab_name $cur)"
  fi
  try=$(ab_get "$env" try_entry)
  [ -n "$try" ] || return 0
  if [ "$try" = "$cur" ]; then
    grub-editenv "$env" set saved_entry=$cur try_entry= try_count=
    ab_log "slot $(ab_name $cur) started, it is now the default"
  else
    grub-editenv "$env" set try_entry= try_count=
    ab_log "slot $(ab_name $try) was tried but slot $(ab_name $cur) runs, slot $(ab_name $cur) stays the default"
  fi
  sync
}
