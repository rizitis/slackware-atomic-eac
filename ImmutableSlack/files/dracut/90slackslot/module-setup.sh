#!/bin/bash
# root=slackslot:A (or B): the slot on the disk systemd-boot was started
# from. The boot entries are then the same on every disk, and another
# disk with the same partition names is never taken.

check() {
    require_binaries blkid tr || return 1
    return 255
}

depends() {
    echo base rootfs-block
    return 0
}

installkernel() {
    hostonly='' instmods efivarfs
}

install() {
    inst_multiple blkid tr cat ln mount readlink
    # before rootfs-block's own hook (95), which takes it from there
    inst_hook cmdline 20 "$moddir/parse-slackslot.sh"
    inst_hook initqueue/settled 10 "$moddir/slackslot-find.sh"
}
