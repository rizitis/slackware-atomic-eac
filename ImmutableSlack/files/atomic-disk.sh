# atomic-disk.sh: the disk the running system booted from.
# Sourced by rc.immutable, rc.nano, atomic-update, atomic-pull,
# atomic-etc, slot-rollback and atomic-install.
#
# The labels and GPT names (EFI, SLACK_ROOT_A, SLACK_ROOT_B,
# SLACK_PERSIST, NANO_CFG) are the same on every disk made from these
# images, so another disk with them (a USB stick, a second install) must
# never be taken. These functions look only at the disk that holds the
# mounted root. They use /proc, /sys and blkid -p (no udev), so they
# also work early in rc.S. Run as root (blkid -p reads the device).

# ad_root_part: the partition mounted on / (e.g. sda2). Fails if / is
# not on a disk partition (NanoSlack in RAM).
ad_root_part() {
  local mm p
  mm=$(awk '$5 == "/" { m = $3 } END { print m }' /proc/self/mountinfo)
  [ -n "$mm" ] && [ -e "/sys/dev/block/$mm/partition" ] || return 1
  p=$(readlink -f "/sys/dev/block/$mm") || return 1
  echo "${p##*/}"
}

# ad_disk: the disk that holds the mounted root (e.g. sda, nvme0n1).
ad_disk() {
  local p
  p=$(ad_root_part) || return 1
  p=$(readlink -f "/sys/class/block/$p") || return 1
  p=${p%/*}
  echo "${p##*/}"
}

# ad_name DEV: the GPT name of the partition DEV (e.g. SLACK_ROOT_A).
ad_name() {
  blkid -p -s PART_ENTRY_NAME -o value "$1" 2> /dev/null
}

# ad_part NAME: the partition with the GPT name NAME on the boot disk
# (e.g. /dev/sda4). Fails if there is none, or more than one.
ad_part() {
  local disk d found n=0
  disk=$(ad_disk) || return 1
  for d in /sys/block/"$disk"/"$disk"*; do
    [ -e "$d/partition" ] || continue
    if [ "$(ad_name "/dev/${d##*/}")" = "$1" ]; then
      found=/dev/${d##*/}
      n=$((n + 1))
    fi
  done
  [ $n -eq 1 ] || return 1
  echo "$found"
}

# ad_slot: the running slot, A or B, from the GPT name of the root
# partition (not from the kernel command line, which older grub.cfg
# files write as root=LABEL=, newer ones as root=PARTUUID=).
ad_slot() {
  local p
  p=$(ad_root_part) || return 1
  case "$(ad_name "/dev/$p")" in
    SLACK_ROOT_A) echo A ;;
    SLACK_ROOT_B) echo B ;;
    *) return 1 ;;
  esac
}
