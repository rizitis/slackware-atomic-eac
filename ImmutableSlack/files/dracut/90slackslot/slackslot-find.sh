#!/bin/sh
# Sourced again and again by the dracut init until the disk is there.
# systemd-boot leaves the GUID of the EFI partition it was started from
# in a firmware variable; the slot is on the same disk.

slackslot_find() {
    local slot var esp='' p d name uuid disk='' found='' n=0
    [ -f /tmp/slackslot ] && [ ! -e /dev/slackroot ] || return 0
    slot=$(cat /tmp/slackslot)
    var=/sys/firmware/efi/efivars/LoaderDevicePartUUID-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f
    if [ -d /sys/firmware/efi/efivars ] && [ ! -e "$var" ]; then
        mount -t efivarfs efivarfs /sys/firmware/efi/efivars 2> /dev/null
    fi
    # 4 bytes of attributes (below 0x20), then the GUID in UTF-16: keep only
    # what a GUID can have. (No "tail -c +5": Slackware's tail takes +5 as
    # a file name.)
    if [ -e "$var" ]; then
        esp=$(tr -cd '0-9A-Fa-f-' < "$var" | tr 'A-F' 'a-f')
    fi
    # Without it there is no telling which disk is ours, and another one
    # may have partitions of the same names: do not guess.
    if [ ${#esp} -ne 36 ]; then
        [ -e /tmp/slackslot.warned ] && return 0
        : > /tmp/slackslot.warned
        warn "slackslot: cannot read from firmware which disk systemd-boot was started from ($var)"
        return 0
    fi
    for p in /sys/class/block/*/partition; do
        [ -e "$p" ] || continue
        p=${p%/partition}
        d=$(readlink -f "$p")
        d=${d%/*}
        d=${d##*/}
        p=${p##*/}
        uuid=$(blkid -p -s PART_ENTRY_UUID -o value "/dev/$p" 2> /dev/null)
        [ "$uuid" = "$esp" ] && disk=$d
    done
    # The disk is not there yet (USB is slow): wait for it.
    [ -n "$disk" ] || return 0
    for p in /sys/class/block/*/partition; do
        [ -e "$p" ] || continue
        p=${p%/partition}
        d=$(readlink -f "$p")
        d=${d%/*}
        d=${d##*/}
        p=${p##*/}
        [ "$d" = "$disk" ] || continue
        name=$(blkid -p -s PART_ENTRY_NAME -o value "/dev/$p" 2> /dev/null)
        if [ "$name" = "SLACK_ROOT_$slot" ]; then
            found=/dev/$p
            n=$((n + 1))
        fi
    done
    if [ $n -gt 1 ]; then
        [ -e /tmp/slackslot.warned ] && return 0
        : > /tmp/slackslot.warned
        warn "slackslot: $n partitions named SLACK_ROOT_$slot on $disk"
        return 0
    fi
    [ $n -eq 1 ] || return 0
    info "slackslot: slot $slot is $found"
    ln -s "$found" /dev/slackroot
}
slackslot_find
