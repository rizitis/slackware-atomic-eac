# shellcheck shell=bash
# atomic-map.sh: block maps for slackware-atomic images (sourced, not run).
#
# Used by atomic-update and atomic-netinstall in the images (from
# /usr/share/slackware-atomic/atomic-map.sh) and by atomic-publish-update
# and atomic-send-update (from ImmutableSlack/files in the repository).
#
# A map is a text file, one range per line: "OFFSET LENGTH", in bytes,
# rising, not overlapping. Only these ranges of an image are sent, written
# and checked; the rest of the target keeps what it had. That is safe
# because the ranges hold all a filesystem reads: for ext4 every block its
# bitmaps mark as used (superblocks, group descriptors, bitmaps, inode
# tables, journal, files); other partitions, and the GPT at both ends of a
# disk image, whole.

# Ranges closer than this are joined into one (fewer, longer writes).
AM_GAP=$((1024 * 1024))

# am_dumpe2fs FILE OFFSET [OPTION]: dumpe2fs of the ext4 at OFFSET bytes in
# FILE (a disk image or a whole disk). e2fsprogs opens "NAME?offset=N",
# but dumpe2fs (1.47.4 at least) first takes a NAME with "=" for a LABEL=
# or UUID= and refuses it unless a file of exactly that name exists. So
# two links to FILE in a new directory: "i" and "i?offset=N"; dumpe2fs
# accepts the second, the library opens the first at N.
am_dumpe2fs() {
  local f=$1 off=$2 d rc
  shift 2
  if [ "$off" -eq 0 ]; then
    dumpe2fs "$@" "$f"
    return
  fi
  case "$f" in /*) ;; *) f="$PWD/$f" ;; esac
  d=$(mktemp -d /tmp/atomic-map.XXXXXX) || return 1
  ln -s "$f" "$d/i" && ln -s "$f" "$d/i?offset=$off" && dumpe2fs "$@" "$d/i?offset=$off"
  rc=$?
  rm -f "$d/i" "$d/i?offset=$off"
  rmdir "$d"
  return $rc
}

# am_ext4 FILE OFFSET: the used ranges of the ext4 at OFFSET bytes in FILE.
# Fails (prints nothing) if there is no ext4 there.
am_ext4() {
  am_dumpe2fs "$1" "$2" 2> /dev/null | awk -v off="$2" '
    /^Block count:/ { n = $3 }
    /^Block size:/ { bs = $3 }
    /^  Free blocks: / {
      sub(/^  Free blocks: */, "")
      m = split($0, a, /, */)
      for (i = 1; i <= m; i++) {
        if (a[i] == "") continue
        split(a[i], b, "-")
        k++; fs[k] = b[1]; fe[k] = (b[2] == "" ? b[1] : b[2])
      }
    }
    END {
      if (!n || !bs) exit 1
      cur = 0
      for (i = 1; i <= k; i++) {
        if (fs[i] > cur) printf "%.0f %.0f\n", off + cur * bs, (fs[i] - cur) * bs
        if (fe[i] + 1 > cur) cur = fe[i] + 1
      }
      if (cur < n) printf "%.0f %.0f\n", off + cur * bs, (n - cur) * bs
    }'
}

# am_make IMAGE: the map of IMAGE on stdout. IMAGE is an ext4 filesystem
# (a slot image), or a whole disk image with a GPT: then the first and the
# last MiB, the used ranges of each ext4 partition, and every other
# partition whole.
am_make() {
  local img=$1 size parts nr start sectors
  size=$(stat -c %s "$img") || return 1
  if ! dumpe2fs -h "$img" > /dev/null 2>&1; then
    parts=$(partx -g -o NR,START,SECTORS "$img" 2> /dev/null) && [ -n "$parts" ] || {
      echo "$img is neither an ext4 filesystem nor a disk image with partitions" >&2
      return 1
    }
  fi
  {
    if [ -z "${parts:-}" ]; then
      am_ext4 "$img" 0 || return 1
    else
      echo "0 $AM_GAP"
      echo "$((size - AM_GAP)) $AM_GAP"
      while read -r nr start sectors; do
        am_ext4 "$img" $((start * 512)) || echo "$((start * 512)) $((sectors * 512))"
      done <<< "$parts"
    fi
  } | sort -n -k 1,1 | awk -v gap="$AM_GAP" -v size="$size" '
    { s = $1; e = $1 + $2; if (e > size) e = size; if (s >= e) next }
    have && s <= ce + gap { if (e > ce) ce = e; next }
    { if (have) printf "%.0f %.0f\n", cs, ce - cs; cs = s; ce = e; have = 1 }
    END { if (have) printf "%.0f %.0f\n", cs, ce - cs }'
}

# am_check MAP SIZE: the map is well formed and fits in SIZE bytes.
am_check() {
  awk -v size="$2" '
    NF != 2 || $1 !~ /^[0-9]+$/ || $2 !~ /^[1-9][0-9]*$/ { bad = 1; exit }
    $1 < end || $1 + $2 > size { bad = 1; exit }
    { end = $1 + $2; n++ }
    END { exit (bad || !n) }' "$1"
}

# am_bytes MAP: how many bytes the ranges hold.
am_bytes() {
  awk '{ t += $2 } END { printf "%.0f\n", t }' "$1"
}

# am_read FILE MAP: the ranges of FILE, one after the other, on stdout.
am_read() {
  local o l
  while read -r o l <&3; do
    dd if="$1" bs=4M iflag=skip_bytes,count_bytes skip="$o" count="$l" status=none || return 1
  done 3< "$2"
}

# am_write DEVICE MAP: write the data on stdin to the ranges of DEVICE.
# Fails if stdin holds more than the ranges. Too little shows in the sum
# check after it.
am_write() {
  local o l
  while read -r o l <&3; do
    dd of="$1" bs=4M iflag=fullblock,count_bytes oflag=seek_bytes seek="$o" count="$l" \
      conv=notrunc status=none || return 1
  done 3< "$2"
  [ -z "$(head -c 1 | od -An -c)" ] || { echo "more data than the map holds" >&2; return 1; }
  sync
  # Drop the cached blocks, so the check reads the disk, not memory.
  blockdev --flushbufs "$1" 2> /dev/null || true
}

# am_sum FILE MAP SUMPROG: the sum (sha512sum or sha256sum) of the ranges.
am_sum() {
  am_read "$1" "$2" | "$3" | cut -d ' ' -f 1
}

# am_fsck TARGET: e2fsck -fn (read only, changes nothing) on TARGET if it
# is an ext4, else on every ext4 partition of it (TARGET is a disk image
# or a whole disk). A map that left out a block the filesystem needs shows
# here: the sum alone cannot see that, it covers only the ranges of the
# map. Fails if a check finds errors, or if there is no ext4 at all.
# Whether there is an ext4 is told by blkid (the signature only), not by
# dumpe2fs, which fails on a damaged ext4: such a partition must fail the
# check, not be passed over as "not ext4".
am_fsck() {
  local t=$1 parts start sectors type n=0
  type=$(blkid -p -o value -s TYPE "$t" 2> /dev/null || true)
  case "$type" in
    ext2|ext3|ext4)
      e2fsck -fn "$t" > /dev/null 2>&1 || { echo "e2fsck -fn $t found errors" >&2; return 1; }
      return 0 ;;
  esac
  parts=$(partx -g -o START,SECTORS "$t" 2> /dev/null) || return 1
  while read -r start sectors; do
    type=$(blkid -p -O $((start * 512)) -o value -s TYPE "$t" 2> /dev/null || true)
    case "$type" in
      ext2|ext3|ext4) ;;
      *) continue ;;
    esac
    e2fsck -fn "$t?offset=$((start * 512))" > /dev/null 2>&1 ||
      { echo "e2fsck -fn on $t, partition at sector $start, found errors" >&2; return 1; }
    n=$((n + 1))
  done <<< "$parts"
  [ $n -gt 0 ] || { echo "no ext4 found on $t" >&2; return 1; }
}

# am_zero_outside FILE MAP: every byte of FILE outside the ranges of MAP
# is zero. A built image has nothing but zeros in its free blocks, so this
# shows that the map holds all the data of the image (a map that left out
# a block with data fails here). Used before publishing and sending.
am_zero_outside() {
  local f=$1 size pos=0 o l
  size=$(stat -c %s "$f") || return 1
  # the gaps between the ranges, and after the last one
  { while read -r o l; do
      [ "$o" -gt "$pos" ] && echo "$pos $((o - pos))"
      pos=$((o + l))
    done < "$2"
    [ "$size" -gt "$pos" ] && echo "$pos $((size - pos))"
  } > "$2.gaps"
  [ "$(am_read "$f" "$2.gaps" | tr -d '\0' | head -c 1 | wc -c)" = 0 ]
  local rc=$?
  rm -f "$2.gaps"
  return $rc
}
