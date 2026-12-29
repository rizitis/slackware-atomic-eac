# atomic-sdboot.sh: boot of the EAC image, with systemd-boot, no GRUB.
# Sourced by the builder, atomic-update, atomic-install, slot-rollback
# and rc.immutable. The other images keep atomic-boot.sh (GRUB).
#
# Easy Anti-Cheat wants firmware -> CachyOS's signed systemd-boot ->
# CachyOS's signed kernel, so the kernel is on the EFI partition:
#
#   EFI/BOOT/BOOTX64.EFI               systemd-boot (the name every
#                                      firmware starts by itself, so the
#                                      disk needs no firmware entry)
#   EFI/slackware-eac/A/vmlinuz,initrd copies of /boot/eac of slot A
#   EFI/slackware-eac/B/vmlinuz,initrd the same of slot B
#   loader/loader.conf
#   loader/entries/slackatomic-a.conf  slot A works
#   loader/entries/slackatomic-b+3.conf  slot B is new, 3 tries left
#
# systemd-boot counts the tries in the file name (+3, +2-1, +1-2, +0-3)
# and puts an entry with +0 last. Of the others it starts the one with
# the highest "version", which here is only a number that says which slot
# is wanted: sb_wanted. rc.immutable boot-ok takes the counter off once
# the slot has started.
#
# The entries are the same on every disk: root=slackslot:A is found by
# the initrd (dracut module 90slackslot) on the disk systemd-boot was
# started from. Needs bash.

SB_DIR=EFI/slackware-eac
SB_TRIES=3
SB_SRC=boot/eac
SB_MARK=usr/share/slackware-atomic/eac
# The options Easy Anti-Cheat checks for (as in eac/eac-boot), after ours:
SB_OPTIONS="ro rd.fsck=0 panic=10 lockdown=integrity lsm=landlock,lockdown,yama,integrity,bpf iommu.passthrough=0 intel_iommu=on module.sig_enforce=1 sysctl.kernel.kexec_load_disabled=1"

# sb_image ROOT: is the image under ROOT ("" for the running one) an EAC image?
sb_image() { [ -f "$1/$SB_MARK" ]; }

sb_other() { [ "$1" = A ] && echo B || echo A; }

# sb_files ESP SLOT: the entry files of a slot, one per line
sb_files() {
  local f base="$1/loader/entries/slackatomic-${2,,}"
  for f in "$base.conf" "$base"+*.conf; do
    [ -f "$f" ] && echo "$f"
  done
  return 0
}

# sb_file ESP SLOT: its entry file (the highest version, if a stop in the
# middle of sb_write left two)
sb_file() {
  local f v best='' bv=-1
  while read -r f; do
    [ -n "$f" ] || continue
    v=$(sb_version "$f")
    if [ "$v" -gt "$bv" ]; then best=$f; bv=$v; fi
  done <<< "$(sb_files "$1" "$2")"
  [ -n "$best" ] && echo "$best"
}

sb_version() {
  local v
  v=$(sed -n 's/^version[[:space:]]*\([0-9][0-9]*\)[[:space:]]*$/\1/p' "$1" | head -n 1)
  echo "${v:-0}"
}

# sb_tries FILE: the tries left, empty if there is no counter
sb_tries() {
  local n=${1##*/}
  n=${n%.conf}
  case "$n" in
    *+*) n=${n##*+}; echo "${n%%-*}" ;;
  esac
}

# sb_state ESP SLOT: none, good, bad (no tries left), or a number (tries left)
sb_state() {
  local f t
  f=$(sb_file "$1" "$2") || { echo none; return 0; }
  t=$(sb_tries "$f")
  case "$t" in
    '') echo good ;;
    0) echo bad ;;
    *) echo "$t" ;;
  esac
}

# sb_wanted ESP: the slot systemd-boot starts next (A or B)
sb_wanted() {
  local s f v best='' bv=-1
  for s in A B; do
    case "$(sb_state "$1" $s)" in none|bad) continue ;; esac
    f=$(sb_file "$1" $s)
    v=$(sb_version "$f")
    if [ "$v" -ge "$bv" ]; then best=$s; bv=$v; fi
  done
  # both out of tries: systemd-boot takes the higher version all the same
  if [ -z "$best" ]; then
    for s in A B; do
      f=$(sb_file "$1" $s) || continue
      v=$(sb_version "$f")
      if [ "$v" -ge "$bv" ]; then best=$s; bv=$v; fi
    done
  fi
  [ -n "$best" ] && echo "$best"
}

# sb_next_version ESP: one more than any entry has
sb_next_version() {
  local s f v n=0
  for s in A B; do
    while read -r f; do
      [ -n "$f" ] || continue
      v=$(sb_version "$f")
      [ "$v" -gt $n ] && n=$v
    done <<< "$(sb_files "$1" $s)"
  done
  echo $((n + 1))
}

# sb_write ESP SLOT TRIES BUILD: write the entry of SLOT so that it is
# the wanted one. TRIES empty: no counter. The new file is complete
# before it takes its name, and only then the old one goes.
sb_write() {
  local esp=$1 slot=$2 tries=$3 build=$4 name old f v when=''
  name=slackatomic-${slot,,}${tries:++$tries}.conf
  v=$(sb_next_version "$esp")
  [ -n "$build" ] && when=" ($(date -d @"$build" '+%F %H:%M'))"
  mkdir -p "$esp/loader/entries" "$esp/$SB_DIR" || return 1
  cat > "$esp/$SB_DIR/entry.new" << ENTRY || return 1
title      Slackware EAC - Slot $slot$when
sort-key   slackware-eac
version    $v
linux      /$SB_DIR/$slot/vmlinuz
initrd     /$SB_DIR/$slot/initrd
options    root=slackslot:$slot $SB_OPTIONS
ENTRY
  sync
  old=$(sb_files "$esp" "$slot")
  mv -f "$esp/$SB_DIR/entry.new" "$esp/loader/entries/$name" || return 1
  sync
  while read -r f; do
    [ -n "$f" ] && [ "${f##*/}" != "$name" ] && rm -f "$f"
  done <<< "$old"
  sync
}

# sb_remove ESP SLOT: systemd-boot does not see the slot any more
sb_remove() {
  local f
  while read -r f; do
    [ -n "$f" ] && { rm -f "$f" || return 1; }
  done <<< "$(sb_files "$1" "$2")"
  sync
}

# sb_same ROOT ESP SLOT: are the slot's boot files those of the image?
sb_same() {
  cmp -s "$1/$SB_SRC/vmlinuz" "$2/$SB_DIR/$3/vmlinuz" &&
    cmp -s "$1/$SB_SRC/initrd" "$2/$SB_DIR/$3/initrd"
}

# sb_copy ROOT ESP SLOT: the kernel and initrd of the image under ROOT to
# the EFI partition, read back and compared.
sb_copy() {
  local src=$1/$SB_SRC esp=$2 dir=$2/$SB_DIR/$3 f need free
  for f in vmlinuz initrd; do
    [ -s "$src/$f" ] || { echo "atomic-sdboot: $src/$f not found" >&2; return 1; }
  done
  rm -f "$dir/vmlinuz" "$dir/initrd" "$dir/vmlinuz.new" "$dir/initrd.new"
  need=$(( ($(stat -c %s "$src/vmlinuz") + $(stat -c %s "$src/initrd")) / 1024 + 1024 ))
  free=$(df -Pk "$esp" | awk 'NR == 2 { print $4 }')
  [ "$free" -ge "$need" ] || { echo "atomic-sdboot: $esp has $free KB free, $need KB are needed" >&2; return 1; }
  mkdir -p "$dir" || return 1
  for f in vmlinuz initrd; do
    cp "$src/$f" "$dir/$f.new" || return 1
  done
  sync
  # read them from the disk, not from memory:
  echo 1 > /proc/sys/vm/drop_caches 2> /dev/null || :
  for f in vmlinuz initrd; do
    cmp -s "$src/$f" "$dir/$f.new" || { echo "atomic-sdboot: $dir/$f.new differs from the image" >&2; return 1; }
    mv -f "$dir/$f.new" "$dir/$f" || return 1
  done
  sync
}

# sb_new_esp ROOT ESP: a new EFI partition for the image in slot A
sb_new_esp() {
  local src=$1/$SB_SRC esp=$2
  [ -s "$src/systemd-bootx64.efi" ] || { echo "atomic-sdboot: $src/systemd-bootx64.efi not found" >&2; return 1; }
  mkdir -p "$esp/EFI/BOOT" "$esp/loader/entries" || return 1
  sb_copy "$1" "$esp" A || return 1
  printf 'timeout 5\neditor no\nauto-entries no\n' > "$esp/loader/loader.conf" || return 1
  sb_write "$esp" A "" "$(cat "$1/usr/share/slackware-atomic/build" 2> /dev/null)" || return 1
  cp "$src/systemd-bootx64.efi" "$esp/EFI/BOOT/BOOTX64.EFI" || return 1
  sync
  cmp -s "$src/systemd-bootx64.efi" "$esp/EFI/BOOT/BOOTX64.EFI"
}

sb_log() {
  echo "atomic: $*"
  logger -t atomic "$*" 2> /dev/null
  return 0
}

# sb_boot_ok ESP SLOT: called from rc.M at the end of a boot of SLOT
sb_boot_ok() {
  local esp=$1 cur=$2 other f st
  other=$(sb_other "$cur")
  f=$(sb_file "$esp" "$cur") || { sb_log "slot $cur runs but has no boot entry on the EFI partition"; return 0; }
  if [ -n "$(sb_tries "$f")" ]; then
    # Only the name changes. (One rename, so there is always an entry.)
    mv -f "$f" "$esp/loader/entries/slackatomic-${cur,,}.conf" && sync &&
      sb_log "slot $cur started, its boot entry has no counter any more"
  fi
  st=$(sb_state "$esp" "$other")
  case "$st" in
    none|good) ;;
    bad) sb_log "slot $other did not start in $SB_TRIES tries, slot $cur is the default" ;;
    *)
      # a new slot is still to be tried, but this one was picked in the menu
      if [ "$(sb_wanted "$esp")" = "$other" ]; then
        sb_write "$esp" "$cur" "" "$(cat /usr/share/slackware-atomic/build 2> /dev/null)" &&
          sb_log "slot $other is new but slot $cur runs, slot $cur stays the default"
      fi ;;
  esac
  return 0
}
