#!/bin/sh
# Sourced by the dracut init. root=slackslot:X becomes the block device
# /dev/slackroot, a link that slackslot-find makes.

[ -z "$root" ] && root=$(getarg root=)

case "$root" in
    slackslot:A | slackslot:B)
        echo "${root#slackslot:}" > /tmp/slackslot
        root="block:/dev/slackroot"
        # shellcheck disable=SC2034
        rootok=1
        ;;
esac
